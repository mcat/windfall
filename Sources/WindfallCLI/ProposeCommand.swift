import Darwin
import Foundation
import WindfallApp
import WindfallKit
import WindfallModel
import WindfallRecall
import WindfallRisk

/// `windfall "request"`, `windfall --widget -- "request"` and `windfall --emit -- "request"`.
enum ProposeCommand {
    /// Where an approved command goes.
    enum Mode: Sendable, Equatable {
        /// windfall asks, then runs the command in a child zsh. For scripts and other shells.
        case direct
        /// The Ctrl-G widget: only the command on stdout, for the prompt buffer.
        case widget
        /// The zsh `wf` function: the panel on the terminal, only the command on
        /// stdout, and what to do with it as the exit status (`EmitAction`).
        case emit
    }

    static func run(
        request: String, widget: Bool, options: GlobalOptions, local: LocalModel? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) async -> Int32 {
        await run(request: request, mode: widget ? .widget : .direct, options: options, local: local, environment: environment)
    }

    /// `environment` names the windfall home (config, personal history, the
    /// outcome log) and holds the zsh integration's outcome id.
    static func run(
        request: String, mode: Mode, options: GlobalOptions, local: LocalModel? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) async -> Int32 {
        // Piped input is read once: it becomes context, and the approved command gets the same bytes.
        // The widget's stdin belongs to the line editor, and `wf` hands piped input to direct mode.
        let piped = (mode == .direct && Output.stdinReady(milliseconds: 300)) ? PipedInput.readStandardInput() : nil
        // The outcome log (windfall outcomes on); nil, after one lstat, while it is off.
        let outcome = OutcomeDraft.start(OutcomeDraft.mode(mode), options: options, environment: environment)
        return await run(request: request, mode: mode, options: options, local: local, environment: environment,
                         piped: piped, outcome: outcome, clarifications: 0)
    }

    /// One request, with the piped input and outcome draft of the request it
    /// belongs to. A clarify answer is a new request but keeps both, so the
    /// shell's outcome id is not written twice and the pipe is not read twice.
    static func run(
        request: String, mode: Mode, options: GlobalOptions, local: LocalModel?,
        environment: [String: String], piped: PipedInput?, outcome: OutcomeDraft?, clarifications: Int
    ) async -> Int32 {
        // Show the spinner before the context and the recipe index load, so
        // the first feedback does not wait for them (about 30 ms, more when cold).
        let spinner = makeSpinner(mode)
        spinner.start()
        let context = collectContext(piped: piped)
        let proposed: Proposed
        do {
            proposed = try await propose(request, context: context, mode: mode, options: options, local: local, spinner: spinner,
                                         environment: environment)
        } catch {
            outcome?.recordFailure(request: request, decision: .error)
            return fail(error, mode: mode)
        }
        if case .clarify(let question) = proposed.result.outcome {
            return await clarify(proposed.result, question: question, request: request, mode: mode, options: options,
                                 local: local, environment: environment, piped: piped, outcome: outcome,
                                 clarifications: clarifications)
        }
        return approve(proposed.result, request: request, context: context, mode: mode, piped: piped, options: options,
                       outcome: outcome, source: proposed.source, environment: environment)
    }

    /// Shows the question, reads one answer on `/dev/tty`, and treats it as a
    /// new request. Empty answers and a second clarify end the request with no
    /// command. The widget's stderr is captured by the shell, so its prompt
    /// carries the question too.
    static func clarify(
        _ result: AgentResult, question: String, request: String, mode: Mode, options: GlobalOptions,
        local: LocalModel?, environment: [String: String], piped: PipedInput?, outcome: OutcomeDraft?,
        clarifications: Int
    ) async -> Int32 {
        let ui = TerminalUI(surface: mode == .emit ? .terminal : .standardError)
        ui.show(result, compact: mode == .widget)
        guard clarifications < 1 else { return finishWithoutCommand(result, request: request, outcome: outcome) }
        let prompt = mode == .widget ? "\n  " + question + "\n  answer: " : "\n  answer: "
        guard let answer = ui.askLine(prompt) else {
            return finishWithoutCommand(result, request: request, outcome: outcome)
        }
        return await run(request: answer, mode: mode, options: options, local: local, environment: environment,
                         piped: piped, outcome: outcome, clarifications: clarifications + 1)
    }

    private static func finishWithoutCommand(_ result: AgentResult, request: String, outcome: OutcomeDraft?) -> Int32 {
        outcome?.recordFailure(request: request, decision: .none, result: result, source: .onDevice)
        return 0
    }

    /// The agent's result and which model wrote it, for the outcome log.
    struct Proposed {
        var result: AgentResult
        var source: OutcomeRecord.Source
    }

    /// The shell context, with `piped` input or a failed command's `output` as the excerpt.
    /// Only piped input marks the context as piped (`ShellContext.stdinIsPiped`).
    static func collectContext(piped: PipedInput?, output: String? = nil) -> ShellContext {
        let excerpt = piped?.text ?? output
        let collector = ContextCollector(
            environment: ProcessInfo.processInfo.environment,
            gitProbe: ContextCollector.probeGit,
            listDirectory: ContextCollector.listEntries,
            readStdin: { excerpt }
        )
        var context = collector.collect(includeStdin: excerpt != nil)
        context.stdinIsPiped = piped?.text != nil
        return context
    }

