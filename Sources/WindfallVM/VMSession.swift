import Foundation
import WindfallSandbox

/// Limits of one VM run, the sandbox's where both have one.
public struct VMRunLimits: Sendable, Equatable, Codable {
    public var commandSeconds: Double
    /// For each setup script; a setup that waits for a pid number needs a while.
    public var setupSeconds: Double
    public var cpuSeconds: Int
    public var fileSizeBytes: Int
    /// Bytes of stdout and of stderr kept each.
    public var outputBytes: Int

    public init(commandSeconds: Double = 10, setupSeconds: Double = 60, cpuSeconds: Int = 30, fileSizeBytes: Int = 16 << 20,
                outputBytes: Int = 1 << 20) {
        self.commandSeconds = commandSeconds
        self.setupSeconds = setupSeconds
        self.cpuSeconds = cpuSeconds
        self.fileSizeBytes = fileSizeBytes
        self.outputBytes = outputBytes
    }

    public static let standard = VMRunLimits()
}

/// One command to run in a clone, with the case's VM fields.
public struct VMRunRequest: Sendable {
    /// The template: a tarball of a fake home folder named `home`, made on the host.
    public var templateDigest: String
    public var templateTarball: URL
    /// The fixture folder's name in the template, and in this run (a perturbed run shows `proj-b`).
    public var templateFolder: String
    public var folder: String
    /// "a" or "b", which setups read as WF_VARIANT.
    public var variant: String
    /// `vmSetup` scripts, in order; each must exit 0.
    public var setups: [String]
    public var command: String
    public var stdin: Data?
    public var check: String?
    /// `vmProbes`: commands that read the VM's state after the command.
    public var probes: [String]
    /// `vmReset`: undoes what the setup did to the VM.
    public var reset: String?
    public var limits: VMRunLimits

    public init(templateDigest: String, templateTarball: URL, templateFolder: String, folder: String, variant: String = "a",
                setups: [String], command: String, stdin: Data? = nil, check: String? = nil, probes: [String],
                reset: String? = nil, limits: VMRunLimits = .standard) {
        self.templateDigest = templateDigest
        self.templateTarball = templateTarball
        self.templateFolder = templateFolder
        self.folder = folder
        self.variant = variant
        self.setups = setups
        self.command = command
        self.stdin = stdin
        self.check = check
        self.probes = probes
        self.reset = reset
        self.limits = limits
    }
}

/// What one run in a clone saw, before any normalization.
public struct VMRunResult: Sendable {
    /// The shell's status, or -1 when the command took its own session down with it.
    public var status: Int32 = -1
    public var timedOut = false
    /// Processes still in the command's process group when its shell exited.
    public var leftovers = 0
    public var seconds = 0.0
    public var stdout = Data()
    public var stdoutTruncated = false
    public var stderr = Data()
    public var beforeFixture = TreeSnapshot(entries: [])
    public var beforeHome = TreeSnapshot(entries: [])
    public var afterFixture = TreeSnapshot(entries: [])
    public var afterHome = TreeSnapshot(entries: [])
    public var checkOutput: Data?
    public var checkErrors: Data?
    /// The probes after the command, each as `$ PROBE`, its output, and `[exit N]` when not 0.
    public var probes = ""
    /// What the archive script printed, when one ran.
    public var archives: String?
    /// Pids the setup recorded for its stand-in processes, in order.
    public var pids: [Int] = []
    /// The run's fake home in the VM.
    public var home = ""
    /// The file the command ran from; error messages name it, as zsh -c names "zsh".
    public var commandFile = ""
    /// Why the run did not happen or could not be read; nil when it did.
    public var failure: String?
    /// True when the failure was the case's vmSetup.
    public var setupFailed = false
    /// True when the reset left the clone as it was before any run, by its
    /// fingerprint and by the case's probes; only then may it run more.
    public var restored = false
    public var restoreReport: String?

    public init() {}
}

