import Foundation
import WindfallKit

/// Builds the text TerminalUI shows for a proposal. Pure, so it can be tested.
///
/// Everything that comes from the model, the classifier's reasons, the linter
/// or a remote server is shown through `TerminalText`, so a control character
/// in it is drawn as `^[`, `^M` or `\x9b` and cannot move the cursor or start
/// an escape sequence. The command itself is never changed, only its display.
public enum ProposalFormatter {
    /// The full panel: command, explanation, risk, issues, source and timing.
    /// A decline or clarify outcome shows its reason or question and no
    /// command line, since there is nothing to run.
    public static func full(_ result: AgentResult, style: TerminalStyle) -> String {
        switch result.outcome {
        case .command:
            break
        case .decline(let reason):
            let lines = ["", "  " + style.bold("windfall can't do that")]
                + TerminalText.visibleLines(reason).map { "  " + style.dim($0) }
            return lines.joined(separator: "\n")
        case .clarify(let question):
            let lines = [""] + TerminalText.visibleLines(question).map { "  " + style.bold($0) }
            return lines.joined(separator: "\n")
        }
        var lines = [""] + commandLines(result.proposal.command, style: style)
        if !result.proposal.explanation.isEmpty {
            lines.append(contentsOf: TerminalText.visibleLines(result.proposal.explanation).map { "  " + style.dim($0) })
        }
        if let note = pipedInputNote(result) {
            lines.append("  " + style.yellow(TerminalText.visible(note)))
        }
        lines.append(contentsOf: riskLines(result.risk, style: style))
        lines.append(contentsOf: issueLines(result.issues, style: style))
        if let failure = result.escalationError {
            lines.append("  " + style.yellow("escalation failed: " + TerminalText.visible(failure)))
        }
        lines.append("  " + style.dim(TerminalText.visible(footer(result))))
        return lines.joined(separator: "\n")
    }

    /// The `$ command` lines of the panel: one per line of the command, each
    /// with its control characters shown, a carriage return before a line
    /// feed included. Later lines are indented under the first.
    public static func commandLines(_ command: String, style: TerminalStyle) -> [String] {
        TerminalText.commandLines(command).enumerated().map { index, line in
            (index == 0 ? "  " : "    ") + style.bold(style.cyan((index == 0 ? "$ " : "") + line))
        }
    }

    /// A short summary for widget mode: the explanation of a fallback recipe,
    /// what a piped-input repair left out, risk when not safe, and any issues.
    /// Empty when there is nothing to say.
    public static func compact(_ result: AgentResult) -> String {
        switch result.outcome {
        case .command:
            break
        case .decline(let reason):
            return TerminalText.visible(reason, keepingNewlines: true)
        case .clarify(let question):
            return TerminalText.visible(question, keepingNewlines: true)
        }
        var parts: [String] = []
        // A fallback recipe was saved for another request; say so even here.
        if result.isFallback, !result.proposal.explanation.isEmpty {
            parts.append(result.proposal.explanation)
        }
        if let note = pipedInputNote(result) { parts.append(note) }
        if result.risk.level != .safe {
            let reasons = result.risk.reasons.isEmpty ? "" : ": " + result.risk.reasons.joined(separator: "; ")
            parts.append(result.risk.level.rawValue + reasons)
        }
        for issue in result.issues {
            parts.append(issueText(issue))
        }
        if let failure = result.escalationError {
            parts.append("used the on-device model, remote failed: " + failure)
        }
        return parts.map { TerminalText.visible($0) }.joined(separator: "\n")
    }

