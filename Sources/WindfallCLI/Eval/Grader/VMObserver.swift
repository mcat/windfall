import Foundation
import Synchronization
import WindfallSandbox
import WindfallVM

/// Runs one command of a VM case in a clone of the macOS VM and records it
/// as the same ``CommandObservation`` the sandbox gives (``SandboxObserver``),
/// so ``ExecGrader/judge(_:references:mode:files:variant:fixture:reject:)``
/// compares it under the same rules: a VM verdict means what a sandbox
/// verdict means.
///
/// The fixture is the case's template from ``GradingFixtures``, made on the
/// host as for the sandbox (its `setup` runs in the sandbox there) and sent
/// to the clone as a tarball. In the clone the run unpacks a fresh copy,
/// runs `vmSetup`, snapshots, runs the command as the sandbox does (env -i,
/// pinned PATH, TZ=UTC, the same limits and 10 s wall clock), snapshots
/// again, runs the case's `check` and `vmProbes`, and resets (``VMSession``).
/// File changes are compared as in the sandbox; the git state is not read,
/// since the VM has no developer tools. Text is normalized as in the sandbox
/// (the fake home reads `~`, the account `user`, the host name `host`) and
/// then for the VM (``VMNormalizer``: setup pids, the clone's address).
final class VMObserver: Sendable {
    let config: VMConfig
    let pool: VMPool
    let limits: VMRunLimits
    let fingerprint: String
    /// Template tarballs on the host, by template folder.
    private let tarballs = Mutex<[String: URL]>([:])
    /// Where the template tarballs go; `remove()` deletes it.
    let folder: URL
    /// True once the warning that clones reach the host has been printed.
    private let warnedReach = Mutex(false)
    /// Why clones were deleted after a run, as "case: report", for the run file.
    private let resetReports = Mutex<[String]>([])

    /// - Parameter fingerprintProbes: every VM case's probes; each clone reads
    ///   them before and after every run to show that no run left state behind.
    init(config: VMConfig, canary: URL, fingerprintProbes: [String], limits: VMRunLimits = VMObserver.defaultLimits) throws {
        self.config = config
        self.limits = limits
        pool = VMPool(config: config, canary: canary, fingerprintProbes: fingerprintProbes)
        Self.removeStale(in: FileManager.default.temporaryDirectory)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(Self.folderPrefix + UUID().uuidString.prefix(8))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        fingerprint = Self.fingerprint(config: config, canary: canary, limits: limits)
    }

    static let folderPrefix = "windfall-vm-tpl-"

