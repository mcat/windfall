import Darwin
import Foundation

/// Runs one shell command under the deny-default profile.
///
/// The process tree for a run is one pid that execs three times:
///
///     /bin/zsh -f -c '<limits script>'      new session and process group, outside the sandbox
///       exec /usr/bin/sandbox-exec -f profile.sb -D FIXTURE=... -D FAKEHOME=... -D REALHOME=... -D DEVELOPER_ROOT=...
///         exec /usr/bin/env -i HOME=... TMPDIR=... TMPPREFIX=... PATH=... LANG=en_US.UTF-8 TZ=UTC [DEVELOPER_DIR=...]
///           exec /bin/zsh -f -c '<command>'
///
/// The first shell runs a fixed script that sets the hard and soft limits and
/// execs the rest; the command only ever travels as an argument. After the
/// shell exits, or at the wall-clock limit, ``RunSweeper`` freezes and kills
/// whatever the command left running and checks that nothing of the run
/// survives. When something does survive, the run fails and the workspace
/// is quarantined (``SandboxWorkspace/quarantine(reason:)``), so nothing
/// outside the sandbox reads or removes it while a process of the command
/// may still change it.
public struct SandboxRunner: Sendable {
    public static let sandboxExec = "/usr/bin/sandbox-exec"
    /// The PATH the command sees, the one the eval references were verified with.
    public static let pinnedPath = "/usr/bin:/bin:/usr/sbin:/sbin"

    public var limits: SandboxLimits
    public var profile: SandboxProfile
    /// The folder denied as REALHOME, a real path. The account's home by default.
    public var realHome: String
    public var developerTools: SandboxPaths.DeveloperTools
    /// Extra `NAME=value` entries for the command's environment. The dry run
    /// uses it for git's read-only settings.
    public var additionalEnvironment: [String] = []

    public init(limits: SandboxLimits = .standard, realHome: String? = nil,
                developerTools: SandboxPaths.DeveloperTools? = nil, allowExecInFixture: Bool = false) {
        let tools = developerTools ?? SandboxPaths.developerTools()
        self.limits = limits
        self.realHome = realHome.map { SandboxPaths.realPath($0) ?? $0 } ?? SandboxPaths.userHome()
        self.developerTools = tools
        self.profile = SandboxProfile(allowExecInFixture: allowExecInFixture, xcodeDeveloperRoot: tools.isXcode,
                                      denySessionChanges: !RunSweeper.membershipCheckAvailable)
    }

    /// The command's whole environment.
    ///
    /// Beyond HOME, PATH, LANG and TZ: TMPDIR and TMPPREFIX point into the fake
    /// home, because the real temporary folders are outside the sandbox and
    /// `mktemp`, bsdtar, sort and zsh here-documents need one; DEVELOPER_DIR
    /// sends the xcrun shims (git, python3) to the tools the profile opens.
    public func environment(for workspace: SandboxWorkspace) -> [String] {
        var environment = [
            "HOME=\(workspace.home.path)",
            "TMPDIR=\(workspace.temporary.path)/",
            "TMPPREFIX=\(workspace.temporary.path)/zsh",
            "PATH=\(Self.pinnedPath)",
            "LANG=en_US.UTF-8",
            "TZ=UTC",
        ]
        if let directory = developerTools.developerDirectory { environment.append("DEVELOPER_DIR=\(directory)") }
        environment.append(contentsOf: additionalEnvironment)
        return environment
    }

    /// The fixed script of the outer shell: limits, then exec of the rest.
    static let limitsScript = """
        ulimit -HS -c 0 -f "$1" -u "$2" -t "$3" || { print -u2 "windfall-sandbox: cannot set limits"; exit 125; }
        shift 3
        exec "$@"
        """

    /// The full argv for `command`, starting with the outer shell.
    public func arguments(for command: String, in workspace: SandboxWorkspace, processLimit: Int) -> [String] {
        let bindings = SandboxProfile.Bindings(fixture: workspace.fixture.path, fakeHome: workspace.home.path,
                                               realHome: realHome, developerRoot: developerTools.root,
                                               readOnlyRoot: profile.readOnlyRoot)
        return ["/bin/zsh", "-f", "-c", Self.limitsScript, "windfall-sandbox",
                String(limits.fileSizeBlocks), String(processLimit), String(max(1, limits.cpuSeconds)),
                Self.sandboxExec, "-f", workspace.profileFile.path]
            + bindings.arguments
            + ["/usr/bin/env", "-i"] + environment(for: workspace)
            + ["/bin/zsh", "-f", "-c", command]
    }

