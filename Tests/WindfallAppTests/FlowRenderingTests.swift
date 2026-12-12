import Testing
import WindfallKit
@testable import WindfallApp

/// The pure parts of what `wf` and the widget draw.
@Suite struct FlowRenderingTests {
    let plain = TerminalStyle(enabled: false)

    @Test func menusListTheOfferedKeys() {
        #expect(TerminalUI.menu([.run, .edit, .prompt, .copy, .cancel]) == "[enter] run  [e] edit  [p] prompt  [c] copy  [n] cancel")
        #expect(TerminalUI.menu([.prompt, .copy, .cancel]) == "[p] prompt  [c] copy  [n] cancel")
    }

    /// A narrow terminal gets a shorter menu, so it never wraps and its row can be cleared.
    @Test func menusFitTheTerminal() {
        let all: [KeyChoice] = [.run, .edit, .prompt, .copy, .cancel]
        #expect(TerminalUI.menu(all, columns: 0) == TerminalUI.menu(all))
        #expect(TerminalUI.menu(all, columns: 80) == TerminalUI.menu(all))
        #expect(TerminalUI.menu(all, columns: 50) == "enter=run e=edit p=prompt c=copy n=cancel")
        #expect(TerminalUI.menu(all, columns: 30) == "enter e p c n")
        for columns in [20, 30, 40, 50, 57, 58, 60, 80] {
            #expect(TerminalUI.menu(all, columns: columns).count + 3 < columns || columns < 16, "\(columns) columns")
        }
    }

    /// Wrapped lines are counted, so a panel on a narrow terminal still collapses.
    @Test func panelRowsCountWrappedLines() {
        #expect(TerminalUI.rows(of: "\n  $ ls\n" + String(repeating: "x", count: 100) + "\n", columns: 40) == 5)
        #expect(TerminalUI.rows(of: "abc", columns: 40) == nil)
        // Wide characters take two columns, combining marks none.
        #expect(TerminalUI.visibleWidth("日本"[...]) == 4)
        #expect(TerminalUI.visibleWidth("e\u{301}"[...]) == 1)
        #expect(TerminalUI.rows(of: String(repeating: "日", count: 30) + "\n", columns: 40) == 2)
    }

    /// Terminals and wcwidth disagree on the width of some characters. Too
    /// high a count moves the cursor above the panel and ESC [ J erases the
    /// user's earlier output; too low leaves panel rows behind. When a line's
    /// row count depends on such characters, it is unknown and nothing collapses.
    @Test func uncertainWidthsLeaveTheRowsUnknown() {
        // Counted as 2 here but 1 by wcwidth: the panel took 6 rows, not 7.
        #expect(TerminalUI.rows(of: "  Lists " + String(repeating: "\u{3248}", count: 60) + "\n", columns: 100) == nil)
        // Counted as 1 here but 2 by wcwidth.
        #expect(TerminalUI.rows(of: "  Lists " + String(repeating: "\u{A960}", count: 60) + "\n", columns: 100) == nil)
        #expect(TerminalUI.rows(of: "  " + String(repeating: "\u{1F1FA}\u{1F1F8}", count: 30) + "\n", columns: 100) == nil)
        #expect(TerminalUI.rows(of: "  " + String(repeating: "\u{FE10}", count: 60) + "\n", columns: 100) == nil)
        // A few such characters that cannot move a line across a row boundary are fine.
        #expect(TerminalUI.rows(of: "\n  $ ls caf\u{E9}\n  on-device \u{B7} 0.1 s\n", columns: 80) == 3)
        #expect(TerminalUI.rows(of: "  " + String(repeating: "x", count: 77) + "\u{2026}\n", columns: 80) == nil)
        #expect(TerminalUI.widthRange("\u{2026}x"[...]) == 2...3)
        #expect(TerminalUI.widthRange("ab"[...]) == 2...2)
        #expect(TerminalUI.widthRange("\u{65E5}\u{301}"[...]) == 2...2)
    }

    @Test func theCollapseLeavesNoLineWhenTheShellShowsTheCommand() {
        #expect(TerminalUI.collapse(rows: 4, action: .run("ls"), style: plain, runLine: false) == "\u{1B}[4A\r\u{1B}[J")
    }

    @Test func keysMapToChoices() {
        #expect(TerminalUI.choice(forKey: 13) == .run)
        #expect(TerminalUI.choice(forKey: UInt8(ascii: "p")) == .prompt)
        #expect(TerminalUI.choice(forKey: 27) == .cancel)
        #expect(TerminalUI.choice(forKey: 3) == .cancel)
        #expect(TerminalUI.choice(forKey: UInt8(ascii: "x")) == nil)
    }

