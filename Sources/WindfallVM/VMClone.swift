import Darwin
import Foundation
import Synchronization

/// What a clone reported about itself when it started; the grader replaces
/// these in output so runs on different clones compare.
public struct VMIdentity: Sendable, Equatable, Codable {
    public var ip: String
    public var mac: String
    public var hostname: String
    public var build: String
    /// The VM account's home, such as /Users/windfall.
    public var home: String
    /// Whether the clone reaches the host's own services (``VMHostReach``).
    public var hostReach: VMHostReach

    public init(ip: String, mac: String, hostname: String, build: String, home: String,
                hostReach: VMHostReach = VMHostReach(state: .unknown, host: "")) {
        self.ip = ip
        self.mac = mac
        self.hostname = hostname
        self.build = build
        self.home = home
        self.hostReach = hostReach
    }
}

/// One throwaway clone of the base VM: made with `tart clone`, booted
/// headless on the host-only network, reached over SSH, and stopped and
/// deleted by ``destroy()``.
///
/// ``start(config:canary:fingerprintProbes:)`` never returns a half-made
/// clone: if any step fails, the clone is deleted before the error is
/// thrown. Every clone is in ``VMRegistry/shared`` from `tart clone` until
/// it is deleted, so a signal trap can delete it too.
public final class VMClone: Sendable {
    public static let namePrefix = "wf-grade-"

    public let name: String
    public let ip: String
    public let identity: VMIdentity
    let config: VMConfig
    private let runner: BackgroundProcess
    private let state = Mutex<State>(State())

    struct State {
        var runs = 0
        var templates: Set<String> = []
        var destroyed = false
    }

    private init(name: String, ip: String, identity: VMIdentity, config: VMConfig, runner: BackgroundProcess) {
        self.name = name
        self.ip = ip
        self.identity = identity
        self.config = config
        self.runner = runner
    }

    /// True for a name this tier made and may delete: exactly the prefix, a
    /// pid and six lowercase letters (``newName(pid:)``). Any other name,
    /// with the prefix or not, belongs to someone else and is never stopped
    /// or deleted, such as a reviewer's `wf-grade-review-...` clone.
    public static func isCloneName(_ name: String) -> Bool {
        guard name.hasPrefix(namePrefix) else { return false }
        let parts = name.dropFirst(namePrefix.count).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, let pid = parts.first, let letters = parts.last else { return false }
        return (1...10).contains(pid.count) && pid.allSatisfy { $0.isASCII && $0.isNumber }
            && letters.count == 6 && letters.allSatisfy { ("a"..."z").contains($0) }
    }

    /// A new clone name: the prefix, this process's pid and six random letters.
    public static func newName(pid: Int32 = getpid()) -> String {
        let letters = Array("abcdefghijklmnopqrstuvwxyz")
        return namePrefix + String(pid) + "-" + String((0..<6).map { _ in letters.randomElement()! })
    }

    /// Runs so far on this clone.
    public var runs: Int { state.withLock { $0.runs } }

    func countRun() {
        state.withLock { $0.runs += 1 }
    }

