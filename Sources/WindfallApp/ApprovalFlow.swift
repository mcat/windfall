import WindfallKit

/// The user's answer to the single-keypress prompt.
public enum KeyChoice: Sendable, Hashable {
    /// Enter.
    case run
    /// e: edit the command first.
    case edit
    /// p: put the command in the next shell prompt (`wf` only).
    case prompt
    /// c: copy it to the clipboard.
    case copy
    /// n, q, Esc or Ctrl-C.
    case cancel
}

/// Everything the approval flow needs from the user. TerminalUI is the real one.
public protocol ApprovalPrompting: AnyObject {
    /// Shows a proposal. `compact` is used in widget mode, where only a short
    /// note on stderr fits next to the prompt.
    func show(_ result: AgentResult, compact: Bool)
    /// Shows a command the user just edited, with its new risk.
    func showEdited(_ command: String, risk: RiskAssessment)
    /// Waits for one key: run, edit, copy or cancel.
    func askKey() -> KeyChoice
    /// Waits for one of `offering`. The default asks `askKey()`.
    func askKey(offering: [KeyChoice]) -> KeyChoice
    /// Asks for a replacement command. Returns the original when the input is empty.
    func edit(_ command: String) -> String
    /// Asks one free-text question on the terminal and returns the answer, or
    /// nil when there is no terminal or the answer is empty.
    func askLine(_ prompt: String) -> String?
    /// Asks the user to type "yes". True only when they did.
    func confirmTyped(_ command: String, risk: RiskAssessment) -> Bool
    /// Asks the user to type "yes" to run, or a letter for one of `offering`.
    /// Returns `.run` only for "yes". The default asks `confirmTyped`.
    func confirmTyped(_ command: String, risk: RiskAssessment, offering: [KeyChoice]) -> KeyChoice
    /// Copies to the clipboard. True on success.
    func copy(_ command: String) -> Bool
    /// Tidies the screen once `wf` knows what to do. The default does nothing.
    func settle(_ action: EmitAction)
    /// A one-line message for the user.
    func notice(_ message: String)
}

extension ApprovalPrompting {
    public func askLine(_ prompt: String) -> String? { nil }

    public func askKey(offering: [KeyChoice]) -> KeyChoice { askKey() }

    public func confirmTyped(_ command: String, risk: RiskAssessment, offering: [KeyChoice]) -> KeyChoice {
        confirmTyped(command, risk: risk) ? .run : .cancel
    }

    public func settle(_ action: EmitAction) {}
}

/// What happened to a proposal after the approval step.
public enum ApprovalOutcome: Sendable, Hashable {
    /// windfall ran the command and it exited with `status`.
    case ran(command: String, status: Int32)
    /// Widget mode: print `command` on stdout for the shell to put in the buffer.
    case emitted(String)
    /// The command went to the clipboard.
    case copied(String)
    /// The user said no.
    case cancelled
    /// Policy does not allow running this command from windfall.
    case refused(String)
    /// The request-side signal declined the request. Nothing ran.
    case declined(String)

    /// The process exit status windfall should use for this outcome.
    public var exitStatus: Int32 {
        switch self {
        case .ran(_, let status): status
        case .emitted, .copied, .declined: 0
        case .cancelled: 130
        case .refused: 1
        }
    }
}

/// Applies an ApprovalDecision to a proposal: asks the user, runs the
/// command or hands it to the shell, and records approved successes.
public struct ApprovalFlow {
    let classifier: any RiskClassifying
    let runner: any CommandRunning
    let history: (any HistoryRecording)?
    let decide: (RiskAssessment, InvocationMode) -> ApprovalDecision

    public init(
        classifier: any RiskClassifying,
        runner: any CommandRunning,
        history: (any HistoryRecording)? = nil,
        decide: @escaping (RiskAssessment, InvocationMode) -> ApprovalDecision = ApprovalPolicy.decide
    ) {
        self.classifier = classifier
        self.runner = runner
        self.history = history
        self.decide = decide
    }

