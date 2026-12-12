import Darwin
import Foundation
import WindfallApp
import WindfallKit
import WindfallModel
import WindfallRisk

/// `windfall explain ["command"]`.
///
/// With a command, explains what it does and shows its risk. With nothing,
/// or with piped input, it explains the last output instead: see
/// `AnswerCommand`, which `wf ?` also uses. `--brief` keeps either to two
/// lines, for the Ctrl-G widget.
enum ExplainCommand {
    static func run(
        text: String?, options: GlobalOptions, local: LocalModel? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) async -> Int32 {
        let surface: AnswerCommand.Surface = options.brief ? .brief : .direct
        guard let text else {
            return await AnswerCommand.run(question: nil, surface: surface, options: options, local: local, fallbackRequest: nil,
                                           environment: environment)
        }
        // `make 2>&1 | wf explain make`: the piped text is that command's output.
        // An open pipe with nothing in it is no output: explain the command.
        if Output.stdinReady(milliseconds: 300), let piped = LastOutput.piped() {
            return await AnswerCommand.run(question: nil, surface: surface, options: options, local: local, fallbackRequest: nil, subject: text, piped: piped,
                                           environment: environment)
        }
        return await explainCommand(text, brief: options.brief, options: options, local: local, environment: environment)
    }

    /// Explains a command without running it. The classifier, not the model, rates its risk.
    static func explainCommand(
        _ command: String, brief: Bool, options: GlobalOptions, local: LocalModel?,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) async -> Int32 {
        let parts = Composition(options: options, useHistory: false, local: local, environment: environment)
        let escalation: WindfallApp.EscalationPolicy
        do {
            escalation = try parts.escalation()
        } catch {
            return ProposeCommand.fail(error, widget: brief)
        }
        let context = ContextCollector().collect(includeStdin: false)
        let spinner = Spinner(message: "explaining", enabled: !brief && isatty(STDERR_FILENO) != 0)
        let agent = parts.agent(escalation: escalation) { spinner.update($0.label) }
        spinner.start()
        let explanation: String
        do {
            explanation = try await agent.explain(command, context: context)
            spinner.stop()
        } catch {
            spinner.stop()
            return ProposeCommand.fail(error, widget: brief)
        }

        let risk = RiskClassifier().assess(command)
        if brief {
            Output.out(briefText(explanation, risk: risk, width: TerminalSize.columns()))
            return 0
        }
        let style = TerminalStyle(enabled: isatty(STDOUT_FILENO) != 0 && (ProcessInfo.processInfo.environment["NO_COLOR"] ?? "").isEmpty)
        let lines = [TerminalText.visible(explanation, keepingNewlines: true), ""] + ProposalFormatter.riskLines(risk, style: style)
        Output.out(lines.joined(separator: "\n") + "\n")
        return 0
    }

    /// The two lines `--brief` prints for the Ctrl-G widget: the explanation's
    /// first line, then the risk when it is not safe, else its second line.
    /// The widget prints them above the prompt as they are, so control
    /// characters are shown (`TerminalText`), never sent.
    static func briefText(_ explanation: String, risk: RiskAssessment, width: Int) -> String {
        var lines = Array(explanation.split(whereSeparator: \.isNewline).prefix(1).map(String.init))
        if risk.level != .safe {
            lines.append(risk.level.rawValue + (risk.reasons.isEmpty ? "" : ": " + risk.reasons.joined(separator: "; ")))
        } else if let second = explanation.split(whereSeparator: \.isNewline).dropFirst().first {
            lines.append(String(second))
        }
        return lines.map { AnswerFormatter.clip(TerminalText.visible($0), width: width) }.joined(separator: "\n") + "\n"
    }
}
