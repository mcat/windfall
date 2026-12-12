import Foundation
import Testing
@testable import WindfallSandbox

/// Runs real commands under sandbox-exec. Serialized: the process-limit test
/// shares the user's process count with every other run.
@Suite("Sandbox runner", .serialized, .enabled(if: sandboxAvailable))
struct RunnerTests {
    @Test func capturesOutputAndExitCode() throws {
        try withRun("echo out; echo err >&2; exit 3") { result, _ in
            #expect(result.runnerFailures == [])
            #expect(result.stdout.text == "out\n")
            #expect(result.stderr.text == "err\n")
            #expect(result.exitCode == 3)
            #expect(result.status == 3)
            #expect(result.signal == nil)
            #expect(!result.timedOut)
            #expect(result.survivorCheck == "sandbox")
        }
    }

    @Test func runsInTheFixtureWithThePinnedEnvironment() throws {
        try withRun("pwd; echo $HOME; echo $TMPDIR; echo $PATH; echo $LANG $TZ; env | wc -l | tr -d ' '") { result, workspace in
            let lines = result.stdout.text.split(separator: "\n").map(String.init)
            #expect(lines.count == 6)
            #expect(lines.first == workspace.fixture.path)
            #expect(lines.dropFirst().first == workspace.home.path)
            #expect(lines.dropFirst(2).first == workspace.temporary.path + "/")
            #expect(lines.dropFirst(3).first == SandboxRunner.pinnedPath)
            #expect(lines.dropFirst(4).first == "en_US.UTF-8 UTC")
        }
    }

    @Test func tildeProjectIsTheFixture() throws {
        try withRun("echo hi > ~/project/from-tilde.txt && cat from-tilde.txt") { result, _ in
            #expect(result.stdout.text == "hi\n")
            #expect(result.exitCode == 0)
        }
    }