    /// The zsh widget's note, shown with `zle -M` under the prompt. Empty when
    /// a safe command has no explanation or issues. Otherwise the first line
    /// shows the risk (with reasons when not safe) and the model's one-sentence
    /// explanation. Fallback, piped-input repair, issue and escalation notes
    /// follow, one per line, with their control characters shown. Each line is
    /// cut to `width` (0 leaves them whole).
    public static func widgetNote(_ result: AgentResult, width: Int = 0) -> String {
        switch result.outcome {
        case .command:
            break
        case .decline(let reason):
            return TerminalSize.fit(TerminalText.visible(reason), width: width - 1)
        case .clarify(let question):
            return TerminalSize.fit(TerminalText.visible(question), width: width - 1)
        }
        var lines: [String] = []
        if result.isFallback, !result.proposal.explanation.isEmpty {
            lines.append(result.proposal.explanation)
        }
        let explanation = result.proposal.explanation.trimmingCharacters(in: .whitespacesAndNewlines)
        if result.risk.level != .safe {
            var line = result.risk.level.rawValue
            if !result.risk.reasons.isEmpty { line += ": " + result.risk.reasons.joined(separator: "; ") }
            if !result.isFallback, !explanation.isEmpty { line += ". " + explanation }
            lines.append(line)
        } else if !result.isFallback, !explanation.isEmpty {
            lines.append("safe. " + explanation)
        }
        if let note = pipedInputNote(result) { lines.append(note) }
        lines.append(contentsOf: result.issues.map(issueText))
        if let failure = result.escalationError {
            lines.append("used the on-device model, remote failed: " + failure)
        }
        return lines.map { TerminalSize.fit(TerminalText.visible($0), width: width - 1) }.joined(separator: "\n")
    }

    /// The colored risk badge and its reasons.
    public static func riskLines(_ risk: RiskAssessment, style: TerminalStyle) -> [String] {
        let badge: String
        switch risk.level {
        case .safe: badge = style.badge("SAFE", background: 42)
        case .caution: badge = style.badge("CAUTION", background: 43)
        case .destructive: badge = style.badge("DESTRUCTIVE", background: 41)
        }
        var lines = ["  " + badge]
        for reason in risk.reasons {
            let text = "    - " + TerminalText.visible(reason)
            lines.append(risk.level == .destructive ? style.red(text) : risk.level == .caution ? style.yellow(text) : style.dim(text))
        }
        return lines
    }

    /// One line per remaining validation issue.
    public static func issueLines(_ issues: [ValidationIssue], style: TerminalStyle) -> [String] {
        issues.map { issue in
            let text = "  ! " + issueText(issue)
            return issue.severity == .error ? style.red(text) : style.yellow(text)
        }
    }

    /// Source, latency, attempts and any rewrites made in code, e.g.
    /// "on-device, 1.4 s, 2 attempts" or "on-device, 1.4 s, rewrote --max-depth=1 as -d 1".
    public static func footer(_ result: AgentResult) -> String {
        var parts = [sourceName(result.proposal.source), seconds(result.latency)]
        if result.attempts > 1 { parts.append("\(result.attempts) attempts") }
        for fix in result.fixes { parts.append("rewrote \(fix.before) as \(fix.after)") }
        return parts.joined(separator: ", ")
    }

    /// For a command repaired for piped input (`HarnessFeatures.stdinRepair`),
    /// what windfall left out: "windfall left out notes.txt so the command
    /// reads the piped input". The model's explanation is for the command it
    /// wrote and may name that file, so the panel shows this right under it,
    /// and the widget's note shows it too. Nil with no repair.
    public static func pipedInputNote(_ result: AgentResult) -> String? {
        guard let repair = result.pipedInputRepair, !repair.removed.isEmpty else { return nil }
        return "windfall left out \(repair.removed.joined(separator: " ")) so the command reads the piped input"
    }

    /// "on-device", or "provider/model" for a remote source, e.g. "fm/pcc".
    public static func sourceName(_ source: ProposalSource) -> String {
        switch source {
        case .onDevice: "on-device"
        case .remote(let provider, let model): "\(provider)/\(model)"
        case .recipe(let reason): "recipe (\(reason))"
        }
    }

    /// "error: ... (hint)", on one line with its control characters shown.
    static func issueText(_ issue: ValidationIssue) -> String {
        var text = "\(issue.severity.rawValue): \(issue.message)"
        if let hint = issue.fixHint { text += " (\(hint))" }
        return TerminalText.visible(text)
    }

    static func seconds(_ duration: Duration) -> String {
        let ms = duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000
        return "\(ms / 1000).\((ms % 1000) / 100) s"
    }
}