    @Test func typedAnswersRunOnlyOnYes() {
        let offered: [KeyChoice] = [.edit, .prompt, .copy]
        #expect(TerminalUI.typedAnswer("yes", offering: offered) == .run)
        #expect(TerminalUI.typedAnswer(" YES ", offering: offered) == .run)
        #expect(TerminalUI.typedAnswer("y", offering: offered) == .cancel)
        #expect(TerminalUI.typedAnswer("p", offering: offered) == .prompt)
        #expect(TerminalUI.typedAnswer("e", offering: offered) == .edit)
        #expect(TerminalUI.typedAnswer("p", offering: []) == .cancel)
        #expect(TerminalUI.typedAnswer(nil, offering: offered) == .cancel)
        #expect(TerminalUI.typedPrompt([], style: plain) == "type yes to continue")
        #expect(TerminalUI.typedPrompt(offered, style: plain) == "type yes to run, e to edit, p for the prompt, c to copy")
    }

    @Test func panelRowsAreKnownOnlyWithoutWrapping() {
        #expect(TerminalUI.rows(of: "\n  $ ls\n  footer\n", columns: 80) == 3)
        #expect(TerminalUI.rows(of: "\n" + String(repeating: "x", count: 80) + "\n", columns: 80) == nil)
        #expect(TerminalUI.rows(of: "\n  $ ls\n", columns: 0) == nil)
        // Escape sequences take no room.
        #expect(TerminalUI.visibleWidth("\u{1B}[1;36m$ ls\u{1B}[0m"[...]) == 4)
    }

    @Test func collapseLeavesOnlyWhatRan() {
        #expect(TerminalUI.collapse(rows: 4, action: .run("ls"), style: plain) == "\u{1B}[4A\r\u{1B}[J  $ ls\n")
        #expect(TerminalUI.collapse(rows: 4, action: .cancelled, style: plain) == "\u{1B}[4A\r\u{1B}[J")
        #expect(TerminalUI.collapse(rows: 4, action: .prompt("ls"), style: plain) == "\u{1B}[4A\r\u{1B}[J")
    }

    @Test func widgetNoteIsOneLineForRisk() {
        var risky = result("mv a b", risk: RiskAssessment(level: .caution, reasons: ["moves files"]))
        risky.proposal.explanation = "Renames a to b."
        #expect(ProposalFormatter.widgetNote(risky) == "caution: moves files. Renames a to b.")
        #expect(ProposalFormatter.widgetNote(risky, width: 20) == "caution: moves fil…")
        #expect(ProposalFormatter.widgetNote(result("ls")) == "")
        var safeWithExplanation = result("ls")
        safeWithExplanation.proposal.explanation = "Lists files."
        #expect(ProposalFormatter.widgetNote(safeWithExplanation) == "safe. Lists files.")
        var withIssue = result("ls")
        withIssue.issues = [ValidationIssue(severity: .warning, message: "odd", fixHint: "fix it")]
        #expect(ProposalFormatter.widgetNote(withIssue) == "warning: odd (fix it)")
    }

    @Test func lineEditorSupportsInPlaceEditingAndNarrowSlidingWindow() {
        var editor = LineEditor("ls -la build")
        #expect(editor.cursor == 12)
        #expect(editor.apply(.wordLeft) == nil && editor.cursor == 7)
        #expect(editor.apply(.killWord) == nil && editor.text == "ls build" && editor.cursor == 3)
        #expect(editor.apply(.insert("-")) == nil)
        #expect(editor.apply(.insert("1")) == nil)
        #expect(editor.apply(.insert(" ")) == nil)
        #expect(editor.text == "ls -1 build" && editor.cursor == 6)
        let drawn = editor.render(prompt: "  $ ", promptWidth: 4, columns: 80)
        #expect(drawn == "\r\u{1B}[2K  $ ls -1 build\u{1B}[5D")
        #expect(editor.apply(.home) == nil && editor.cursor == 0)
        #expect(editor.apply(.end) == nil && editor.cursor == 11)
        #expect(editor.apply(.backspace) == nil && editor.text == "ls -1 buil")
        #expect(editor.apply(.left) == nil && editor.apply(.delete) == nil && editor.text == "ls -1 bui")
        #expect(editor.apply(.killEnd) == nil && editor.text == "ls -1 bui")
        #expect(editor.apply(.submit) == .submitted("ls -1 bui"))

        var empty = LineEditor("abc")
        #expect(empty.apply(.killStart) == nil && empty.text.isEmpty)
        #expect(empty.apply(.deleteOrCancel) == .cancelled)

        let long = LineEditor(String(repeating: "x", count: 80))
        let narrow = long.render(prompt: "  $ ", promptWidth: 4, columns: 30)
        #expect(narrow.count < 40)
    }

    @Test func fitCutsWithAnEllipsis() {
        #expect(TerminalSize.fit("abcdef", width: 4) == "abc…")
        #expect(TerminalSize.fit("abc", width: 4) == "abc")
        #expect(TerminalSize.fit("abcdef", width: 0) == "abcdef")
    }
}
