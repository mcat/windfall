import Foundation
import WindfallKit

/// The real ApprovalPrompting: renders on stderr or the terminal, reads keys
/// from /dev/tty, and never writes to stdout.
public final class TerminalUI: ApprovalPrompting {
    /// Where the panel and notices are drawn.
    public enum Surface: Sendable {
        /// stderr, for `windfall "request"` and the widget's note.
        case standardError
        /// /dev/tty, for `windfall --emit`, whose stdout and stderr may be captured.
        /// Falls back to stderr when there is no terminal.
        case terminal
    }

    let style: TerminalStyle
    private let terminal: TTY?
    /// Rows the panel takes on the terminal while nothing else was drawn
    /// under it, so `settle` can replace it. Nil when unknown.
    private var panelRows: Int?
    /// False when the shell shows an approved command itself, so the panel
    /// collapses to nothing: the zsh `wf` function sets WINDFALL_RUN_AT_PROMPT=1
    /// when the command runs from the next prompt, as if typed.
    private var runLine: Bool
    /// The one-line note the widget shows with `zle -M`. `--fix` swaps it.
    public var compactNote: (AgentResult) -> String = { ProposalFormatter.widgetNote($0, width: TerminalSize.columns()) }

    /// A UI that colors output when stderr is a terminal and NO_COLOR is unset.
    public init(style: TerminalStyle = .detect(environment: ProcessInfo.processInfo.environment)) {
        self.style = style
        self.terminal = nil
        self.runLine = true
    }

    /// A UI drawn on `surface`, colored when that is a terminal and NO_COLOR is unset.
    public init(surface: Surface, environment: [String: String] = ProcessInfo.processInfo.environment) {
        let tty = surface == .terminal ? TTY() : nil
        self.terminal = tty
        self.runLine = environment["WINDFALL_RUN_AT_PROMPT"] != "1"
        if tty != nil {
            let noColor = environment["NO_COLOR"].map { !$0.isEmpty } ?? false
            self.style = TerminalStyle(enabled: !noColor)
        } else {
            self.style = .detect(environment: environment)
        }
    }

    // MARK: Rendering

    public func show(_ result: AgentResult, compact: Bool) {
        // The note is plain text: whatever made it, no control character in it reaches the terminal.
        let text = compact ? TerminalText.visible(compactNote(result), keepingNewlines: true) : ProposalFormatter.full(result, style: style)
        if !text.isEmpty { drawPanel(text + "\n") }
    }

    public func showEdited(_ command: String, risk: RiskAssessment) {
        var lines = [""] + ProposalFormatter.commandLines(command, style: style)
        lines.append(contentsOf: ProposalFormatter.riskLines(risk, style: style))
        drawPanel(lines.joined(separator: "\n") + "\n")
        // The line the user edited it on already shows the command.
        runLine = false
    }

    /// After a `wf` choice, replaces the panel with what ran: one `$ command`
    /// line for a run, nothing when vared or the next prompt shows the command
    /// anyway, or when the user cancelled. Only on the terminal, and only when
    /// the panel's height is known (no line wrapped and nothing was drawn under it).
    public func settle(_ action: EmitAction) {
        guard let rows = panelRows, let terminal else { return }
        panelRows = nil
        terminal.write(Self.collapse(rows: rows, action: action, style: style, runLine: runLine))
    }

    /// A message on its own lines. Control characters in it are shown, not sent.
    public func notice(_ message: String) {
        draw(style.dim("windfall: ") + TerminalText.visible(message, keepingNewlines: true) + "\n")
    }

    // MARK: Input

    public func askKey() -> KeyChoice {
        askKey(offering: [.run, .edit, .copy, .cancel])
    }

    public func askKey(offering: [KeyChoice]) -> KeyChoice {
        guard let tty = TTY() else {
            notice("no terminal to ask on, not running")
            return .cancel
        }
        defer { tty.write("\r\u{1B}[2K") }
        let menu = style.dim("  " + Self.menu(offering, columns: TerminalSize.columns()) + " ")
        return tty.readKey(after: menu) { key in
            guard let choice = Self.choice(forKey: key), offering.contains(choice) || choice == .cancel else { return nil }
            return choice
        } ?? .cancel
    }

    public func edit(_ command: String) -> String {
        panelRows = nil
        guard let tty = TTY() else { return command }
        let edited: String?
        if !command.contains("\n"), !command.contains("\r"), TerminalText.visible(command) == command {
            let prompt = "  " + style.bold("$ ")
            edited = tty.editLine(initial: command, prompt: prompt, promptWidth: 4, columns: TerminalSize.columns())
        } else {
            edited = tty.readLine(after: "\n  current: \(TerminalText.visible(command))\n  new command (empty keeps it): ")
        }
        guard let line = edited else { return command }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? command : trimmed
    }

    public func askLine(_ prompt: String) -> String? {
        panelRows = nil
        guard let tty = TTY() else { return nil }
        guard let line = tty.readLine(after: prompt) else { return nil }
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public func confirmTyped(_ command: String, risk: RiskAssessment) -> Bool {
        confirmTyped(command, risk: risk, offering: []) == .run
    }

    public func confirmTyped(_ command: String, risk: RiskAssessment, offering: [KeyChoice]) -> KeyChoice {
        // What follows is drawn and echoed under the panel, so its height is no longer known.
        panelRows = nil
        guard let tty = TTY() else {
            notice("no terminal to confirm on, not running")
            return .cancel
        }
        var text = "\n" + ProposalFormatter.commandLines(command, style: style).joined(separator: "\n") + "\n"
        text += ProposalFormatter.riskLines(risk, style: style).joined(separator: "\n") + "\n"
        text += "  " + Self.typedPrompt(offering, style: style) + ": "
        return Self.typedAnswer(tty.readLine(after: text), offering: offering)
    }

    public func copy(_ command: String) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pbcopy")
        let pipe = Pipe()
        process.standardInput = pipe
        process.standardOutput = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        pipe.fileHandleForWriting.write(Data(command.utf8))
        try? pipe.fileHandleForWriting.close()
        process.waitUntilExit()
        if process.terminationStatus == 0 { notice("copied to the clipboard") }
        return process.terminationStatus == 0
    }

    private func drawPanel(_ text: String) {
        draw(text)
        guard terminal != nil, let rows = Self.rows(of: text, columns: TerminalSize.columns()),
              rows < TerminalSize.lines() else { return }
        panelRows = rows
    }

    private func draw(_ text: String) {
        panelRows = nil
        if let terminal {
            terminal.write(text)
        } else {
            FileHandle.standardError.write(Data(text.utf8))
        }
    }
}