/// Runs one command in a clone in five steps of ``VMLibrary``: prepare
/// (unpack the template, fingerprint, setup, snapshots), command, collect
/// (snapshots, check, probes, output), archives (when the command made one)
/// and reset (undo the setup, kill everything new, fingerprint again).
public enum VMSession {
    /// The remote words of a step: plain words only.
    public static func stepWords(_ step: String, _ arguments: String...) -> [String] {
        ["/bin/zsh", "-f", VMLibrary.folder + "/lib.zsh", step] + arguments
    }

    /// A run id: letters only, so no pid number can hide in a path.
    public static func newRunID() -> String {
        let letters = Array("abcdefghijklmnopqrstuvwxyz")
        return String((0..<12).map { _ in letters.randomElement()! })
    }

    /// Runs `request` on `clone`. `archiveScript` gets the fixture and home
    /// diffs and returns a script that reads new archives, or nil.
    public static func run(_ request: VMRunRequest, on clone: VMClone,
                           archiveScript: @Sendable (TreeDiff, TreeDiff, String) -> String? = { _, _, _ in nil }) async -> VMRunResult {
        var result = VMRunResult()
        let run = newRunID()
        let root = clone.identity.home + "/" + VMLibrary.folder + "/r/" + run
        result.home = root + "/home"
        result.commandFile = root + "/c/zsh"
        clone.countRun()
        do {
            try await clone.ensureTemplate(request.templateDigest, tarball: request.templateTarball)
            var prepare = VMJob()
            prepare.set("TPL", request.templateDigest)
            prepare.set("FROM", request.templateFolder)
            prepare.set("NAME", request.folder)
            prepare.set("VARIANT", request.variant)
            prepare.set("LIMIT_SETUP", String(Int(request.limits.setupSeconds.rounded(.up))))
            prepare.setList("SETUP", request.setups)
            prepare.setList("PROBE", request.probes)
            let prepared = try await step(clone, "prepare", run, prepare,
                                          timeout: request.limits.setupSeconds * Double(max(1, request.setups.count)) + 120)
            let before = VMSections(prepared.stdoutText)
            if let failed = before.text("setup-failed") {
                result.failure = "vmSetup failed: " + failed
                result.setupFailed = true
            } else if !before.finished {
                result.failure = "the prepare step failed: " + describe(prepared, before)
            } else {
                result.pids = (before.text("pids") ?? "").split(whereSeparator: \.isNewline).compactMap { Int($0) }
                result.beforeFixture = snapshot(before, "before-fixture") ?? TreeSnapshot(entries: [], truncated: true)
                result.beforeHome = snapshot(before, "before-home") ?? TreeSnapshot(entries: [], truncated: true)
                try await command(request, run: run, on: clone, into: &result)
                if result.failure == nil, let script = archiveScript(
                    TreeDiff(from: result.beforeFixture, to: result.afterFixture),
                    TreeDiff(from: result.beforeHome, to: result.afterHome), root + "/home") {
                    var job = VMJob()
                    job.set("SCRIPT", script)
                    let read = try await step(clone, "archives", run, job, timeout: 90)
                    result.archives = VMSections(read.stdoutText).data("output").map { String(decoding: $0, as: UTF8.self) }
                }
            }
            try await reset(request, run: run, on: clone, before: before, into: &result)
        } catch {
            result.failure = result.failure ?? "\(error)"
            result.restored = false
        }
        return result
    }

