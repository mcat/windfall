import Foundation
import Testing
@testable import WindfallVM

/// Timeouts of host processes and cleanup when a clone fails to come up,
/// with a stand-in for tart that only logs what it was asked to do.
@Suite struct VMLifecycleTests {
    static func scratch() throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("windfall-vm-life-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A fake tart: logs its arguments, `run` sleeps, `ip` answers `ip`, `list` prints `list`.
    static func fakeTart(in folder: URL, ip: String = "exit 1", list: String = "[]") throws -> (tart: URL, log: URL) {
        let log = folder.appendingPathComponent("tart.log")
        let tart = folder.appendingPathComponent("tart")
        let script = """
            #!/bin/zsh -f
            print -r -- "$*" >> '\(log.path)'
            case $1 in
              (clone|stop|delete) exit 0 ;;
              (run) exec /bin/sleep 30 ;;
              (ip) \(ip) ;;
              (list) print -r -- '\(list)' ;;
            esac
            """
        try script.write(to: tart, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tart.path)
        return (tart, log)
    }

    /// A fake tart that keeps which VMs run as files, with one VM of another
    /// process always running, and logs how many run after each `run`.
    static func countingTart(in folder: URL) throws -> (tart: URL, log: URL) {
        let log = folder.appendingPathComponent("tart.log")
        let tart = folder.appendingPathComponent("tart")
        let state = folder.appendingPathComponent("state").path
        try FileManager.default.createDirectory(atPath: state, withIntermediateDirectories: true)
        let script = """
            #!/bin/zsh -f
            d='\(state)'
            case $1 in
              (clone|ip) print -r -- "$1 $2" >> '\(log.path)' ;|
              (clone) exit 0 ;;
              (ip) /bin/sleep 0.2; exit 1 ;;
              (run)
                : > $d/$2
                n=( $d/*(N) )
                print -r -- "run $2 -> running $(( $#n + 1 ))" >> '\(log.path)'
                trap "rm -f $d/$2; exit 0" TERM
                /bin/sleep 30 & wait
                rm -f $d/$2 ;;
              (stop|delete) rm -f $d/$2; print -r -- "$1 $2" >> '\(log.path)' ;;
              (list)
                print -rn -- '[{"Name":"another-vm","Running":true}'
                for f in $d/*(N); do print -rn -- ',{"Name":"'${f:t}'","Running":true}'; done
                print -r -- ']' ;;
            esac
            """
        try script.write(to: tart, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tart.path)
        return (tart, log)
    }

    static func config(tart: URL) -> VMConfig {
        VMConfig(base: "windfall-base", user: "windfall", identityFile: "/dev/null", knownHostsFile: "/dev/null",
                 hostKeyAlias: "windfall-vm", tart: tart.path)
    }

    /// Polls until `condition` holds or `seconds` pass.
    static func eventually(_ seconds: Double, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            usleep(100_000)
        }
        return condition()
    }

