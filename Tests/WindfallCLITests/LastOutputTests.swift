import Foundation
import Testing
import WindfallCapture
@testable import WindfallCLI

/// `wf ?` explains a capture only when it is the shell's last command.
@Suite struct LastOutputTests {
    final class Home {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wf-last-\(UUID().uuidString)")
        deinit { try? FileManager.default.removeItem(at: root) }

        func record(_ session: String, _ commands: [(String, Int32)]) throws {
            let store = CaptureStore(root: root.appendingPathComponent("capture"), session: session)
            let writer = try #require(CaptureWriter(store: store))
            for (command, status) in commands {
                var raw = RawOutput()
                raw.append(Array("output of \(command)\r\n".utf8))
                writer.record(PendingCapture(command: command, status: status, startedAt: Date(), endedAt: Date(), cwd: "/work", raw: raw))
            }
            writer.flush()
        }

        func environment(session: String?, last: String?, status: String? = nil) -> [String: String] {
            var env = ["WINDFALL_HOME": root.path]
            env["WINDFALL_PTY_SESSION"] = session
            env["WINDFALL_LAST_COMMAND"] = last
            env["WINDFALL_LAST_STATUS"] = status
            return env
        }
    }

    @Test func usesTheCaptureOfTheLastCommand() throws {
        let home = Home()
        try home.record("1-a", [("make", 2)])
        let entry = LastOutput.captured(environment: home.environment(session: "1-a", last: "make", status: "2"), cwd: "/work")
        #expect(entry?.output == "output of make")
    }

    @Test func refusesAStaleCapture() throws {
        let home = Home()
        try home.record("1-a", [("make", 2)])
        #expect(LastOutput.captured(environment: home.environment(session: "1-a", last: "ls"), cwd: "/work") == nil)
        #expect(LastOutput.captured(environment: home.environment(session: "1-a", last: "make", status: "0"), cwd: "/work") == nil)
        #expect(LastOutput.captured(environment: home.environment(session: "1-a", last: nil), cwd: "/work") == nil)
    }

    @Test func anotherSessionNeedsTheSameFolder() throws {
        let home = Home()
        try home.record("1-a", [("ls", 0)])
        #expect(LastOutput.captured(environment: home.environment(session: nil, last: "ls"), cwd: "/work") != nil)
        #expect(LastOutput.captured(environment: home.environment(session: nil, last: "ls"), cwd: "/elsewhere") == nil)
    }

    @Test func skipsWindfallsOwnAnswers() throws {
        let home = Home()
        try home.record("1-a", [("npm test", 1), ("wf ?", 0), ("wf why did it fail", 0), ("wf list files", 130)])
        let entry = LastOutput.captured(environment: home.environment(session: "1-a", last: "wf list files", status: "130"), cwd: "/work")
        #expect(entry?.command == "npm test")
    }

    @Test func comparesRedactedCommands() throws {
        let home = Home()
        let token = "ghp_" + String(repeating: "A1b2", count: 9)
        try home.record("1-a", [("echo \(token)", 0)])
        let entry = LastOutput.captured(environment: home.environment(session: "1-a", last: "echo \(token)"), cwd: "/work")
        #expect(entry?.command == "echo <redacted-github-token>")
    }

    @Test func recognisesWindfallCommandLines() {
        #expect(LastOutput.windfallArguments("wf ?") == ["?"])
        #expect(LastOutput.windfallArguments("noglob wf which is biggest?") == ["which", "is", "biggest?"])
        #expect(LastOutput.windfallArguments("/usr/local/bin/windfall explain") == ["explain"])
        #expect(LastOutput.windfallArguments("\\wf ?") == ["?"])
        #expect(LastOutput.windfallArguments("wfx ?") == nil)
        #expect(LastOutput.windfallArguments("ls") == nil)
    }

    @Test func lastCommandIgnoresWindfall() {
        #expect(LastCommand(environment: ["WINDFALL_LAST_COMMAND": "wf ?"]).command == nil)
        #expect(LastCommand(environment: ["WINDFALL_LAST_COMMAND": "ls", "WINDFALL_LAST_STATUS": "1"]).status == 1)
    }
}
