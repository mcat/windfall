import Darwin
import Foundation
import WindfallApp
import WindfallCapture
import WindfallKit
import WindfallModel
import WindfallRisk

/// `wf ?`, `windfall explain` with nothing to explain, and questions about
/// the last output such as `wf "which of these is biggest?"`.
///
/// The output comes from piped input, else from what `windfall shell`
/// captured for the last command, else, after asking, from running the last
/// command again when it is on the read-only allowlist. Without any, the
/// answer uses the command and its exit status alone.
///
/// The answer is at most six short lines fitted to the terminal; `--brief`
/// gives two. A suggested "Next:" command goes through the same lint, risk
/// check and approval as any proposal, so nothing runs that the user did not
/// approve.
enum AnswerCommand {
    /// Where the answer goes.
    enum Surface: Sendable, Equatable {
        /// `windfall ?`: the answer on stdout, the panel on stderr; an approved command runs in a child zsh.
        case direct
        /// The zsh `wf` function: the answer and panel on the terminal, an
        /// approved command on stdout for the shell to run (`EmitAction`).
        case emit
        /// The Ctrl-G explain: two lines on stdout, nothing asked.
        case brief
    }

    /// - Parameters:
    ///   - question: nil asks what happened.
    ///   - subject: the command the piped output came from, when the user named it.
    ///   - fallbackRequest: for a weak reference ("kill it"), the request to
    ///     make a command from when there is no captured output to read.
    ///   - piped: piped text the caller already read.
    ///   - environment: the zsh integration's variables (the last command,
    ///     the capture session, the outcome id) and the windfall home.
    static func run(
        question: String?, surface: Surface, options: GlobalOptions, local: LocalModel?,
        fallbackRequest: String?, subject: String? = nil, piped: String? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) async -> Int32 {
        let cwd = FileManager.default.currentDirectoryPath
        let stdinPiped = piped == nil && surface != .emit && Output.stdinHasData
        let captured = LastOutput.captured(environment: environment, cwd: cwd)
        // "kill it" with input piped in, or with no output to read: make a command, as before.
        if let fallbackRequest, stdinPiped || captured == nil {
            return await ProposeCommand.run(request: fallbackRequest, mode: surface == .emit ? .emit : .direct, options: options, local: local,
                                            environment: environment)
        }

        let notes = Notes(surface: surface, environment: environment)
        let last = LastCommand(environment: environment)
        var source: LastOutput.Source?
        if let text = piped ?? (stdinPiped ? LastOutput.piped() : nil) {
            source = .piped(text)
        } else if let captured {
            source = .captured(captured)
        }
        if source == nil, surface != .brief, let command = last.command,
           RerunAllowlist.allows(command, classifier: RiskClassifier()) {
            switch Rerun.ask(command) {
            case .cancel:
                return EmitAction.cancelStatus
            case .no:
                break
            case .yes:
                // A slow command shows something at once, and Ctrl-C stops it.
                let message = Self.rerunMessage(command)
                let running = surface == .emit ? Spinner.onTerminal(message) : Spinner(message: message)
                running.start()
                let result = Rerun.run(command, cwd: cwd)
                running.stop()
                if let result {
                    source = .rerun(command: command, output: result.output, status: result.status, cut: result.cut, timedOut: result.timedOut)
                }
            }
        }
        guard let ask = makeQuestion(source: source, last: last, subject: subject, question: question, brief: surface == .brief) else {
            notes.error("nothing to explain yet. Run a command first, or pipe output in: make 2>&1 | wf ?")
            return 1
        }

        // A header says what is explained, unless that is just the piped text.
        // It and the spinner come first, before the context and model setup.
        if surface != .brief, ask.command != nil { notes.header(header(ask, source: source)) }
        let spinner = surface == .brief ? Spinner(enabled: false) : surface == .emit ? Spinner.onTerminal("reading the output") : Spinner(message: "reading the output")
        spinner.start()
        let started = ContinuousClock.now
        var context = ProposeCommand.collectContext(piped: nil)
        if case .captured(let entry) = source, entry.cwd != CaptureEntry.unknownFolder { context.cwd = entry.cwd }

        let parts = Composition(options: options, useHistory: false, local: local, environment: environment)
        // The outcome log records the Next command, if the answer has one and it is offered.
        let outcome = surface == .brief ? nil : OutcomeDraft.start(.next, options: options, environment: environment)
        let answer: OutputAnswer
        let answeredBy: OutcomeRecord.Source
        do {
            let answerer = OutputAnswerer(parts: parts, escalation: try parts.escalation())
            (answer, answeredBy) = try await answerer.sourcedAnswer(ask, context: context)
            spinner.stop()
        } catch {
            spinner.stop()
            notes.error(error.localizedDescription)
            return 1
        }

        let width = TerminalSize.columns(environment: environment)
        let parsed = AnswerFormatter.parse(answer.text)
        if surface == .brief {
            Output.out(briefText(parsed, width: width))
            return 0
        }

        var lines = AnswerFormatter.fit(parsed.lines, width: width, maxLines: parsed.next == nil ? 6 : 5)
        if let advice = parsed.nextAdvice, lines.count < 6 { lines.append("Next: " + advice) }
        if case .rerun(_, _, _, _, true) = source {
            notes.dim("(stopped after \(Int(Rerun.timeLimit)) s; windfall read what it printed by then)")
        } else if answer.outputCut, ask.output != nil, !(lines.last ?? "").contains("cut") {
            notes.dim("(the output was long; windfall read its start, end and error lines)")
        }
        // Without a terminal to ask on, the suggestion is only shown.
        let canAsk = PlainTTY() != nil
        if let next = parsed.next, !canAsk { lines.append("Next: " + TerminalText.visible(next)) }
        notes.answer(lines, surface: surface)
        if ask.output == nil, !last.insideShell, ShellTip.due(environment: environment) {
            notes.dim(TerminalSize.fit(ShellTip.text, width: width - 1))
            ShellTip.shown(environment: environment)
        }

        guard let next = parsed.next, canAsk else { return 0 }
        let risk = RiskClassifier().assess(next)
        let issues = await Composition.linter().validate(next)
        let result = AgentResult(
            proposal: Proposal(command: next, explanation: "", source: .onDevice),
            risk: risk, issues: issues, attempts: 1, escalated: false, latency: ContinuousClock.now - started
        )
        var quiet = options
        quiet.noHistory = true
        return ProposeCommand.approve(
            result, request: question ?? "explain the last output", context: context,
            mode: surface == .emit ? .emit : .direct, piped: nil, options: quiet,
            outcome: outcome, source: answeredBy, environment: environment
        )
    }