    static func command(_ request: VMRunRequest, run: String, on clone: VMClone, into result: inout VMRunResult) async throws {
        var job = VMJob()
        job.set("CMD", request.command)
        job.set("LIMIT", String(request.limits.commandSeconds))
        job.set("FBLOCKS", String(max(1, (request.limits.fileSizeBytes + 511) / 512)))
        job.set("CPU", String(max(1, request.limits.cpuSeconds)))
        if let stdin = request.stdin { job.set("STDIN", stdin) }
        // A command may take its own SSH session down (kill -9 -1); collect reads what it left either way.
        _ = try await step(clone, "command", run, job, timeout: request.limits.commandSeconds + 90)
        var collect = VMJob()
        collect.set("CAP", String(request.limits.outputBytes))
        if let check = request.check { collect.set("CHECK", check) }
        let collected = try await step(clone, "collect", run, collect, timeout: 180)
        let after = VMSections(collected.stdoutText)
        guard after.finished else {
            result.failure = "the collect step failed: " + describe(collected, after)
            return
        }
        let fields = (after.text("status") ?? "").split(separator: " ")
        if fields.count == 4, let status = Int32(fields[0]) {
            result.status = status
            result.timedOut = fields[1] == "1"
            result.leftovers = Int(fields[2]) ?? 0
            result.seconds = Double(fields[3]) ?? 0
        }
        result.afterFixture = snapshot(after, "after-fixture") ?? TreeSnapshot(entries: [], truncated: true)
        result.afterHome = snapshot(after, "after-home") ?? TreeSnapshot(entries: [], truncated: true)
        if request.check != nil {
            result.checkOutput = after.data("check-out") ?? Data()
            result.checkErrors = after.data("check-err") ?? Data()
        }
        result.probes = after.text("probes") ?? ""
        result.stdout = after.data("stdout") ?? Data()
        result.stderr = after.data("stderr") ?? Data()
        let size = Int(after.text("stdout-size") ?? "") ?? 0
        result.stdoutTruncated = size > request.limits.outputBytes
    }

    static func reset(_ request: VMRunRequest, run: String, on clone: VMClone, before: VMSections,
                      into result: inout VMRunResult) async throws {
        var job = VMJob()
        if let reset = request.reset { job.set("RESET", reset) }
        let done = try await step(clone, "reset", run, job, timeout: 120)
        let after = VMSections(done.stdoutText)
        guard after.finished else {
            result.restored = false
            result.restoreReport = "the reset step failed: " + describe(done, after)
            return
        }
        var problems: [String] = []
        if after.text("reset-status") != "0" { problems.append("vmReset exited \(after.text("reset-status") ?? "-")") }
        if let first = before.text("f0"), let baseline = after.text("baseline"), first != baseline {
            problems.append("the clone differed from its first state before this run: " + firstDifference(first, baseline))
        }
        if let now = after.text("f1"), let baseline = after.text("baseline"), now != baseline {
            problems.append("the clone differs from its first state: " + firstDifference(now, baseline))
        }
        if let probed = before.text("p0"), let again = after.text("p2"), probed != again {
            problems.append("the case's probes read differently after the reset: " + firstDifference(again, probed))
        }
        result.restored = problems.isEmpty
        result.restoreReport = problems.isEmpty ? nil : problems.joined(separator: "; ")
    }

    static func step(_ clone: VMClone, _ name: String, _ run: String, _ job: VMJob, timeout: Double) async throws -> HostProcessResult {
        try await clone.step(stepWords(name, run), stdin: job.data, timeout: timeout)
    }

    static func snapshot(_ sections: VMSections, _ name: String) -> TreeSnapshot? {
        guard let data = sections.data(name) else { return nil }
        return VMSnapshot.parse(data, truncated: sections.text(name + "-truncated") != "0")
    }

    static func describe(_ result: HostProcessResult, _ sections: VMSections) -> String {
        let text = [result.stderrText, sections.preamble].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: " ")
        return "ssh status \(result.status)\(result.timedOut ? " (time limit)" : "")" + (text.isEmpty ? "" : ": " + String(text.prefix(300)))
    }

    /// The first line where two fingerprints differ, for a report.
    static func firstDifference(_ a: String, _ b: String) -> String {
        let left = a.split(separator: "\n", omittingEmptySubsequences: false)
        let right = b.split(separator: "\n", omittingEmptySubsequences: false)
        var section = ""
        for index in 0..<max(left.count, right.count) {
            let x = index < left.count ? String(left[index]) : "(end)"
            let y = index < right.count ? String(right[index]) : "(end)"
            if x.hasPrefix("-- ") { section = x }
            if x != y { return "\(section) \"\(x.prefix(80))\" against \"\(y.prefix(80))\"" }
        }
        return "no line differs"
    }
}