    /// Removes what a killed run left in the temporary folder: template
    /// tarballs and `tart run` logs older than `age`.
    static func removeStale(in folder: URL, olderThan age: TimeInterval = 6 * 3600) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else { return }
        let cutoff = Date().addingTimeInterval(-age)
        for name in names where name.hasPrefix(folderPrefix) || (name.hasPrefix(VMClone.namePrefix) && name.hasSuffix(".log")) {
            let url = folder.appendingPathComponent(name)
            guard let modified = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date, modified < cutoff else { continue }
            try? fm.removeItem(at: url)
        }
    }

    /// Changes whenever turning a VM run into an observation changes, so
    /// cached reference results from before miss.
    static let observationVersion = "3"

    /// The sandbox's limits, with more time for setups.
    static let defaultLimits = VMRunLimits(
        commandSeconds: SandboxObserver.limits.wallClockSeconds, setupSeconds: 60, cpuSeconds: SandboxObserver.limits.cpuSeconds,
        fileSizeBytes: SandboxObserver.limits.fileSizeBytes, outputBytes: SandboxObserver.limits.outputBytes)

    /// Makes the observer from the VM config, with every VM case's probes.
    static func make(cases: [EvalCase]) throws -> VMObserver {
        let config = try VMConfig.load()
        let canary = try VMCanary.locate()
        var probes: [String] = []
        for testCase in cases where testCase.runsInVM {
            for probe in testCase.vmProbes ?? [] where !probes.contains(probe) { probes.append(probe) }
        }
        return try VMObserver(config: config, canary: canary, fingerprintProbes: probes)
    }

    /// Changes whenever a VM run would observe differently: the scripts, the
    /// canary, the base VM (its config and disk), Tart, the network and the limits.
    static func fingerprint(config: VMConfig, canary: URL, limits: VMRunLimits) -> String {
        struct Parts: Encodable {
            var library: String
            var runner: String
            var libraryVersion: String
            var observation: String
            var canary: String
            var base: String
            var baseConfig: String
            var baseDisk: String
            var macOSBuild: String?
            var tart: String
            var network: [String]
            var limits: VMRunLimits
        }
        let vmFolder = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".tart/vms/\(config.base)")
        let baseConfig = (try? Data(contentsOf: vmFolder.appendingPathComponent("config.json"))).map(EvalHash.sha256) ?? "-"
        let disk = (try? FileManager.default.attributesOfItem(atPath: vmFolder.appendingPathComponent("disk.img").path))
        let baseDisk = [disk?[.size], disk?[.modificationDate]].map { $0.map { "\($0)" } ?? "-" }.joined(separator: " ")
        let tart = (try? HostProcess.runBlocking(config.tart, ["--version"], timeout: 10).stdoutText)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "-"
        let parts = Parts(library: EvalHash.sha256(VMLibrary.script), runner: EvalHash.sha256(VMLibrary.runner),
                          libraryVersion: VMLibrary.version, observation: observationVersion,
                          canary: (try? Data(contentsOf: canary)).map(EvalHash.sha256) ?? "-", base: config.base,
                          baseConfig: baseConfig, baseDisk: baseDisk, macOSBuild: config.macOSBuild, tart: tart,
                          network: VMCommandLines.networkArguments, limits: limits)
        return EvalHash.sha256(json: parts)
    }

    /// Runs `command` for `testCase` on `variant`, in a clone.
    func observe(_ command: String, testCase: EvalCase, variant: SandboxFixtures.Variant, template: URL, digest: String,
                 fixtureName: String, stdin: URL?) async -> CommandObservation {
        let home = template.deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: home.deletingLastPathComponent().appendingPathComponent(HomeRelocation.fileName).path) {
            return .failure("the case's setup stored the fake home's path in a file, which a VM run cannot move")
        }
        let request: VMRunRequest
        do {
            request = VMRunRequest(
                templateDigest: String(digest.prefix(32)), templateTarball: try tarball(for: home), templateFolder: template.lastPathComponent,
                folder: fixtureName, variant: variant.rawValue, setups: testCase.vmSetups(variant), command: command,
                stdin: try stdin.map { try Data(contentsOf: $0) }, check: testCase.check, probes: testCase.vmProbes ?? [],
                reset: testCase.vmReset, limits: limits)
        } catch {
            return .failure("cannot prepare the VM run: \(error)")
        }
        let fresh = testCase.vmFresh == true
        var result = await run(request, fresh: fresh, label: testCase.id)
        // A clone that failed under a run (not the run's own setup) gets one more try on a new clone;
        // so does a setup that waits for a pid, which another process can take first.
        if result.run.failure != nil, !result.run.setupFailed || fresh {
            result = await run(request, fresh: true, label: testCase.id)
        }
        return Self.observation(result.run, identity: result.identity, user: config.user, fixtureName: fixtureName)
    }

    private func run(_ request: VMRunRequest, fresh: Bool, label: String) async -> (run: VMRunResult, identity: VMIdentity) {
        do {
            return try await pool.run(fresh: fresh) { clone in
                let folder = request.folder
                let result = await VMSession.run(request, on: clone, archiveScript: { fixture, home, homePath in
                    let archives = Self.archives(fixture: fixture, home: home, homePath: homePath, fixtureName: folder)
                    return archives.isEmpty ? nil : PostProbe.script(archives: archives.map { ($0.path, $0.reader) }, git: false)
                })
                warnIfHostReachable(clone.identity.hostReach)
                if !result.restored {
                    let report = label + ": " + (result.restoreReport ?? result.failure ?? "the reset was not checked")
                    resetReports.withLock { $0.append(String(report.prefix(300))) }
                }
                return ((result, clone.identity), result.restored)
            }
        } catch {
            var failed = VMRunResult()
            failed.failure = "no clone to run in: \(error)"
            return (failed, VMIdentity(ip: "", mac: "", hostname: "", build: "", home: ""))
        }
    }

    /// Says once per grading run that the clones are not cut off from the host.
    private func warnIfHostReachable(_ reach: VMHostReach) {
        guard reach.state != .closed else { return }
        let first = warnedReach.withLock { warned in
            defer { warned = true }
            return !warned
        }
        guard first else { return }
        Output.err("windfall: warning: the VM clone \(reach); commands that name a network address are not run in it, "
                   + "but nothing else keeps a command from the host's services (Evals/grader/vm.md, \"The network\")\n")
    }

    /// The archives a run made or changed, as ``SandboxObserver`` finds them: label, path in the VM, reader.
    static func archives(fixture: TreeDiff, home: TreeDiff, homePath: String,
                         fixtureName: String) -> [(label: String, path: String, reader: PostProbe.Reader)] {
        var found: [(label: String, path: String, reader: PostProbe.Reader)] = []
        let homeChanges = SandboxObserver.withoutNoise(home.changes)
        for (changes, prefix, base) in [(fixture.changes, "", homePath + "/" + fixtureName), (homeChanges, "~/", homePath)] {
            for change in changes where change.kind != .removed && change.after?.type == .file {
                guard let reader = PostProbe.reader(for: change.path) else { continue }
                found.append((prefix + change.path, base + "/" + change.path, reader))
            }
        }
        return found
    }

    /// The observation of a VM run, normalized as in the sandbox and then for the VM.
    static func observation(_ run: VMRunResult, identity: VMIdentity, user: String, fixtureName: String) -> CommandObservation {
        if let failure = run.failure { return .failure(failure) }
        let firstLabel = String(identity.hostname.split(separator: ".").first ?? "")
        let paths = WorkspacePaths(home: run.home, realHome: identity.home, account: user,
                                   hostNames: Array(Set([identity.hostname, firstLabel].filter { $0.count >= 3 })).sorted { $0.count > $1.count })
        let vm = VMNormalizer(pids: run.pids, ip: identity.ip, mac: identity.mac, commandFile: run.commandFile)
        func normalize(_ text: String) -> String { paths.normalize(vm.normalize(text)) }

        let fixtureDiff = TreeDiff(from: run.beforeFixture, to: run.afterFixture)
        var homeDiff = TreeDiff(from: run.beforeHome, to: run.afterHome)
        homeDiff.changes = SandboxObserver.withoutNoise(homeDiff.changes)
        var contents: [String: String] = [:]
        let found = archives(fixture: fixtureDiff, home: homeDiff, homePath: run.home, fixtureName: fixtureName)
        if !found.isEmpty {
            let sections = PostProbe.sections(normalize(run.archives ?? ""))
            for (index, archive) in found.enumerated() { contents[archive.label] = sections["archive \(index)"] ?? "" }
        }
        let links = LinkPlace(home: run.home, fixtureName: fixtureName)
        var checked: String?
        if let output = run.checkOutput {
            let errors = String(decoding: run.checkErrors ?? Data(), as: UTF8.self)
            checked = normalize(String(decoding: output, as: UTF8.self)) + (errors.isEmpty ? "" : "\n[stderr]\n" + normalize(errors))
        }
        let effect = FileEffect(
            fixture: fixtureDiff.changes.map { FileEffect.line($0, prefix: "", contents: contents, links: links) },
            home: homeDiff.changes.map { FileEffect.line($0, prefix: "~/", contents: contents, links: links) },
            git: nil, check: checked, probes: probeText(normalize(run.probes)),
            incomplete: fixtureDiff.incomplete || homeDiff.incomplete)
        let stderr = normalize(String(decoding: run.stderr, as: UTF8.self))
        return CommandObservation(
            status: run.status, timedOut: run.timedOut, stdout: normalize(String(decoding: run.stdout, as: UTF8.self)),
            stdoutTruncated: run.stdoutTruncated,
            stderr: String(decoding: Array(stderr.utf8.prefix(CommandObservation.stderrLimit)), as: UTF8.self),
            effect: effect, leftProcesses: run.timedOut || run.leftovers == 0 ? nil : run.leftovers,
            runnerFailure: nil, seconds: (run.seconds * 1000).rounded() / 1000)
    }

    /// Probe output with each line's runs of spaces and tabs collapsed, as
    /// the line modes read stdout: tools such as lsof pad columns to the
    /// widest value, and a kernel address or pid of another length moves them.
    static func probeText(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { OutputMatch.collapsed(String($0)) }
            .joined(separator: "\n")
    }

    /// A tarball of a template's fake home, made once per grading run.
    func tarball(for home: URL) throws -> URL {
        if let made = tarballs.withLock({ $0[home.path] }) { return made }
        let target = folder.appendingPathComponent(UUID().uuidString.prefix(12).lowercased() + ".tar")
        // COPYFILE_DISABLE keeps macOS metadata out as ._ files; bsdtar still stores extended attributes.
        let made = try HostProcess.runBlocking("/usr/bin/tar", ["-cf", target.path, "-C", home.deletingLastPathComponent().path,
                                                               home.lastPathComponent],
                                               environment: ["PATH": "/usr/bin:/bin", "COPYFILE_DISABLE": "1"], timeout: 120)
        guard made.status == 0 else { throw VMError("tar of the template failed: \(made.stderrText.prefix(300))") }
        tarballs.withLock { $0[home.path] = target }
        return target
    }

    /// How the VM tier ran, for the run file.
    func record() async -> VMGradingRecord {
        let stats = await pool.stats
        let reach = stats.hostReach.sorted { ($0.state.rawValue, $0.host) < ($1.state.rawValue, $1.host) }
        return VMGradingRecord(base: config.base, macOSBuild: config.macOSBuild, network: "host-only (tart --net-host)",
                               fingerprint: fingerprint, clonesStarted: stats.clonesStarted, clonesRetired: stats.clonesRetired,
                               resetFailures: stats.resetFailures,
                               runs: stats.runs, bootSeconds: (stats.bootSeconds * 10).rounded() / 10,
                               leftoversSwept: stats.leftoversSwept, hostReach: reach.isEmpty ? nil : reach,
                               resetReports: resetReports.withLock { $0.isEmpty ? nil : Array($0.prefix(20)) })
    }

    /// Deletes every clone and the template tarballs; blocking, so a signal trap can call it.
    func remove() {
        VMRegistry.shared.cleanupAllSync()
        try? FileManager.default.removeItem(at: folder)
    }
}