    /// Takes the agent's result through approval. Nothing is printed to stdout here;
    /// for `.emitted` the caller prints the command.
    public func handle(
        _ result: AgentResult, request: String, context: ShellContext,
        mode: InvocationMode, ui: any ApprovalPrompting
    ) -> ApprovalOutcome {
        // A request-side outcome has no command. It is shown, never run.
        switch result.outcome {
        case .command:
            break
        case .decline(let reason):
            ui.show(result, compact: mode == .widget)
            return .declined(reason)
        case .clarify:
            // ProposeCommand asks the question and starts a new request before
            // approval. This is the defensive path for any other caller.
            ui.show(result, compact: mode == .widget)
            return .cancelled
        }
        ui.show(result, compact: mode == .widget)
        let command = result.proposal.command
        let decision = decide(result.risk, mode)
        let check = Self.extraCheck(result)
        switch mode {
        case .widget:
            if check != nil, decision == .autoRun || decision == .confirm {
                ui.notice(result.isFallback
                    ? "this is a saved command for another request; check it before you press Enter"
                    : "the command still has errors; check it before you press Enter")
            }
            return handleWidget(command, risk: result.risk, decision: decision, ui: ui)
        case .direct:
            return handleDirect(command, risk: result.risk, decision: decision, check: check,
                                request: request, context: context, ui: ui)
        }
    }

    /// The notice before the typed "yes" a command with lint errors needs.
    public static let lintErrorsNotice = "windfall found errors in this command, so it may not work as proposed"

    /// The notice shown before a typed "yes", for a result that needs one whatever the policy says, or nil.
    ///
    /// The policy sees only the risk. A command the linter still has errors for (a parse
    /// error, a missing tool) gets this extra check. So does a recipe offered in place of
    /// such a command (`AgentResult.isFallback`): it lints clean, but it was saved for
    /// another request, so it is no more trusted than the command it replaced.
    static func extraCheck(_ result: AgentResult) -> String? {
        if result.issues.contains(where: { $0.severity == .error }) {
            return lintErrorsNotice
        }
        if result.isFallback {
            return "this command was saved for another request; check that it does what you asked"
        }
        return nil
    }

    /// Widget mode never runs anything: the shell's Enter is the approval.
    private func handleWidget(_ command: String, risk: RiskAssessment, decision: ApprovalDecision, ui: any ApprovalPrompting) -> ApprovalOutcome {
        switch decision {
        case .autoRun, .confirm:
            return .emitted(command)
        case .confirmTyped:
            return ui.confirmTyped(command, risk: risk) ? .emitted(command) : .cancelled
        case .refuse:
            ui.notice("windfall will not place this command in the prompt")
            return .refused(command)
        }
    }

    private func handleDirect(
        _ proposed: String, risk proposedRisk: RiskAssessment, decision proposedDecision: ApprovalDecision,
        check: String?, request: String, context: ShellContext, ui: any ApprovalPrompting
    ) -> ApprovalOutcome {
        var command = proposed
        var risk = proposedRisk
        var decision = proposedDecision
        var edited = false

        while true {
            switch decision {
            case .refuse:
                ui.notice("windfall will not run this command. Copy it yourself if you are sure.")
                return .refused(command)
            case .autoRun where !edited && check == nil:
                // Policy approved it, not the user, so it is not recorded.
                return .ran(command: command, status: runner.run(command, cwd: context.cwd))
            case .confirmTyped:
                guard ui.confirmTyped(command, risk: risk) else { return .cancelled }
                return execute(command, risk: risk, request: request, context: context, ui: ui)
            case .confirm, .autoRun:
                switch ui.askKey() {
                case .run:
                    if let check, !edited {
                        ui.notice(check)
                        guard ui.confirmTyped(command, risk: risk) else { return .cancelled }
                    }
                    return execute(command, risk: risk, request: request, context: context, ui: ui)
                case .cancel:
                    return .cancelled
                case .prompt:
                    // Only `wf` can put a command in the prompt; not offered here.
                    continue
                case .copy:
                    if ui.copy(command) { return .copied(command) }
                    ui.notice("could not copy to the clipboard")
                case .edit:
                    let replacement = ui.edit(command)
                    guard replacement != command else { continue }
                    command = replacement
                    risk = classifier.assess(command)
                    decision = decide(risk, .direct)
                    edited = true
                    ui.showEdited(command, risk: risk)
                }
            }
        }
    }

    /// Runs a command the user approved and records it when it succeeds.
    /// Destructive commands are never recorded: history feeds retrieval, and an
    /// `rm -rf` saved there would be offered as the example for harmless requests.
    private func execute(_ command: String, risk: RiskAssessment, request: String, context: ShellContext, ui: any ApprovalPrompting) -> ApprovalOutcome {
        let status = runner.run(command, cwd: context.cwd)
        if status == 0, risk.level < .destructive, let history {
            do {
                try history.record(request: request, command: command, risk: risk.level, context: context)
            } catch {
                ui.notice("could not save to history: \(error.localizedDescription)")
            }
        }
        return .ran(command: command, status: status)
    }
}