    /// Runs `command` in `workspace.fixture`, or in `workingDirectory` for a
    /// read-only dry run, and blocks until it and everything it started are
    /// gone. `stdin` is a file to read from; /dev/null when nil.
    public func run(_ command: String, in workspace: SandboxWorkspace, stdin: URL? = nil,
                    workingDirectory: URL? = nil) -> SandboxRunResult {
        if let problem = checkSetup(workspace) { return failed(command, problem) }
        do {
            try profile.text.write(to: workspace.profileFile, atomically: true, encoding: .utf8)
        } catch {
            return failed(command, "cannot write the profile: \(error.localizedDescription)")
        }
        let processLimit = min(limits.processLimit(), Self.hardProcessLimit())
        let child: Spawner.Child
        do {
            child = try Spawner.spawn(Spawner.Options(
                executable: "/bin/zsh", arguments: arguments(for: command, in: workspace, processLimit: processLimit),
                environment: ["PATH=/usr/bin:/bin"], directory: (workingDirectory ?? workspace.fixture).path,
                stdinPath: stdin?.path))
        } catch {
            return failed(command, "\(error)")
        }
        let stdout = OutputCollector(fd: child.stdout, cap: limits.outputBytes)
        let stderr = OutputCollector(fd: child.stderr, cap: limits.outputBytes)
        let started = Date()
        var timedOut = false
        var diskLimitExceeded = false
        var nextDiskCheck = started.addingTimeInterval(0.2)
        while !Spawner.hasExited(child.pid) {
            let now = Date()
            if now.timeIntervalSince(started) >= limits.wallClockSeconds {
                timedOut = true
                break
            }
            if now >= nextDiskCheck {
                let usage = workspace.usage(byteLimit: limits.diskBytes, entryLimit: limits.diskEntries)
                if usage.bytes > limits.diskBytes || usage.entries > limits.diskEntries {
                    diskLimitExceeded = true
                    break
                }
                nextDiskCheck = now.addingTimeInterval(0.25)
            }
            usleep(5_000)
        }
        let duration = Date().timeIntervalSince(started)

        var failures: [String] = []
        let sweeper = RunSweeper(leader: child.pid, fixture: workspace.fixture.path, sentinel: workspace.sentinel.path)
        // Processes the group kill below takes down with the shell still count as killed.
        var stopped: [SandboxRunResult.ProcessRecord] = []
        if timedOut || diskLimitExceeded {
            stopped = sweeper.members()
            _ = killpg(child.pid, SIGKILL)
            _ = kill(child.pid, SIGKILL)
            for record in stopped { _ = kill(record.pid, SIGKILL) }
            let deadline = Date().addingTimeInterval(5)
            while !Spawner.hasExited(child.pid), Date() < deadline { usleep(5_000) }
        }
        // The shell is a zombie now and keeps its pid until the reap below.
        let sweep = sweeper.killAll()
        let status = WaitStatus(Spawner.reap(child.pid))
        let killed = (stopped + sweep.killed.filter { record in !stopped.contains { $0.pid == record.pid } })
            .sorted { $0.pid < $1.pid }
        if !sweep.survivors.isEmpty {
            let survivors = sweep.survivors.map { "\($0.command) (\($0.pid))" }.joined(separator: ", ")
            let moved = workspace.quarantine(reason: "processes of the run survived the sweep: " + survivors)
            failures.append("processes of the run survived the sweep: \(survivors); the workspace was quarantined at \(moved)")
        }
        if !stdout.wait(timeout: 2) || !stderr.wait(timeout: 2) {
            failures.append("the output pipes stayed open after every process of the run was gone")
        }
        let errorOutput = stderr.output
        if status.code != 0, errorOutput.text.hasPrefix("sandbox-exec: ") {
            failures.append("sandbox-exec refused to run: " + errorOutput.text.prefix(300))
        }
        if status.code == 125, errorOutput.text.hasPrefix("windfall-sandbox: ") {
            failures.append("the wrapper could not set the limits")
        }
        return SandboxRunResult(
            command: command, exitCode: status.code, signal: status.signal, status: status.shellStatus,
            timedOut: timedOut, diskLimitExceeded: diskLimitExceeded, durationSeconds: duration,
            stdout: stdout.output, stderr: errorOutput, leftoverProcesses: killed, survivors: sweep.survivors,
            runnerFailures: failures, survivorCheck: Self.survivorCheckMethod,
            limits: limits, processLimit: processLimit)
    }