    /// Clones, boots and prepares a clone: the library, the runner and the
    /// canary go to `~/wf`, and the `init` step records what the clone looks
    /// like before any run (its processes and its fingerprint, with the
    /// given probes).
    ///
    /// `tart run` runs under ``VMSupervisor``, which stops and deletes the
    /// clone if this process dies without doing so. With
    /// ``VMConfig/requireHostIsolation``, a clone that reaches the host's
    /// services is deleted and the start fails.
    public static func start(config: VMConfig, canary: URL, fingerprintProbes: [String], name: String = newName(),
                             bootSeconds: Int = 120) async throws -> VMClone {
        let environment = VMCommandLines.tartEnvironment()
        VMRegistry.shared.add(name, tart: config.tart)
        var runner: BackgroundProcess?
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).log")
        defer { try? FileManager.default.removeItem(at: log) }
        do {
            let cloned = try await HostProcess.run(config.tart, VMCommandLines.clone(base: config.base, name: name),
                                                   environment: environment, timeout: 180)
            guard cloned.status == 0 else { throw VMError("tart clone failed: \(cloned.stderrText.prefix(300))") }
            let arguments = VMSupervisor.arguments(parent: getpid(), tart: config.tart, name: name, log: log.path,
                                                   run: VMCommandLines.run(name: name))
            let started = try BackgroundProcess(VMSupervisor.perl, arguments, environment: environment, log: log)
            runner = started
            let ip = try await waitForAddress(config: config, name: name, runner: started, log: log, seconds: bootSeconds)
            try await waitForSSH(config: config, ip: ip, seconds: 60)
            let identity = try await install(config: config, ip: ip, canary: canary, fingerprintProbes: fingerprintProbes)
            try identity.hostReach.check(required: config.requireHostIsolation == true)
            return VMClone(name: name, ip: ip, identity: identity, config: config, runner: started)
        } catch {
            runner?.stop(grace: 1)
            VMRegistry.destroySync(name, tart: config.tart)
            VMRegistry.shared.remove(name)
            throw error
        }
    }

    /// The clone's address, once DHCP has given it one, polling in short
    /// waits so a `tart run` that exits early fails at once.
    static func waitForAddress(config: VMConfig, name: String, runner: BackgroundProcess, log: URL,
                               seconds: Int) async throws -> String {
        let deadline = Date().addingTimeInterval(Double(seconds))
        while Date() < deadline {
            guard runner.isRunning else {
                let text = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
                throw VMError("tart run stopped before the VM got an address: \(text.suffix(300))")
            }
            let result = try await HostProcess.run(config.tart, VMCommandLines.ip(name: name, wait: 5),
                                                   environment: VMCommandLines.tartEnvironment(), timeout: 30)
            let ip = result.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines)
            if result.status == 0, VMCommandLines.isAddress(ip) { return ip }
        }
        throw VMError("the VM \(name) got no address within \(seconds) s")
    }

    static func waitForSSH(config: VMConfig, ip: String, seconds: Int) async throws {
        let deadline = Date().addingTimeInterval(Double(seconds))
        var last = ""
        while Date() < deadline {
            let result = try await HostProcess.run("/usr/bin/ssh", try VMCommandLines.ssh(config, ip: ip, remote: ["true"]),
                                                   timeout: 15)
            if result.status == 0 { return }
            last = result.stderrText
            try await Task.sleep(for: .milliseconds(500))
        }
        throw VMError("ssh to \(ip) did not work within \(seconds) s: \(last.prefix(300))")
    }

    /// Puts the scripts and the canary in `~/wf` and runs the `init` step.
    static func install(config: VMConfig, ip: String, canary: URL, fingerprintProbes: [String]) async throws -> VMIdentity {
        let canaryData = try Data(contentsOf: canary)
        let shell = ["/bin/zsh", "-f", "-c"]
        // The first files go through a fixed command, before lib.zsh exists.
        let put = "mkdir -p \"$HOME/wf/bin\" && cat > \"$HOME/wf/$0\""
        for (path, data) in [("lib.zsh", Data(VMLibrary.script.utf8)), ("run.pl", Data(VMLibrary.runner.utf8)),
                             ("bin/wf-canary", canaryData)] {
            let words = shell + [put, path]
            let result = try await ssh(config: config, ip: ip, remote: quotedForLoginShell(words), stdin: data, timeout: 60)
            guard result.status == 0 else { throw VMError("cannot copy \(path) to the VM: \(result.stderrText.prefix(300))") }
        }
        var job = VMJob()
        job.setList("FPROBE", fingerprintProbes)
        let result = try await ssh(config: config, ip: ip, remote: VMSession.stepWords("init"), stdin: job.data, timeout: 120)
        let sections = VMSections(result.stdoutText)
        guard result.status == 0, sections.finished, let found = sections.text("ip"), VMCommandLines.isAddress(found) else {
            throw VMError("the init step failed in the VM: \(result.stderrText.prefix(300)) \(result.stdoutText.prefix(300))")
        }
        return VMIdentity(ip: found, mac: sections.text("mac") ?? "", hostname: sections.text("hostname") ?? "",
                          build: sections.text("build") ?? "", home: sections.text("home") ?? "",
                          hostReach: VMHostReach(parsing: sections.text("host-reach") ?? ""))
    }

    /// The remote words for a fixed script: ssh joins them with spaces for
    /// the login shell, so each is single-quoted. Only for grader-written text.
    static func quotedForLoginShell(_ words: [String]) -> [String] {
        words.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    }

    static func ssh(config: VMConfig, ip: String, remote: [String], stdin: Data?, timeout: Double) async throws -> HostProcessResult {
        var arguments = VMCommandLines.sshOptions(config) + ["\(config.user)@\(ip)", "--"]
        arguments += remote
        return try await HostProcess.run("/usr/bin/ssh", arguments, stdin: stdin, timeout: timeout)
    }

    /// Runs a step of the library on this clone.
    public func step(_ words: [String], stdin: Data, timeout: Double) async throws -> HostProcessResult {
        guard !state.withLock({ $0.destroyed }) else { throw VMError("the clone \(name) was already deleted") }
        return try await Self.ssh(config: config, ip: ip, remote: words, stdin: stdin, timeout: timeout)
    }

    /// Copies a template tarball to the clone once.
    public func ensureTemplate(_ digest: String, tarball: URL) async throws {
        guard !state.withLock({ $0.templates.contains(digest) }) else { return }
        let data = try Data(contentsOf: tarball)
        let result = try await step(VMSession.stepWords("put", "tpl/\(digest).tar"), stdin: data, timeout: 120)
        guard result.status == 0 else { throw VMError("cannot copy a template to the VM: \(result.stderrText.prefix(300))") }
        _ = state.withLock { $0.templates.insert(digest) }
    }

    /// Stops and deletes the clone. Safe to call twice.
    public func destroy() async {
        let first = state.withLock { current in
            defer { current.destroyed = true }
            return !current.destroyed
        }
        guard first else { return }
        let tart = config.tart
        let name = name
        let runner = runner
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            Thread {
                VMRegistry.destroySync(name, tart: tart)
                runner.stop(grace: 2)
                continuation.resume()
            }.start()
        }
        VMRegistry.shared.remove(name)
    }
}
