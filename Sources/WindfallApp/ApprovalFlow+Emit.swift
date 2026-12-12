import WindfallKit

/// Approval for `windfall --emit`, behind the zsh `wf` function.
///
/// The policy decides as it does for `windfall "request"`: a keypress, a typed
/// "yes", or a refusal. Putting the command in the prompt (`p`) and copying it
/// (`c`) are always offered, since the user still runs it by hand.
extension ApprovalFlow {
    /// Shows the proposal and returns what the shell should do with it.
    public func handleEmit(_ result: AgentResult, ui: any ApprovalPrompting) -> EmitAction {
        // A request-side outcome has no command. Leave the panel on screen:
        // there is no command for the shell to place or run.
        switch result.outcome {
        case .command:
            break
        case .decline:
            ui.show(result, compact: false)
            return .declined
        case .clarify:
            // ProposeCommand asks before this point.
            ui.show(result, compact: false)
            return .cancelled
        }
        ui.show(result, compact: false)
        let decision = decide(result.risk, .direct)
        let action = emitChoice(result.proposal.command, risk: result.risk, decision: decision, check: Self.extraCheck(result), ui: ui)
        ui.settle(action)
        return action
    }

    /// A command the user edited in `vared` and accepted with Enter.
    ///
    /// The Enter was the approval when the policy would have taken a keypress
    /// and the command is safe, is the proposal itself (`unchanged`), or is no
    /// riskier than the proposal was (`proposedRisk`): the panel already
    /// showed that much risk. Otherwise the new risk is shown and windfall
    /// asks again, under the policy for the new command. `check` is the notice
    /// for a command that still needs a typed "yes", see `extraCheck`.
    public func handleEdited(
        _ command: String, unchanged: Bool, check: String?, proposedRisk: RiskLevel? = nil, ui: any ApprovalPrompting
    ) -> EmitAction {
        let risk = classifier.assess(command)
        let decision = decide(risk, .direct)
        let shownAlready = unchanged || risk.level == .safe || proposedRisk.map { risk.level <= $0 } == true
        if check == nil, decision == .autoRun || (decision == .confirm && shownAlready) {
            return .run(command)
        }
        ui.showEdited(command, risk: risk)
        let action = emitChoice(command, risk: risk, decision: decision, check: check, ui: ui)
        ui.settle(action)
        return action
    }

    /// The keys offered for a decision, in menu order.
    static func emitKeys(for decision: ApprovalDecision) -> [KeyChoice] {
        switch decision {
        case .refuse: [.prompt, .copy, .cancel]
        case .confirmTyped: [.edit, .prompt, .copy]
        case .autoRun, .confirm: [.run, .edit, .prompt, .copy, .cancel]
        }
    }

    private func emitChoice(
        _ command: String, risk: RiskAssessment, decision: ApprovalDecision, check: String?, ui: any ApprovalPrompting
    ) -> EmitAction {
        if decision == .autoRun, check == nil { return .run(command) }
        let offered = Self.emitKeys(for: decision)
        if decision == .refuse {
            ui.notice("windfall will not run this command. p puts it in your prompt, c copies it.")
        }
        while true {
            let choice = decision == .confirmTyped
                ? ui.confirmTyped(command, risk: risk, offering: offered)
                : ui.askKey(offering: offered)
            switch choice {
            case .run:
                if decision == .confirmTyped { return .run(command) }
                guard offered.contains(.run) else { continue }
                if let check {
                    ui.notice(check)
                    guard ui.confirmTyped(command, risk: risk) else { return .cancelled }
                }
                return .run(command)
            case .edit:
                guard offered.contains(.edit) else { continue }
                return .edit(command)
            case .prompt:
                return .prompt(command)
            case .copy:
                if ui.copy(command) { return .copied }
                ui.notice("could not copy to the clipboard")
            case .cancel:
                return .cancelled
            }
        }
    }
}