    /// The two lines `--brief` prints for the Ctrl-G widget, which shows them
    /// above the prompt as they are: the answer's first line, then the Next
    /// suggestion or the second line. Control characters are shown, never sent.
    /// The spinner's text while the last command runs again. The command is
    /// shown first and cut after, so the cut counts what is drawn: a control
    /// character takes two columns once shown.
    static func rerunMessage(_ command: String) -> String {
        "running \(TerminalSize.fit(TerminalText.visible(command), width: 40)) again"
    }

    static func briefText(_ parsed: AnswerFormatter.Answer, width: Int) -> String {
        let second = parsed.next.map { "Next: " + $0 } ?? parsed.nextAdvice.map { "Next: " + $0 } ?? parsed.lines.dropFirst().first
        let lines = ([parsed.lines.first] + [second]).compactMap { $0 }.map { AnswerFormatter.clip(TerminalText.visible($0), width: width) }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The question for the model, or nil when there is nothing at all to explain.
    static func makeQuestion(source: LastOutput.Source?, last: LastCommand, subject: String?, question: String?, brief: Bool) -> OutputQuestion? {
        switch source {
        case .captured(let entry):
            return OutputQuestion(command: entry.command, status: entry.status, output: entry.output, outputWasCut: entry.truncated, question: question, brief: brief)
        case .piped(let text):
            return OutputQuestion(command: subject, status: nil, output: text, question: question, brief: brief)
        case .rerun(let command, let output, let status, let cut, let timedOut):
            return OutputQuestion(command: command, status: status, output: output, outputWasCut: cut || timedOut, question: question, brief: brief)
        case nil:
            guard let command = last.command else { return nil }
            return OutputQuestion(command: SecretRedaction.redact(command), status: last.status, output: nil, question: question, brief: brief)
        }
    }

    /// One dim line that says what the answer is about, e.g. "ls -la · exit 1 · reran it".
    /// The separator is ASCII under a locale that is not UTF-8.
    static func header(_ question: OutputQuestion, source: LastOutput.Source?) -> String {
        var parts = [question.command ?? "piped input"]
        if let status = question.status, status != 0 { parts.append("exit \(status)") }
        switch source {
        case .captured: break
        case .piped: parts.append("piped output")
        case .rerun(_, _, _, _, let timedOut): parts.append(timedOut ? "reran it, stopped after \(Int(Rerun.timeLimit)) s" : "reran it")
        case nil: parts.append("no output captured")
        }
        return parts.joined(separator: " \(Glyphs.dot) ")
    }
}

/// The shell's last command, as the zsh integration exports it. windfall's
/// own invocations do not count: there is nothing to explain in them.
struct LastCommand {
    var command: String?
    var status: Int32?
    var insideShell: Bool

    init(environment: [String: String]) {
        let line = environment["WINDFALL_LAST_COMMAND"].flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        command = line.flatMap { LastOutput.windfallArguments($0) == nil ? $0 : nil }
        status = environment["WINDFALL_LAST_STATUS"].flatMap { Int32($0.trimmingCharacters(in: .whitespaces)) }
        insideShell = !(environment[CaptureStore.insideKey] ?? "").isEmpty
    }
}

/// Where `AnswerCommand` writes: stdout and stderr, or the terminal for `wf`,
/// whose stdout carries only the approved command. The text can hold a
/// captured command, a model's answer or a server's error, so its control
/// characters are shown (`TerminalText`), never sent.
struct Notes {
    let surface: AnswerCommand.Surface
    let style: TerminalStyle
    let tty: PlainTTY?

    init(surface: AnswerCommand.Surface, environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.surface = surface
        tty = surface == .emit ? PlainTTY() : nil
        let noColor = !(environment["NO_COLOR"] ?? "").isEmpty
        style = TerminalStyle(enabled: !noColor && (tty != nil || isatty(STDERR_FILENO) != 0))
    }

    func header(_ text: String) {
        note(style.dim(TerminalSize.fit(TerminalText.visible(text), width: TerminalSize.columns() - 1)))
    }

    func dim(_ text: String) {
        note(style.dim(TerminalText.visible(text)))
    }

    func error(_ message: String) {
        note((surface == .brief ? "" : "windfall: ") + TerminalText.visible(message, keepingNewlines: true))
    }

    /// The answer itself: stdout, except for `wf`, where it goes to the terminal.
    func answer(_ lines: [String], surface: AnswerCommand.Surface) {
        guard !lines.isEmpty else { return }
        let text = lines.map { TerminalText.visible($0) }.joined(separator: "\n") + "\n"
        if surface == .emit { write(text) } else { Output.out(text) }
    }

    private func note(_ line: String) {
        write(line + "\n")
    }

    private func write(_ text: String) {
        if let tty { tty.write(text) } else { Output.err(text) }
    }
}