    /// A pre-approval dry run (roadmap item 19): the read-only profile, with
    /// `workingDirectory` readable after the real-home deny and never writable.
    /// Writes are denied everywhere but /dev/null and the standard streams.
    public func runReadOnly(_ command: String, in workspace: SandboxWorkspace, workingDirectory: URL,
                            stdin: URL? = nil) -> SandboxRunResult {
        guard Self.isEligibleDryRunDirectory(workingDirectory.path) else {
            return failed(command, "the read-only dry-run folder is not eligible: \(workingDirectory.path)")
        }
        var copy = self
        copy.limits = .readOnly
        copy.profile.readOnly = true
        copy.profile.readOnlyRoot = SandboxPaths.realPath(workingDirectory.path) ?? workingDirectory.path
        copy.additionalEnvironment = [
            "GIT_OPTIONAL_LOCKS=0", "GIT_CONFIG_NOSYSTEM=1", "GIT_PAGER=cat", "PAGER=cat",
            "GIT_TERMINAL_PROMPT=0", "GIT_CONFIG_COUNT=3",
            "GIT_CONFIG_KEY_0=core.fsmonitor", "GIT_CONFIG_VALUE_0=false",
            "GIT_CONFIG_KEY_1=core.pager", "GIT_CONFIG_VALUE_1=cat",
            "GIT_CONFIG_KEY_2=diff.external", "GIT_CONFIG_VALUE_2=",
        ]
        return copy.run(command, in: workspace, stdin: stdin, workingDirectory: workingDirectory)
    }

    /// True when a dry run may read `path`: it exists, is not `/`, the real
    /// home, or an ancestor of the real home. A folder inside the home is fine.
    public static func isEligibleDryRunDirectory(_ path: String, home: String = SandboxPaths.userHome()) -> Bool {
        guard let real = SandboxPaths.realPath(path) else { return false }
        let realHome = SandboxPaths.realPath(home) ?? home
        if real == "/" || real == realHome { return false }
        return !SandboxPaths.isInside(realHome, real)
    }

    /// ``runReadOnly(_:in:workingDirectory:stdin:)`` on a thread of its own.
    public func runReadOnlyOnThread(_ command: String, in workspace: SandboxWorkspace, workingDirectory: URL,
                                    stdin: URL? = nil) async -> SandboxRunResult {
        await withCheckedContinuation { continuation in
            let thread = Thread {
                continuation.resume(returning: self.runReadOnly(command, in: workspace, workingDirectory: workingDirectory, stdin: stdin))
            }
            thread.name = "windfall-sandbox-readonly"
            thread.start()
        }
    }

    /// ``run(_:in:stdin:workingDirectory:)`` on a thread of its own, so a
    /// caller in async code does not block a thread of the cooperative pool
    /// for the whole run.
    public func runOnThread(_ command: String, in workspace: SandboxWorkspace, stdin: URL? = nil,
                            workingDirectory: URL? = nil) async -> SandboxRunResult {
        await withCheckedContinuation { continuation in
            let thread = Thread {
                continuation.resume(returning: self.run(command, in: workspace, stdin: stdin, workingDirectory: workingDirectory))
            }
            thread.name = "windfall-sandbox-run"
            thread.start()
        }
    }

    /// Why a run cannot start, or nil.
    func checkSetup(_ workspace: SandboxWorkspace) -> String? {
        guard FileManager.default.isExecutableFile(atPath: Self.sandboxExec) else {
            return "\(Self.sandboxExec) is missing; this macOS has no sandbox-exec"
        }
        if let path = workspace.quarantinedPath {
            return "the workspace was quarantined at \(path) after an earlier run left a process alive"
        }
        for folder in [workspace.fixture.path, workspace.home.path] {
            guard SandboxPaths.realPath(folder) == folder else {
                return "\(folder) is not a real path or does not exist"
            }
            if SandboxPaths.isInside(folder, realHome) {
                return "\(folder) is inside REALHOME (\(realHome)), which the profile denies entirely"
            }
        }
        return nil
    }

    /// How runs recognise their processes on this Mac: "sandbox" when
    /// sandbox_check is available, so processes that left the process group are
    /// found too, else "process-group".
    public static var survivorCheckMethod: String {
        RunSweeper.membershipCheckAvailable ? "sandbox" : "process-group"
    }

    /// The current hard RLIMIT_NPROC, the most a run may get.
    static func hardProcessLimit() -> Int {
        var limit = rlimit()
        guard getrlimit(RLIMIT_NPROC, &limit) == 0, limit.rlim_max < rlim_t(Int32.max) else { return Int(Int32.max) }
        return Int(limit.rlim_max)
    }

    func failed(_ command: String, _ problem: String) -> SandboxRunResult {
        SandboxRunResult(command: command, exitCode: nil, signal: nil, status: -1, timedOut: false,
                         diskLimitExceeded: false, durationSeconds: 0, stdout: .empty, stderr: .empty,
                         leftoverProcesses: [], survivors: [], runnerFailures: [problem],
                         survivorCheck: Self.survivorCheckMethod,
                         limits: limits, processLimit: 0)
    }
}
