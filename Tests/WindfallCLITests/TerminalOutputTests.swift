import Foundation
import Testing
import WindfallKit
import WindfallModel
@testable import WindfallApp
@testable import WindfallCLI

/// What the CLI prints from a model, a captured command or a remote server
/// reaches the terminal with its control characters shown, and the commands
/// it may run keep their bytes.
@Suite struct TerminalOutputTests {
    static let eraseLine = "\u{1B}[2K\r"
    static let csi = "\u{9B}"
    static let delete = "\u{7F}"

    static func hasControl(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0 != "\n" && TerminalText.isControl($0) }
    }

    @Test func answersShowControlsButTheNextCommandKeepsItsBytes() {
        let next = "ls -la\u{1B}[2K" + Self.delete + "rm -rf ~"
        let text = "Done\u{1B}[2K All fine.\nThe " + Self.csi + "2J output.\nNext: `\(next)`"
        let answer = AnswerFormatter.parse(text) { $0 == "ls" }
        #expect(answer.lines == ["Done^[[2K All fine.", "The \\x9b2J output."])
        #expect(answer.next == next)
        #expect(AnswerFormatter.parse("x\nNext: check the cable" + Self.delete) { _ in false }.nextAdvice == "check the cable^?")
        // A carriage return ends a line of the answer, so it cannot return over one.
        #expect(AnswerFormatter.parse("a" + Self.eraseLine + "b") { _ in false }.lines == ["a^[[2K", "b"])

        let brief = AnswerCommand.briefText(answer, width: 200)
        #expect(!Self.hasControl(brief))
        #expect(brief == "Done^[[2K All fine.\nNext: ls -la^[[2K^?rm -rf ~\n")
    }

    /// The rerun spinner names the command: it is shown first and cut after,
    /// so the cut counts what is drawn and the line cannot wrap.
    @Test func theRerunMessageIsShownBeforeItIsCut() {
        let command = "find /System -name x" + String(repeating: "\u{1}", count: 20)
        let message = AnswerCommand.rerunMessage(command)
        #expect(!Self.hasControl(message))
        #expect(message.hasPrefix("running find /System -name x^A^A"))
        #expect(message.count <= "running ".count + 40 + " again".count, "\(message)")
        #expect(AnswerCommand.rerunMessage("ls -la") == "running ls -la again")
    }

    @Test func theCtrlGExplanationShowsControls() {
        let risk = RiskAssessment(level: .caution, reasons: ["writes" + Self.delete])
        let text = ExplainCommand.briefText("Clears\u{1B}[2K the line.\nSecond.", risk: risk, width: 200)
        #expect(text == "Clears^[[2K the line.\ncaution: writes^?\n")
        let safe = ExplainCommand.briefText("One.\nTwo " + Self.csi + "J.", risk: RiskAssessment(level: .safe), width: 200)
        #expect(safe == "One.\nTwo \\x9bJ.\n")
        #expect(ExplainCommand.briefText("Lists files.\nIn long form.", risk: RiskAssessment(level: .safe), width: 200) == "Lists files.\nIn long form.\n")
    }

    @Test func theFixNoteShowsControls() {
        let fixed = AgentResult(
            proposal: Proposal(command: "git push" + Self.eraseLine, explanation: "", source: .onDevice),
            risk: RiskAssessment(level: .caution, reasons: ["pushes" + Self.csi]),
            issues: [ValidationIssue(severity: .error, message: "the command contains control character U+001B" + Self.delete)],
            attempts: 1, escalated: false)
        let note = FixRequest.note(failed: "git pussh", status: 1, result: fixed, width: 0)
        #expect(!Self.hasControl(note))
        #expect(note.contains("push^[[2K^M"))
        #expect(note.contains("caution: pushes\\x9b"))
        #expect(note.hasSuffix("error: the command contains control character U+001B^?"))
    }

    @Test func verboseAttemptsShowControls() {
        let lines = Verbose.attemptLines([
            TraceEntry(generator: "on-device", command: "ls" + Self.eraseLine + "rm x",
                       issues: [ValidationIssue(severity: .warning, message: "odd" + Self.csi, fixHint: "x" + Self.delete)]),
        ])
        #expect(lines == ["attempts:", "  1. [on-device] ls^[[2K^Mrm x", "     warning: odd\\x9b (x^?)"])
    }

    @Test func doctorShowsControls() throws {
        let text = DoctorCommand.render([("remote", "fm/pcc" + Self.eraseLine + "x"), ("config", "ok")], warnings: ["bad" + Self.csi])
        #expect(!Self.hasControl(text))
        #expect(text.hasSuffix("remote  fm/pcc^[[2K^Mx\nconfig  ok\nbad\\x9b\n"))

        let home = FileManager.default.temporaryDirectory.appending(path: "wf-doc-\(UUID().uuidString)/.windfall")
        defer { try? FileManager.default.removeItem(at: home.deletingLastPathComponent()) }
        let env = ["WINDFALL_HOME": home.path]
        #expect(DoctorCommand.shellStatus(environment: env).hasPrefix("off in this terminal"))
        #expect(DoctorCommand.shellStatus(environment: env.merging(["WINDFALL_PTY": "1", "WINDFALL_PTY_SESSION": "s1"]) { $1 }).contains("session s1"))
        #expect(DoctorCommand.outcomesStatus(environment: env) == "off")
        try OutcomeLog(home: home).turnOn()
        #expect(DoctorCommand.outcomesStatus(environment: env).hasPrefix("on (0 records in "))
    }

    /// `windfall doctor` checks a remote on the same terms as a run: no key
    /// or headers over plain http to another host, and the same warning.
    @Test func doctorSendsNoKeyOverPlainHTTP() throws {
        let environment = ["WF_KEY": "sekret"]
        let plain = RemoteConfig(baseURL: "http://192.168.1.20:1976/v1/", model: "pcc", apiKeyEnv: "WF_KEY", headers: ["X-Team": "blue"])
        let request = try #require(DoctorCommand.reachabilityRequest(plain, environment: environment))
        #expect(request.url?.absoluteString == "http://192.168.1.20:1976/v1/models")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.value(forHTTPHeaderField: "X-Team") == nil)
        #expect(plain.plainHTTPWarning == "plain http to 192.168.1.20, so no API key or headers are sent; use https")

        for baseURL in ["https://api.example.com/v1", "http://127.0.0.1:1976/v1", "http://localhost:1976/v1"] {
            let remote = RemoteConfig(baseURL: baseURL, model: "pcc", apiKeyEnv: "WF_KEY", headers: ["X-Team": "blue"])
            let request = try #require(DoctorCommand.reachabilityRequest(remote, environment: environment))
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sekret", "\(baseURL)")
            #expect(request.value(forHTTPHeaderField: "X-Team") == "blue", "\(baseURL)")
            #expect(remote.plainHTTPWarning == nil)
        }
    }

    /// The line `wf` prints for a command it runs with eval goes through
    /// zsh's (V) flag, so a control character in it is drawn as ^[ and the
    /// like, while eval gets the command itself.
    @Test func wfShowsTheCommandItRunsWithItsControlsVisible() throws {
        let script = try String(contentsOf: ShellScriptTests.repoRoot.appending(path: "shell/windfall.zsh"), encoding: .utf8)
        let shown = #"print -r -- "  \$ ${(V)__wf_cmd}""#
        #expect(script.contains("then \(shown); fi"))
        // No other line prints the approved command to the terminal.
        #expect(!script.contains(#"print -r -- "  \$ $__wf_cmd""#))

        let run = try ShellScriptFlowTests.zsh(#"__wf_cmd=$'printf \'ok\e[2K\rls\x7f\''; "# + shown + #"; eval "$__wf_cmd" | od -An -c | tr -s ' '"#)
        #expect(run.out.hasPrefix("  $ printf 'ok^[[2K^Mls^?'\n"))
        #expect(!Self.hasControl(run.out))
        // eval ran the exact bytes: printf wrote ESC, the carriage return and DEL.
        #expect(run.out.contains("o k 033 [ 2 K \\r l s 177"))
    }

    /// `windfall eval` prints the model's commands and answers, and the
    /// output of running them, with their controls visible: in the progress
    /// line, the report, the grader's disagreements and --compare. The run
    /// file keeps the bytes.
    @Test func theEvalReportShowsControls() throws {
        typealias S = EvalTestSupport
        let title = "\u{1B}]0;title set by the model\u{07}"
        let command = "ls\u{0}; echo extra > extra.txt" + Self.eraseLine
        var failed = S.result("files-1", pass: false, command: command)
        failed.tries = ["ls" + Self.delete, command]
        failed.remainingErrors = ["the command contains control character U+0000"]
        failed.escalationError = "remote said " + Self.csi + "2J"
        var answer = S.result("answer-1", pass: false)
        answer.kind = CaseKind.answer.rawValue
        answer.command = nil
        answer.verdict = .answerMiss(["group 1"])
        answer.answer = AnswerRecord(text: title + "\u{1B}[31mnothing useful\r\nhere", outputCut: false, missingGroups: [1], wrongClaims: [])
        var risky = S.result("files-2", pass: true, command: "rm x" + Self.csi + "2J")
        risky.actualRisk = .destructive
        let results = [failed, answer, risky]

        let report = EvalReport.text(EvalSummary(results: results, generator: "test"), results: results)
        #expect(!Self.hasControl(report))
        #expect(report.contains("    answer: ^[]0;title set by the model^G^[[31mnothing useful | here\n"))
        #expect(report.contains("    got:  ls^@; echo extra > extra.txt^[[2K^M\n"))
        #expect(report.contains("    tries: ls^?  |  ls^@; "))
        #expect(report.contains("    remote: remote said \\x9b2J\n"))
        #expect(report.contains("files-2: expected safe, got destructive: rm x\\x9b2J\n"))

        let progress = EvalCommand.progressLine(failed, counter: "[1/3]")
        #expect(progress == "[1/3] FAIL files-1 1.0 s  ls^@; echo extra > extra.txt^[[2K^M\n")

        var execFail = failed
        execFail.exec = ExecGrade(outcome: .fail, reasons: ["variant a: stdout differs: \"" + title + "\""], category: nil)
        execFail.regexVerdict = .pass
        execFail.verdict = .pass
        let agreement = GraderAgreement(results: [execFail]).text()
        #expect(!Self.hasControl(agreement))
        #expect(agreement.contains("files-1 run 0: ls^@; echo extra > extra.txt^[[2K^M\n"))
        #expect(agreement.contains("exec:  variant a: stdout differs: \"^[]0;title set by the model^G\""))

        let comparison = EvalComparison(baseline: S.runFile([[S.result("files-1", pass: true)]]), at: "A",
                                        candidate: S.runFile([[failed]]), at: "B").text()
        #expect(!Self.hasControl(comparison))
        #expect(comparison.contains("files-1 [pass -> fail]: good  ->  ls^@; echo extra > extra.txt^[[2K^M\n"))

        // The run file keeps the bytes.
        let file = S.runFile([results])
        let decoded = try JSONDecoder().decode(EvalRunFile.self, from: try file.encoded())
        #expect(decoded.results[0].command == command && decoded.results[1].answer?.text == answer.answer?.text)
    }
}