    @Test func twoStartsAtOnceNeverRunAThirdVM() async throws {
        let folder = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let fake = try Self.countingTart(in: folder)
        let pool = VMPool(config: Self.config(tart: fake.tart), canary: URL(fileURLWithPath: "/bin/true"), bootSeconds: 2,
                          licencePoll: 0.2)
        // Both runs fail, since the fake gives no address; what counts is how many VMs ran at once.
        async let first: Void = { _ = try? await pool.run(fresh: false) { _ in (0, true) } }()
        async let second: Void = { _ = try? await pool.run(fresh: false) { _ in (0, true) } }()
        _ = await (first, second)
        await pool.shutdown()
        let log = try String(contentsOf: fake.log, encoding: .utf8).split(separator: "\n").map(String.init)
        let counts = log.compactMap { line in line.range(of: "-> running ").map { Int(line[$0.upperBound...]) ?? 0 } }
        #expect(VMRegistry.running(inListing: Data(#"[{"Name":"another-vm","Running":true},{"Name":"x","State":"stopped"}]"#.utf8))
                == ["another-vm"])
        #expect(counts.count == 2, "\(log)")
        #expect(counts.allSatisfy { $0 <= 2 }, "a third VM ran: \(log)")
        #expect(log.filter { $0.hasPrefix("delete ") }.count == 2, "\(log)")
    }

    @Test func aKilledGraderStillHasItsCloneStoppedAndDeleted() throws {
        let folder = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let fake = try Self.fakeTart(in: folder)
        let bootLog = folder.appendingPathComponent("boot.log")
        FileManager.default.createFile(atPath: bootLog.path, contents: Data())
        let name = "wf-grade-1-abcdef"
        // A stand-in grader: a shell that starts the supervisor, as the grader does, then waits.
        let grader = Process()
        grader.executableURL = URL(fileURLWithPath: "/bin/zsh")
        grader.arguments = ["-f", "-c", "s=$1; shift; \(VMSupervisor.perl) -e \"$s\" $$ \"$@\" & wait", "zsh", VMSupervisor.script,
                            fake.tart.path, name, bootLog.path] + VMCommandLines.run(name: name)
        try grader.run()
        let started = Self.eventually(10) { ((try? String(contentsOf: fake.log, encoding: .utf8)) ?? "").contains("run \(name)") }
        #expect(started)
        kill(grader.processIdentifier, SIGKILL)
        grader.waitUntilExit()
        let cleaned = Self.eventually(10) { ((try? String(contentsOf: fake.log, encoding: .utf8)) ?? "").contains("delete \(name)") }
        let log = try String(contentsOf: fake.log, encoding: .utf8)
        #expect(cleaned, "\(log)")
        #expect(log.contains("stop \(name) --timeout 2\ndelete \(name)\n"), "\(log)")
        #expect(!FileManager.default.fileExists(atPath: bootLog.path))
    }

    @Test func aTermPassesToTartRunAndLeavesTheCloneToTheGrader() throws {
        let folder = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let fake = try Self.fakeTart(in: folder)
        let name = "wf-grade-1-ghijkl"
        let runner = try BackgroundProcess(VMSupervisor.perl, VMSupervisor.arguments(parent: getpid(), tart: fake.tart.path, name: name,
                                                                                     log: "", run: VMCommandLines.run(name: name)),
                                           log: folder.appendingPathComponent("boot.log"))
        #expect(Self.eventually(10) { ((try? String(contentsOf: fake.log, encoding: .utf8)) ?? "").contains("run \(name)") })
        runner.stop(grace: 5)
        #expect(!runner.isRunning)
        let log = try String(contentsOf: fake.log, encoding: .utf8)
        #expect(log == "run \(name) --no-graphics --no-audio --no-clipboard --net-host\n", "\(log)")
    }

    @Test func aProcessPastItsLimitIsKilled() async throws {
        let started = Date()
        let result = try await HostProcess.run("/bin/sleep", ["30"], timeout: 0.5)
        #expect(result.timedOut)
        #expect(result.status == 128 + SIGTERM)
        #expect(Date().timeIntervalSince(started) < 5)
    }

    @Test func aProcessThatIgnoresTermIsKilledAnyway() async throws {
        let started = Date()
        let result = try await HostProcess.run("/bin/zsh", ["-f", "-c", "trap '' TERM; /bin/sleep 30 & wait"], timeout: 0.5)
        #expect(result.timedOut)
        #expect(Date().timeIntervalSince(started) < 10)
    }

    @Test func stdinStdoutStderrAndStatusComeBack() async throws {
        let result = try await HostProcess.run("/bin/zsh", ["-f", "-c", "cat; print -u2 oops; exit 3"], stdin: Data("in\n".utf8),
                                               timeout: 10)
        #expect(result.stdoutText == "in\n" && result.stderrText == "oops\n" && result.status == 3 && !result.timedOut)
    }

    @Test func aMissingProgramIsAnError() async {
        await #expect(throws: VMError.self) { try await HostProcess.run("/nonexistent/tart", [], timeout: 5) }
    }

    @Test func aCloneThatGetsNoAddressIsStoppedAndDeleted() async throws {
        let folder = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let fake = try Self.fakeTart(in: folder)
        let config = VMConfig(base: "windfall-base", user: "windfall", identityFile: "/dev/null", knownHostsFile: "/dev/null",
                              hostKeyAlias: "windfall-vm", tart: fake.tart.path)
        await #expect(throws: VMError.self) {
            _ = try await VMClone.start(config: config, canary: URL(fileURLWithPath: "/bin/true"), fingerprintProbes: [], bootSeconds: 2)
        }
        let log = try String(contentsOf: fake.log, encoding: .utf8).split(separator: "\n").map(String.init)
        let name = try #require(log.first?.split(separator: " ").last.map(String.init))
        #expect(name.hasPrefix(VMClone.namePrefix))
        #expect(log.first == "clone windfall-base \(name)")
        #expect(log.contains("run \(name) --no-graphics --no-audio --no-clipboard --net-host"))
        #expect(log.contains("stop \(name) --timeout 2") && log.last == "delete \(name)")
        #expect(!log.contains { $0.contains("windfall-base") && !$0.hasPrefix("clone ") }, "the base VM was touched: \(log)")
        #expect(!VMRegistry.shared.liveNames.contains(name))
    }

    @Test func registryCleanupDeletesEveryLiveClone() throws {
        let folder = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let fake = try Self.fakeTart(in: folder)
        let registry = VMRegistry()
        registry.add("wf-grade-1-aaaaaa", tart: fake.tart.path)
        registry.add("wf-grade-1-bbbbbb", tart: fake.tart.path)
        registry.cleanupAllSync()
        let log = try String(contentsOf: fake.log, encoding: .utf8)
        #expect(log == "stop wf-grade-1-aaaaaa --timeout 2\ndelete wf-grade-1-aaaaaa\nstop wf-grade-1-bbbbbb --timeout 2\ndelete wf-grade-1-bbbbbb\n")
        #expect(registry.liveNames.isEmpty)
        registry.cleanupAllSync()
        #expect(try String(contentsOf: fake.log, encoding: .utf8) == log)
    }

    @Test func theSweepDeletesOnlyLeftovers() async throws {
        let folder = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let mine = VMClone.newName()
        // A reviewer's clone with the prefix but not the grader's form stays, running or not.
        let list = #"[{"Name":"windfall-base"},{"Name":"wf-grade-1-zzzzzz"},{"Name":"\#(mine)"},"#
            + #"{"Name":"wf-grade-review-sweep1","Running":false},{"Name":"wf-grade-review-grading-abcdef","Running":true}]"#
        let fake = try Self.fakeTart(in: folder, list: list)
        // Pid 1 is launchd, which is alive, so its clone stays; this process's own clone stays too.
        let swept = await VMRegistry.sweepLeftovers(tart: fake.tart.path)
        #expect(swept.isEmpty)
        let log = try String(contentsOf: fake.log, encoding: .utf8)
        #expect(log == "list --format json\n")
    }
}
