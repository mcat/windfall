import Darwin
import Foundation
import Testing
import WindfallCLI

/// Locates the products folder this test bundle was built into.
private final class BundleMarker {}

/// The `windfall` binary next to this test bundle, or nil when it was not built.
let builtWindfall: String? = {
    let products = Bundle(for: BundleMarker.self).bundleURL.deletingLastPathComponent()
    let path = products.appending(path: "windfall").path
    return FileManager.default.isExecutableFile(atPath: path) ? path : nil
}()

/// The built `windfall` binary, run as the shell would run it: stdout must
/// carry only the approved command, whatever else is shown.
///
/// Each run gets a temporary HOME, WINDFALL_HOME and TMPDIR, answers from the
/// fake model, and starts in a new session with no controlling terminal, so
/// nothing can be asked and nothing reaches the real terminal.
@Suite(.enabled(if: builtWindfall != nil, "build the windfall product first"))
struct EmitOutputTests {
    static let fakeAnswers = """
        [{"match": "list the files", "command": "ls -1", "explanation": "Lists files."},
         {"match": "explain ls", "command": "echo widget-request"},
         {"match": "ls -la", "text": "Lists every file.\\necho SHOULD-NOT-RUN"},
         {"match": "lsx_missing", "command": "ls -1", "explanation": "Lists files."},
         {"match": "brief_target", "text": "It failed because `touch BACKTICK_RAN` exited > report.txt\\nNext: touch NEXT_RAN"}]
        """

    /// Runs the binary detached from any terminal and returns stdout, stderr and the exit status.
    static func run(_ arguments: [String], environment extra: [String: String] = [:]) throws -> (out: String, err: String, status: Int32) {
        let root = FileManager.default.temporaryDirectory.appending(path: "wf-emit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fake = root.appending(path: "fake.json")
        try fakeAnswers.write(to: fake, atomically: true, encoding: .utf8)
        var environment = [
            "HOME": root.path, "WINDFALL_HOME": root.appending(path: "wf").path, "TMPDIR": root.path + "/",
            "PATH": "/usr/bin:/bin", "WINDFALL_FAKE_MODEL": fake.path, "NO_COLOR": "1",
        ]
        environment.merge(extra) { $1 }
        return try spawnDetached([try #require(builtWindfall)] + arguments, environment: environment, cwd: root.path)
    }

    @Test func emitWithoutATerminalPrintsNothing() throws {
        let run = try Self.run(["--emit", "--", "list the files"])
        #expect(run.out == "")
        #expect(run.status == 130)
        #expect(run.err.contains("no terminal to ask on"))
    }

    @Test func aSafeEditIsPrintedAloneForTheShellToRun() throws {
        let run = try Self.run(["--emit", "--edited", "--", "ls -la"])
        #expect(run.out == "ls -la\n")
        #expect(run.status == 0)
    }

    @Test func aRiskyEditIsNotPrintedWithoutAnAnswer() throws {
        let run = try Self.run(["--emit", "--edited", "--", "rm -rf build"])
        #expect(run.out == "")
        #expect(run.status == 130)
    }

    @Test func theWidgetFixPrintsOnlyTheFixedCommand() throws {
        let run = try Self.run(["--widget", "--fix"], environment: ["WINDFALL_LAST_COMMAND": "lsx_missing -1", "WINDFALL_LAST_STATUS": "127"])
        #expect(run.out == "ls -1\n")
        #expect(run.status == 0)
        #expect(run.err.hasPrefix("fix for exit 127: lsx_missing → ls"))
    }

    /// Under a locale that is not UTF-8, notes use ASCII, which zsh can show.
    @Test func aNonUTF8LocaleGetsASCIINotes() throws {
        let run = try Self.run(["--widget", "--fix"], environment: [
            "WINDFALL_LAST_COMMAND": "lsx_missing -1", "WINDFALL_LAST_STATUS": "127", "LC_ALL": "C", "LANG": "C",
        ])
        #expect(run.err.hasPrefix("fix for exit 127: lsx_missing -> ls"))
        #expect(!run.err.contains("→"))
    }

    /// The answer to `wf --brief ?` is text, and under --emit text never
    /// reaches stdout, which the shell runs: not with --brief in any place.
    @Test(arguments: [
        ["--emit", "--brief", "--", "?"],
        ["--emit", "--", "explain", "--brief"],
        ["--emit", "explain", "--brief"],
        ["--emit", "?", "--brief", "why", "did", "it", "fail"],
        ["--emit", "--brief", "--", "explain this error"],
    ])
    func aBriefAnswerNeverReachesStdout(_ arguments: [String]) throws {
        let run = try Self.run(arguments, environment: ["WINDFALL_LAST_COMMAND": "cat brief_target.txt", "WINDFALL_LAST_STATUS": "1"])
        #expect(run.out == "", "stdout under --emit: \(run.out)")
        #expect(run.err.contains("BACKTICK_RAN"), "the answer is shown on the terminal: \(run.err)")
        #expect(run.status == 0)
    }

    @Test func aFixForAStoppedJobIsRefused() throws {
        let run = try Self.run(["--widget", "--fix"], environment: ["WINDFALL_LAST_COMMAND": "sleep 30", "WINDFALL_LAST_STATUS": "146"])
        #expect(run.out == "" && run.status == 1)
        #expect(run.err.contains("stopped"))
    }

    @Test func aFixNeedsAFailedCommand() throws {
        let none = try Self.run(["--widget", "--fix"])
        #expect(none.out == "" && none.status == 1)
        let worked = try Self.run(["--widget", "--fix"], environment: ["WINDFALL_LAST_COMMAND": "ls", "WINDFALL_LAST_STATUS": "0"])
        #expect(worked.out == "" && worked.status == 1)
        #expect(worked.err == "your last command worked, so there is nothing to fix\n")
    }

    @Test func learnSavesASuccessAndSkipsDestructiveCommands() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "wf-learn-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let env = ["WINDFALL_HOME": root.path]
        #expect(try Self.run(["--learn", "du -sh *", "--", "how big is this"], environment: env).status == 0)
        #expect(try Self.run(["--learn", "rm -rf build", "--", "clean up"], environment: env).status == 0)
        let saved = try String(contentsOf: root.appending(path: "history.jsonl"), encoding: .utf8)
        #expect(saved.contains("du -sh *"))
        #expect(!saved.contains("rm -rf"))
        // A command suggested for a question about the output is not saved under the question.
        #expect(try Self.run(["--learn", "ls -1", "--", "? why did it fail"], environment: env).status == 0)
        #expect(try Self.run(["--learn", "ls -1", "?", "why", "did", "it", "fail"], environment: env).status == 0)
        let after = try String(contentsOf: root.appending(path: "history.jsonl"), encoding: .utf8)
        #expect(!after.contains("why did it fail"))
    }

    @Test func aBareWindfallPrintsTheShortHelp() throws {
        let run = try Self.run([])
        #expect(run.status == 0)
        #expect(run.out == Usage.short)
    }

    /// A quoted `wf "explain ls"` reaches windfall as an --emit request. Its
    /// text must go to the terminal: the shell would run anything on stdout.
    @Test(arguments: [
        ["--emit", "--", "explain ls -la"],
        ["--emit", "--", "forget"],
        ["--emit", "--", "shell --status"],
        ["--emit", "--", "shell"],
        ["--emit", "--help"],
        ["--emit", "--version"],
    ])
    func emitNeverPrintsTextOnStdout(_ arguments: [String]) throws {
        let run = try Self.run(arguments)
        #expect(run.out == "", "stdout under --emit: \(run.out)")
        #expect(!run.err.isEmpty)
    }

    /// Ctrl-G with a question about the last output hands it back to the
    /// shell to ask with wf (exit 12, nothing printed, no model call);
    /// anything else stays a request.
    @Test func theWidgetHandsBackQuestionsAndKeepsRequests() throws {
        let last = ["WINDFALL_LAST_COMMAND": "lsx_missing -1", "WINDFALL_LAST_STATUS": "127"]
        let question = try Self.run(["--widget", "--", "? why did it fail"], environment: last)
        #expect(question.status == 12)
        #expect(question.out.isEmpty && question.err.isEmpty)
        let request = try Self.run(["--widget", "--", "explain ls -la"], environment: last)
        #expect(request.status == 0)
        #expect(request.out == "echo widget-request\n")
    }

    @Test func prewarmWithTheFakeModelIsANoOp() throws {
        let run = try Self.run(["prewarm"])
        #expect(run.status == 0 && run.out.isEmpty && run.err.isEmpty)
    }
}

/// posix_spawn with POSIX_SPAWN_SETSID: the child has no controlling terminal.
func spawnDetached(_ argv: [String], environment: [String: String], cwd: String) throws -> (out: String, err: String, status: Int32) {
    var outPipe: [Int32] = [-1, -1]
    var errPipe: [Int32] = [-1, -1]
    guard pipe(&outPipe) == 0, pipe(&errPipe) == 0 else { throw POSIXError(.EIO) }
    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
    posix_spawn_file_actions_adddup2(&actions, outPipe[1], STDOUT_FILENO)
    posix_spawn_file_actions_adddup2(&actions, errPipe[1], STDERR_FILENO)
    for fd in outPipe + errPipe { posix_spawn_file_actions_addclose(&actions, fd) }
    posix_spawn_file_actions_addchdir(&actions, cwd)
    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    defer { posix_spawnattr_destroy(&attributes) }
    posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID))