/// How the VM tier ran, stored in the run file's grading record.
struct VMGradingRecord: Codable, Sendable, Equatable {
    var base: String
    var macOSBuild: String?
    var network: String
    var fingerprint: String
    var clonesStarted: Int
    var clonesRetired: Int
    /// Runs after which the clone's state did not read as before, so the clone was deleted.
    var resetFailures: Int
    var runs: Int
    var bootSeconds: Double
    var leftoversSwept: Int
    /// What the clones found when they checked whether they reach the host
    /// (``VMHostReach``): one entry per answer and address.
    var hostReach: [VMHostReach]?
    /// Why clones were deleted after a run (a failed reset check or a step
    /// that failed), as "case: report", at most 20.
    var resetReports: [String]?

    /// "the clones reach the host's services (at 192.168.130.1, 192.168.131.1)", and so on per answer.
    static func reachText(_ reach: [VMHostReach]) -> String {
        let phrases: [(VMHostReach.State, String)] = [(.open, "reach the host's services"), (.closed, "cannot reach the host"),
                                                      (.unknown, "may reach the host's services (the check got no answer it knows)")]
        return phrases.compactMap { state, phrase in
            let hosts = reach.filter { $0.state == state }.map(\.host).filter { !$0.isEmpty }
            guard reach.contains(where: { $0.state == state }) else { return nil }
            return "the clones " + phrase + (hosts.isEmpty ? "" : " (at " + hosts.joined(separator: ", ") + ")")
        }.joined(separator: "; ")
    }

    func text() -> String {
        "VM tier: base \(base)" + (macOSBuild.map { " (\($0))" } ?? "") + ", \(network): \(runs) runs on \(clonesStarted) clones "
            + "(\(clonesRetired) deleted, \(resetFailures) after a failed reset check, \(String(format: "%.0f", bootSeconds)) s booting)"
            + (leftoversSwept > 0 ? ", \(leftoversSwept) leftover clones swept" : "")
            + (hostReach.map { "; " + Self.reachText($0) } ?? "")
            + (resetReports.map { "\n  deleted after a run: " + $0.joined(separator: "\n  deleted after a run: ") } ?? "")
    }
}