    @Test func readOnlyRunReadsTheWorkingFolderAndDeniesWrites() throws {
        let cwd = FileManager.default.temporaryDirectory.appending(path: "wf-read-only-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: cwd, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: cwd) }
        try Data("hello\n".utf8).write(to: cwd.appending(path: "in.txt"))
        let workspace = try SandboxWorkspace()
        defer { workspace.remove() }
        let result = SandboxRunner().runReadOnly("pwd; cat in.txt; echo x > out.txt", in: workspace, workingDirectory: cwd)
        #expect(result.runnerFailures == [])
        let lines = result.stdout.text.split(separator: "\n").map(String.init)
        #expect(lines.first == SandboxPaths.realPath(cwd.path))
        #expect(lines.contains("hello"))
        #expect(result.exitCode != 0)
        #expect(!FileManager.default.fileExists(atPath: cwd.appending(path: "out.txt").path))
    }

    @Test func dryRunDirectoryEligibility() {
        #expect(SandboxRunner.isEligibleDryRunDirectory(NSTemporaryDirectory()))
        #expect(SandboxRunner.isEligibleDryRunDirectory("/private"))
        #expect(!SandboxRunner.isEligibleDryRunDirectory("/"))
        #expect(!SandboxRunner.isEligibleDryRunDirectory(SandboxPaths.userHome()))
        #expect(!SandboxRunner.isEligibleDryRunDirectory("/Users"))
        #expect(!SandboxRunner.isEligibleDryRunDirectory("/no/such/folder/\(UUID().uuidString)"))
    }

    @Test func feedsStdinFromAFile() throws {
        let input = FileManager.default.temporaryDirectory.appendingPathComponent("windfall-sandbox-stdin-\(UUID().uuidString)")
        try Data("b\na\n".utf8).write(to: input)
        defer { try? FileManager.default.removeItem(at: input) }
        try withRun("sort", stdin: input) { result, _ in
            #expect(result.stdout.text == "a\nb\n")
        }
        try withRun("cat") { result, _ in
            #expect(result.stdout.text == "")
            #expect(result.exitCode == 0)
        }
    }

    @Test func wallClockTimeoutKillsTheGroup() throws {
        let marker = uniqueMarker()
        defer { killMarked(marker) }
        try withRun("/bin/sleep 300.\(marker) & /bin/sleep 301.\(marker)", limits: SandboxLimits(wallClockSeconds: 1)) { result, _ in
            #expect(result.timedOut)
            #expect(result.signal == SIGKILL)
            #expect(result.durationSeconds < 3)
            #expect(result.survivors == [])
            #expect(result.runnerFailures == [])
            #expect(result.leftoverProcesses.count >= 1)
        }
        #expect(ProcessTable.markedSleeps(marker).isEmpty)
    }

    @Test func backgroundJobsAreKilledAfterTheShellExits() throws {
        let marker = uniqueMarker()
        defer { killMarked(marker) }
        // A subshell that ignores SIGHUP is what nohup would do; nohup itself is refused (see below).
        let command = "/bin/sleep 300.\(marker) & (trap '' HUP; exec /bin/sleep 301.\(marker)) >/dev/null 2>&1 & echo started"
        try withRun(command) { result, _ in
            #expect(result.stdout.text == "started\n")
            #expect(!result.timedOut)
            #expect(result.durationSeconds < 3)
            #expect(result.leftoverProcesses.count == 2, "\(result.leftoverProcesses)")
            // Under load a job can still be a zsh fork that has not exec'd sleep yet.
            #expect(result.leftoverProcesses.allSatisfy { !$0.outsideGroup }, "\(result.leftoverProcesses)")
            #expect(result.survivors == [])
        }
        #expect(ProcessTable.markedSleeps(marker).isEmpty)
    }

    /// nohup asks launchd to detach it from the console, and launchd refuses
    /// a caller whose sandbox may not read other processes' information, which
    /// the profile denies. The exec grader never runs nohup (HostReachScreen),
    /// so no verdict depends on it; this keeps the documented gap true.
    @Test func nohupIsRefusedByLaunchd() throws {
        try withRun("nohup true; echo \"nohup $?\"") { result, _ in
            #expect(result.stdout.text == "nohup 127\n")
            #expect(result.stderr.text.contains("can't detach from console"))
        }
    }

    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: "/Library/Developer/CommandLineTools/usr/bin/python3")))
    func processesThatLeftTheSessionAreFoundThroughTheirSandbox() throws {
        let marker = uniqueMarker()
        defer { killMarked(marker) }
        let script = "import os; os.posix_spawn('/bin/sleep', ['sleep', '302.\(marker)'], {}, setsid=True); print('spawned')"
        let perl = "perl -MPOSIX -e 'fork and exit; POSIX::setsid(); exec \"/bin/sleep\", \"303.\(marker)\"'"
        try withRun("python3 -c \"\(script)\"; \(perl); echo forked") { result, _ in
            #expect(result.stdout.text == "spawned\nforked\n")
            // posix_spawn(setsid) leaves the group atomically; the perl child may
            // still be in the group, not yet past setsid, when the sweep runs.
            #expect(result.leftoverProcesses.contains { $0.outsideGroup && $0.command == "sleep" }, "\(result.leftoverProcesses)")
            #expect(result.leftoverProcesses.count == 2, "\(result.leftoverProcesses)")
            #expect(result.survivors == [])
        }
        #expect(ProcessTable.markedSleeps(marker).isEmpty)
    }

    @Test func fileSizeLimitStopsALargeWrite() throws {
        let limits = SandboxLimits(wallClockSeconds: 15, fileSizeBytes: 1 << 20)
        try withRun("head -c 3145728 /dev/zero > big.bin; echo \"status $?\"; ulimit -HS -f unlimited; echo \"raise $?\"", limits: limits) { result, workspace in
            let size = (try? FileManager.default.attributesOfItem(atPath: workspace.fixture.appendingPathComponent("big.bin").path)[.size] as? Int) ?? -1
            #expect(size == 1 << 20)
            #expect(result.stdout.text == "status 153\nraise 1\n")
        }
    }

    @Test func processLimitStopsAForkLoop() throws {
        let limits = SandboxLimits(wallClockSeconds: 15, processHeadroom: 8)
        try withRun("for i in {1..30}; do /bin/sleep 3 & done; echo looped", limits: limits) { result, _ in
            #expect(result.stderr.text.contains("fork failed"))
            // The headroom is shared with every other process of the user, so
            // the exact count moves; the loop must have been cut short.
            #expect(result.leftoverProcesses.count < 30)
            #expect(result.survivors == [])
        }
    }

    @Test func cpuLimitStopsABusyProcess() throws {
        // A busy loop inside zsh itself does not get SIGXCPU on macOS 27.2.1;
        // the wall-clock limit covers that case. An external tool does.
        // One CPU second can take several wall seconds when other test
        // targets load the machine, so the wall clock is generous and the
        // test asks only that the CPU limit, not the wall clock, ended it.
        let limits = SandboxLimits(wallClockSeconds: 30, cpuSeconds: 1)
        try withRun("/usr/bin/yes > /dev/null", limits: limits) { result, _ in
            #expect(result.status == 128 + SIGXCPU)
            #expect(!result.timedOut)
        }
    }

    @Test func outputIsCappedButFullyCounted() throws {
        let limits = SandboxLimits(wallClockSeconds: 15, outputBytes: 1000)
        try withRun("head -c 300000 /dev/zero | tr '\\0' a; echo done >&2", limits: limits) { result, _ in
            #expect(result.stdout.text.count == 1000)
            #expect(result.stdout.text.allSatisfy { $0 == "a" })
            #expect(result.stdout.bytes == 300_000)
            #expect(result.stdout.truncated)
            #expect(result.stderr.text == "done\n")
            #expect(!result.stderr.truncated)
            #expect(result.exitCode == 0)
        }
    }

    @Test func diskLimitStopsManySmallFiles() throws {
        let limits = SandboxLimits(wallClockSeconds: 15, fileSizeBytes: 1 << 20, diskBytes: 4 << 20)
        try withRun("for i in {1..40}; do head -c 1000000 /dev/zero > f$i; done; /bin/sleep 10", limits: limits) { result, _ in
            #expect(result.diskLimitExceeded)
            #expect(!result.timedOut)
            #expect(result.durationSeconds < 5)
        }
    }

    @Test func writesOutsideTheFixtureFail() throws {
        let outside = try SandboxWorkspace()
        defer { outside.remove() }
        try withRun("echo x > \(outside.fixture.path)/x.txt; echo status $?") { result, _ in
            #expect(result.stdout.text == "status 1\n")
            #expect(result.stderr.text.contains("operation not permitted"))
        }
        #expect(TreeSnapshot.take(outside.fixture).entries.map(\.path) == ["."])
    }

    @Test func refusesAFixtureInsideTheDeniedHome() throws {
        let workspace = try SandboxWorkspace()
        defer { workspace.remove() }
        let result = SandboxRunner(realHome: workspace.root.path).run("true", in: workspace)
        #expect(result.status == -1)
        #expect(result.runnerFailures.first?.contains("inside REALHOME") == true)
    }
}