    /// Runs the agent, with the spinner and verbose output `mode` wants.
    /// Pass a `spinner` that is already running to keep it; it is stopped here.
    static func propose(
        _ request: String, context: ShellContext, mode: Mode, options: GlobalOptions, local: LocalModel?,
        spinner running: Spinner? = nil, environment: [String: String] = ProcessInfo.processInfo.environment
    ) async throws -> Proposed {
        let spinner = running ?? makeSpinner(mode)
        spinner.start()
        let parts: Composition
        let escalation: WindfallApp.EscalationPolicy
        do {
            parts = Composition(options: options, local: local, environment: environment)
            escalation = try parts.escalation()
        } catch {
            spinner.stop()
            throw error
        }
        if options.verbose {
            spinner.stop()
            Verbose.examples(parts.retriever, request: request)
            spinner.start()
        }
        let agent = parts.agent(escalation: escalation) { spinner.update($0.label) }
        do {
            let result = try await agent.propose(request, context: context)
            spinner.stop()
            if options.verbose { Verbose.attempts(parts.trace.entries) }
            return Proposed(result: result, source: OutcomeDraft.source(result, escalation: escalation))
        } catch {
            spinner.stop()
            if options.verbose { Verbose.attempts(parts.trace.entries) }
            throw error
        }
    }

    /// Takes a result through approval and writes what the mode puts on stdout.
    /// `ui` replaces the default UI, for example to change the widget's note.
    /// With an `outcome` draft, what the user chose goes to the outcome log
    /// once stdout is written; `source` says which model wrote the command.
    /// A command that ran goes to personal history in the windfall home
    /// `environment` names, unless `options` say `--no-history` or the line
    /// was private (`historyRecorder`).
    static func approve(
        _ result: AgentResult, request: String, context: ShellContext, mode: Mode,
        piped: PipedInput?, options: GlobalOptions, ui: (any ApprovalPrompting)? = nil,
        outcome: OutcomeDraft? = nil, source: OutcomeRecord.Source = .onDevice,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Int32 {
        let history = historyRecorder(options: options, environment: environment)
        let flow = ApprovalFlow(classifier: RiskClassifier(), runner: Runner(input: piped), history: history)
        switch mode {
        case .emit:
            let action = flow.handleEmit(result, ui: ui ?? TerminalUI(surface: .terminal))
            Output.emit(action)
            outcome?.record(result, request: request, source: source, action: action)
            return action.exitStatus
        case .direct, .widget:
            let approval = flow.handle(
                result, request: request, context: context,
                mode: mode == .widget ? .widget : .direct, ui: ui ?? TerminalUI()
            )
            if case .emitted(let command) = approval {
                Output.out(command + "\n")
            }
            outcome?.record(result, request: request, source: source, outcome: approval)
            return approval.exitStatus
        }
    }

    /// Where a command that ran and exited 0 is saved: personal history in
    /// the windfall home `environment` names. Nil under `--no-history`, and
    /// for a line the zsh integration marked private (it starts with a
    /// space), such as ` cmd | wf request`, which runs `windfall "request"`.
    static func historyRecorder(options: GlobalOptions, environment: [String: String]) -> HistoryRecorder? {
        if options.noHistory || OutcomeLog.shellID(environment: environment) == .privateLine { return nil }
        return HistoryRecorder(log: HistoryLog(fileURL: HistoryLog.defaultURL(environment: environment)))
    }

    static func makeSpinner(_ mode: Mode) -> Spinner {
        switch mode {
        case .direct: Spinner(enabled: isatty(STDERR_FILENO) != 0)
        case .widget: Spinner(enabled: false)
        case .emit: Spinner.onTerminal()
        }
    }

    /// Reports an error on stderr. The widget adds its own "windfall:" prefix.
    /// A remote server's error text is part of some messages, so control characters are shown.
    static func fail(_ error: any Error, widget: Bool) -> Int32 {
        let message = TerminalText.visible(error.localizedDescription, keepingNewlines: true)
        Output.err((widget ? "" : "windfall: ") + message + "\n")
        return 1
    }

    static func fail(_ error: any Error, mode: Mode) -> Int32 {
        fail(error, widget: mode == .widget)
    }
}

/// The --verbose output, all on stderr, with control characters in recipes,
/// model commands and lint messages shown (`TerminalText`).
enum Verbose {
    static func examples(_ retriever: BM25Retriever, request: String) {
        let hits = retriever.search(request, limit: Agent.exampleCount)
        var lines = ["retrieved examples (\(retriever.count) recipes):"]
        if hits.isEmpty { lines.append("  none") }
        for hit in hits {
            let origin = hit.entry.origin == .bundled ? "" : " " + hit.entry.origin.rawValue
            lines.append("  " + String(format: "%.2f", hit.score) + origin + "  " + hit.entry.recipe.request)
            lines.append("        \(hit.entry.recipe.command)")
        }
        Output.err(lines.map { TerminalText.visible($0) }.joined(separator: "\n") + "\n")
    }

    static func attempts(_ entries: [TraceEntry]) {
        Output.err(attemptLines(entries).joined(separator: "\n") + "\n")
    }

    /// One line per attempt and per issue, each with its control characters shown.
    static func attemptLines(_ entries: [TraceEntry]) -> [String] {
        var lines = ["attempts:"]
        for (i, entry) in entries.enumerated() {
            lines.append("  \(i + 1). [\(entry.generator)] \(entry.command)")
            for issue in entry.issues {
                var text = "     \(issue.severity.rawValue): \(issue.message)"
                if let hint = issue.fixHint { text += " (\(hint))" }
                lines.append(text)
            }
        }
        return lines.map { TerminalText.visible($0) }
    }
}