    var cArgs = argv.map { strdup($0) } + [nil]
    var cEnv = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
    defer {
        cArgs.forEach { free($0) }
        cEnv.forEach { free($0) }
    }
    var pid: pid_t = 0
    let spawned = posix_spawn(&pid, argv[0], &actions, &attributes, &cArgs, &cEnv)
    close(outPipe[1])
    close(errPipe[1])
    guard spawned == 0 else {
        close(outPipe[0])
        close(errPipe[0])
        throw POSIXError(POSIXErrorCode(rawValue: spawned) ?? .EIO)
    }
    let outHandle = FileHandle(fileDescriptor: outPipe[0], closeOnDealloc: true)
    let errHandle = FileHandle(fileDescriptor: errPipe[0], closeOnDealloc: true)
    // Read stderr on another thread so neither pipe can fill up and block the child.
    let errBox = ErrBox()
    let reader = Thread { errBox.data = errHandle.readDataToEndOfFile(); errBox.done.signal() }
    reader.start()
    let outData = outHandle.readDataToEndOfFile()
    errBox.done.wait()
    var status: Int32 = 0
    while waitpid(pid, &status, 0) == -1, errno == EINTR {}
    let code = (status & 0x7f) == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f)
    return (String(decoding: outData, as: UTF8.self), String(decoding: errBox.data, as: UTF8.self), code)
}

private final class ErrBox: @unchecked Sendable {
    var data = Data()
    let done = DispatchSemaphore(value: 0)
}
