import Foundation
import Testing
import WindfallKit
@testable import WindfallApp

@Suite struct RunnerTests {
    @Test func returnsExitStatusAndUsesCwd() {
        let runner = Runner()
        #expect(runner.run("exit 3", cwd: "/") == 3)
        #expect(runner.run("[[ \"$(pwd -P)\" == /private/tmp ]]", cwd: "/tmp") == 0)
    }

    @Test func pipedInputReachesTheCommand() {
        // windfall reads piped stdin for context; the command must still get it.
        let input = PipedInput(data: Data("a\nb\nc\n".utf8), isComplete: true)
        let runner = Runner(input: input)
        #expect(runner.run("[[ $(wc -l | tr -d ' ') == 3 ]]", cwd: "/") == 0)
        #expect(runner.run("true", cwd: "/") == 0)
    }

    /// A C string ends at a NUL, so zsh would run only the part before it,
    /// not the command the panel showed. Such a command does not run at all.
    @Test func aCommandWithANulDoesNotRun() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wf-nul-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let status = Runner().run("touch marker\u{0}; echo more", cwd: folder.path)
        #expect(status != 0)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("marker").path))
    }

    @Test func signalDeathMapsTo128Plus() {
        #expect(Runner().run("kill -TERM $$", cwd: "/") == 128 + SIGTERM)
        #expect(Runner.exitCode(fromWaitStatus: 2 << 8) == 2)
        #expect(Runner.exitCode(fromWaitStatus: 9) == 137)
    }

    @Test func stripsPrivateShellVariablesFromChildEnvironment() {
        setenv("WINDFALL_LAST_COMMAND", "secret-last-command", 1)
        setenv("WINDFALL_LAST_STATUS", "2", 1)
        setenv("WINDFALL_OUTCOME_ID", "0123456789abcdef", 1)
        defer {
            unsetenv("WINDFALL_LAST_COMMAND")
            unsetenv("WINDFALL_LAST_STATUS")
            unsetenv("WINDFALL_OUTCOME_ID")
        }
        #expect(Runner().run("[[ -z ${WINDFALL_LAST_COMMAND-} && -z ${WINDFALL_LAST_STATUS-} && -z ${WINDFALL_OUTCOME_ID-} ]]", cwd: "/") == 0)
    }
}

@Suite struct FormatterTests {
    let plain = TerminalStyle(enabled: false)

    @Test func fullPanelListsEverything() {
        var r = result("rm -rf build", risk: RiskAssessment(level: .destructive, reasons: ["deletes build"]))
        r.issues = [ValidationIssue(severity: .error, message: "unknown flag", fixHint: "use -d")]
        r.attempts = 3
        r.latency = .milliseconds(1530)
        r.proposal.source = .remote(provider: "fm", model: "pcc")
        r.proposal.explanation = "removes the build folder"
        let text = ProposalFormatter.full(r, style: plain)
        #expect(text.contains("$ rm -rf build"))
        #expect(text.contains("removes the build folder"))
        #expect(text.contains(" DESTRUCTIVE "))
        #expect(text.contains("- deletes build"))
        #expect(text.contains("! error: unknown flag (use -d)"))
        #expect(text.contains("fm/pcc, 1.5 s, 3 attempts"))
        #expect(!text.contains("\u{1B}"))
    }

    @Test func colorUsesAnsiWhenEnabled() {
        let text = ProposalFormatter.full(result("ls"), style: TerminalStyle(enabled: true))
        #expect(text.contains("\u{1B}[1;97;42m SAFE "))
    }

    @Test func compactIsEmptyForCleanSafeCommand() {
        #expect(ProposalFormatter.compact(result("ls")).isEmpty)
        let risky = ProposalFormatter.compact(result("mv a b", risk: RiskAssessment(level: .caution, reasons: ["moves files"])))
        #expect(risky == "caution: moves files")
    }

    @Test func noColorDisablesStyle() {
        #expect(!TerminalStyle.detect(environment: ["NO_COLOR": "1"]).enabled)
    }

    @Test func progressLabels() {
        #expect(AgentProgress.escalating(to: "fm/pcc").label == "asking fm/pcc")
    }
}
