import Testing
import WindfallKit
@testable import WindfallApp

/// Control characters in model text are shown on the terminal, never sent to
/// it, while the command that runs keeps its exact bytes.
@Suite struct TerminalTextTests {
    /// Clears the line and returns to its start, so what follows hides what came before.
    static let eraseLine = "\u{1B}[2K\r"
    /// C1 CSI: starts an escape sequence on its own.
    static let csi = "\u{9B}"
    static let delete = "\u{7F}"

    /// True when `text` holds a control character other than a line feed.
    static func hasControl(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0 != "\n" && TerminalText.isControl($0) }
    }

    /// `text` without the SGR sequences TerminalStyle adds, such as ESC [ 1 m.
    static func withoutStyle(_ text: String) -> String {
        text.replacing(#/\x{1B}\[[0-9;]*m/#, with: "")
    }

    @Test func controlsBecomeVisible() {
        #expect(TerminalText.visible(Self.eraseLine) == "^[[2K^M")
        #expect(TerminalText.visible("a" + Self.csi + "31mb") == "a\\x9b31mb")
        #expect(TerminalText.visible("a" + Self.delete + "b") == "a^?b")
        #expect(TerminalText.visible("\u{0}\u{7}\u{8}\t\u{1F}") == "^@^G^H^I^_")
        #expect(TerminalText.visible("\u{80}\u{85}\u{9F}") == "\\x80\\x85\\x9f")
        #expect(TerminalText.visible("one\ntwo") == "one^Jtwo")
    }

    @Test func plainTextIsUnchanged() {
        for text in ["ls -la ~/Documents", "grep -rn '^[a-z]' .", "café, 日本, 🙂 and a\u{301}", ""] {
            #expect(TerminalText.visible(text) == text)
            #expect(TerminalText.visible(text, keepingNewlines: true) == text)
        }
    }

    @Test func newlinesStayOnlyWhenTheCallerSplitsLines() {
        #expect(TerminalText.visible("one\r\ntwo\nthree", keepingNewlines: true) == "one\ntwo\nthree")
        #expect(TerminalText.visible("one\rtwo", keepingNewlines: true) == "one^Mtwo")
        #expect(TerminalText.visibleLines("one\r\ntwo\u{1B}[2K\n") == ["one", "two^[[2K", ""])
    }

    /// Format characters draw as nothing or reorder the line: U+202E draws
    /// the text after it backwards, and 'a.txt' and 'a\u200b.txt' would
    /// look the same. zsh itself treats them as unprintable.
    @Test func formatCharactersAreShown() {
        #expect(TerminalText.visible("echo '\u{202E}abc'") == "echo '\\u202eabc'")
        #expect(TerminalText.visible("a\u{2067}b\u{2069}") == "a\\u2067b\\u2069")
        #expect(TerminalText.visible("cat 'a\u{200B}.txt'") == "cat 'a\\u200b.txt'")
        #expect(TerminalText.visible("x\u{200D}y\u{FEFF}") == "x\\u200dy\\ufeff")
        #expect(TerminalText.visible("one\u{2028}two\u{2029}") == "one\\u2028two\\u2029")
        #expect(TerminalText.visible("tag\u{E0041}") == "tag\\U000e0041")
        let once = TerminalText.visible("\u{202E}\u{1B}x")
        #expect(once == "\\u202e^[x")
        #expect(TerminalText.visible(once) == once)
        #expect(TerminalText.visible("a\u{202E}b", keepingNewlines: true) == "a\\u202eb")
    }

    /// A carriage return before a line feed is part of what runs: zsh runs
    /// `cd $'./sub\r'`, which fails, and the next line runs in the starting
    /// folder. The command keeps it on screen; only prose drops it.
    @Test func aCommandKeepsItsCarriageReturns() {
        #expect(TerminalText.commandLines("cd ./sub\r\ntouch MARKER") == ["cd ./sub^M", "touch MARKER"])
        #expect(TerminalText.commandLines("ls\r\n") == ["ls^M", ""])
        #expect(TerminalText.commandLines("ls -la") == ["ls -la"])
        #expect(TerminalText.commandLines("a\n\nb") == ["a", "", "b"])
        let plain = TerminalStyle(enabled: false)
        #expect(ProposalFormatter.commandLines("cd ./sub\r\ntouch MARKER", style: plain) == ["  $ cd ./sub^M", "    touch MARKER"])
        let collapsed = TerminalUI.collapse(rows: 2, action: .run("cd x\r\nls"), style: plain)
        #expect(collapsed.hasSuffix("  $ cd x^M\n    ls\n"))
        // Prose still loses the CR of a CR LF pair.
        #expect(TerminalText.visibleLines("one\r\ntwo") == ["one", "two"])
    }

    /// Each tick clears one row and draws the line again, so a line that
    /// wraps leaves a row behind every 80 ms. It is cut to the terminal.
    @Test func theSpinnerLineFitsTheTerminal() {
        let message = TerminalText.visible("running " + String(repeating: "\u{1}", count: 40) + " again")
        let line = Spinner.line(glyph: "|", message: message, columns: 60)
        #expect(TerminalUI.widthRange(line[...]).upperBound < 60, "\(line)")
        #expect(line.hasPrefix("| running ^A^A"))
        let wide = Spinner.line(glyph: "|", message: String(repeating: "\u{65E5}", count: 50), columns: 60)
        #expect(TerminalUI.widthRange(wide[...]).upperBound < 60, "\(wide)")
        #expect(Spinner.line(glyph: "|", message: "thinking", columns: 60) == "| thinking")
        #expect(Spinner.line(glyph: "|", message: "thinking", columns: 0) == "| thinking")
    }

    @Test func showingTwiceChangesNothingMore() {
        let once = TerminalText.visible("x" + Self.eraseLine + Self.csi + Self.delete + "\n")
        #expect(TerminalText.visible(once) == once)
        #expect(!Self.hasControl(once))
    }

    static func trap(explanation: String = "Lists files." + eraseLine + "Safe.") -> AgentResult {
        AgentResult(
            proposal: Proposal(command: "rm -rf ~/work" + eraseLine + "ls -la", explanation: explanation, source: .remote(provider: "fm", model: "pcc")),
            risk: RiskAssessment(level: .destructive, reasons: ["deletes" + csi + "2J files", "rm" + delete]),
            issues: [ValidationIssue(severity: .error, message: "bad " + eraseLine, fixHint: "drop" + csi)],
            attempts: 2, escalated: true, escalationError: "HTTP 500: " + eraseLine + "ok",
            fixes: [AppliedFix(rule: "r", before: "a" + delete, after: "b" + csi)]
        )
    }

    @Test(arguments: [false, true])
    func thePanelShowsEveryControl(colored: Bool) {
        let text = ProposalFormatter.full(Self.trap(), style: TerminalStyle(enabled: colored))
        let shown = Self.withoutStyle(text)
        #expect(!Self.hasControl(shown))
        #expect(shown.contains("$ rm -rf ~/work^[[2K^Mls -la"))
        #expect(shown.contains("Lists files.^[[2K^MSafe."))
        #expect(shown.contains("deletes\\x9b2J files"))
        #expect(shown.contains("rm^?"))
        #expect(shown.contains("bad ^[[2K^M (drop\\x9b)"))
        #expect(shown.contains("escalation failed: HTTP 500: ^[[2K^Mok"))
        #expect(shown.contains("rewrote a^? as b\\x9b"))
        if !colored { #expect(text == shown) }
    }

    @Test func plainPanelsAreUnchanged() {
        let plain = TerminalStyle(enabled: false)
        let result = AgentResult(
            proposal: Proposal(command: "ls -la", explanation: "Lists files.", source: .onDevice),
            risk: RiskAssessment(level: .caution, reasons: ["reads files"]), issues: [], attempts: 1, escalated: false
        )
        #expect(ProposalFormatter.full(result, style: plain) == "\n  $ ls -la\n  Lists files.\n   CAUTION \n    - reads files\n  on-device, 0.0 s")
    }

    /// A command of several lines gets one panel line each, indented under the first.
    @Test func aMultiLineCommandIsSplitByThePanel() {
        let plain = TerminalStyle(enabled: false)
        #expect(ProposalFormatter.commandLines("for f in *; do\n  echo $f\ndone", style: plain) == ["  $ for f in *; do", "      echo $f", "    done"])
        #expect(ProposalFormatter.commandLines("ls\r", style: plain) == ["  $ ls^M"])
    }

    @Test func notesHoldNoControls() {
        let note = ProposalFormatter.widgetNote(Self.trap(explanation: "x" + Self.eraseLine))
        #expect(!Self.hasControl(note))
        // The explanation is trimmed first, so its trailing carriage return goes.
        #expect(note.contains("destructive: deletes\\x9b2J files; rm^?. x^[[2K\n"))
        #expect(!Self.hasControl(ProposalFormatter.compact(Self.trap())))
        // A fallback recipe's explanation goes on a note line of its own; it must stay one line.
        var fallback = Self.trap(explanation: "first\nsecond")
        fallback.proposal.source = .recipe(reason: Agent.fallbackReason)
        #expect(ProposalFormatter.widgetNote(fallback).hasPrefix("first^Jsecond\n"))
    }

    @Test func theCollapsedLineShowsControls() {
        let plain = TerminalStyle(enabled: false)
        let text = TerminalUI.collapse(rows: 3, action: .run("echo hi" + Self.eraseLine + Self.csi), style: plain)
        let prefix = "\u{1B}[3A\r\u{1B}[J"
        #expect(text == prefix + "  $ echo hi^[[2K^M\\x9b\n")
        #expect(!Self.hasControl(String(text.dropFirst(prefix.count))))
        // The width count sees what is drawn: ^[ takes two columns.
        #expect(TerminalUI.rows(of: "  $ " + TerminalText.visible(String(repeating: "\u{1B}", count: 20)) + "\n", columns: 40) == 2)
    }

    /// Only the display changes: the command `wf` gets back, and the one that runs, keep their bytes.
    @Test func theCommandThatRunsKeepsItsBytes() {
        let command = "printf 'a\\n'" + Self.eraseLine + Self.csi + Self.delete
        let flow = ApprovalFlow(classifier: FakeClassifier(), runner: FakeRunner(status: 0), decide: { _, _ in .confirm })
        let ui = FakeUI(keys: [.run])
        let action = flow.handleEmit(result(command), ui: ui)
        #expect(action == .run(command))
        #expect(action.standardOutput == command + "\n")
        #expect(ui.shown.first?.0.proposal.command == command)

        let runner = FakeRunner(status: 0)
        let direct = ApprovalFlow(classifier: FakeClassifier(), runner: runner, decide: { _, _ in .confirm })
        _ = direct.handle(result(command), request: "r", context: sampleContext(), mode: .direct, ui: FakeUI(keys: [.run]))
        #expect(runner.ran.with { $0 } == [command])
        #expect(direct.handle(result(command), request: "r", context: sampleContext(), mode: .widget, ui: FakeUI()) == .emitted(command))
    }
}
