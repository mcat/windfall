import Darwin
import Foundation
import WindfallApp
import WindfallKit

/// One proposal on its way to the outcome log (roadmap item 10): made when
/// the request arrives, written once the user has chosen. Exists only while
/// `windfall outcomes on` is in effect, the line is not private and the
/// request has no `--no-history`, so with the log off a proposal costs one
/// `lstat` of the marker.
///
/// Every write is best effort: the log never changes what windfall shows,
/// runs or prints, and a log that cannot be written is skipped quietly.
/// `windfall outcomes status` says why. A log turned off while the proposal
/// was open gets nothing (`OutcomeLog.append` checks the marker again).
struct OutcomeDraft: Sendable {
    let log: OutcomeLog
    let id: String
    let mode: OutcomeRecord.Mode
    /// When the request was made: the record's time and the start of the re-ask window.
    let requestedAt: Date
    let started: ContinuousClock.Instant
    /// windfall's parent: the shell the request came from, for the re-ask rule.
    let shell: Int32

    /// A draft for a request made now in `mode`, or nil when the log is off,
    /// the zsh integration marked the line private or `options` say
    /// `--no-history`. The integration may name the id, so it can report the
    /// exit status of a command it runs; with no draft there is no record
    /// for that report to change. `environment` names the windfall home and
    /// holds that id.
    static func start(_ mode: OutcomeRecord.Mode, options: GlobalOptions, environment: [String: String]) -> OutcomeDraft? {
        if options.noHistory { return nil }
        let shell = OutcomeLog.shellID(environment: environment)
        if shell == .privateLine { return nil }
        let log = OutcomeLog(environment: environment)
        guard log.isOn else { return nil }
        let id: String
        if case .given(let given) = shell { id = given } else { id = OutcomeLog.newID() }
        return OutcomeDraft(log: log, id: id, mode: mode, requestedAt: Date(), started: .now, shell: getppid())
    }

    /// Writes a proposal the user answered. `source` says which model wrote it.
    func record(
        _ result: AgentResult, request: String, source: OutcomeRecord.Source, decision: OutcomeRecord.Decision,
        edited: String? = nil, ranAsProposed: Bool? = nil, exitStatus: Int32? = nil
    ) {
        let record = OutcomeRecord(
            id: id, time: OutcomeLog.minute(requestedAt), mode: mode, request: request,
            command: result.isCommand ? result.proposal.command : nil, source: source, attempts: result.attempts, risk: result.risk.level,
            lintErrors: result.issues.filter { $0.severity == .error }.count, decision: decision, edited: edited,
            ranAsProposed: ranAsProposed, exitStatus: exitStatus, latencyMs: Self.milliseconds(result.latency), shell: shell
        )
        _ = try? log.append(record, requestedAt: requestedAt)
    }

    /// Writes a request that ended without a command to answer: `.none` or `.error`.
    func recordFailure(request: String, decision: OutcomeRecord.Decision, result: AgentResult? = nil, source: OutcomeRecord.Source? = nil) {
        let record = OutcomeRecord(
            id: id, time: OutcomeLog.minute(requestedAt), mode: mode, request: request,
            source: source, attempts: result?.attempts, risk: result?.risk.level, decision: decision,
            latencyMs: Self.milliseconds(ContinuousClock.now - started), shell: shell
        )
        _ = try? log.append(record, requestedAt: requestedAt)
    }

    /// Writes what `ApprovalFlow.handle` did with a proposal (`windfall "request"` and Ctrl-G).
    func record(_ result: AgentResult, request: String, source: OutcomeRecord.Source, outcome: ApprovalOutcome) {
        let answer = Self.answer(outcome, proposed: result.proposal.command)
        record(result, request: request, source: source, decision: answer.decision, edited: answer.edited,
               ranAsProposed: answer.ranAsProposed, exitStatus: answer.exitStatus)
    }

    /// Writes what `ApprovalFlow.handleEmit` chose in the `wf` panel.
    func record(_ result: AgentResult, request: String, source: OutcomeRecord.Source, action: EmitAction) {
        record(result, request: request, source: source, decision: Self.decision(action))
    }

    // MARK: - Mappings

    /// The record's mode for a `ProposeCommand` mode.
    static func mode(_ mode: ProposeCommand.Mode) -> OutcomeRecord.Mode {
        switch mode {
        case .direct: .direct
        case .widget: .widget
        case .emit: .panel
        }
    }

    /// The decision behind an action of the `wf` panel. windfall knows no
    /// exit status here: the shell runs the command and reports it.
    static func decision(_ action: EmitAction) -> OutcomeRecord.Decision {
        switch action {
        case .run: .run
        case .edit: .edit
        case .prompt: .prompt
        case .copied: .copy
        case .cancelled: .cancel
        case .declined: .none
        }
    }

    /// What an `ApprovalOutcome` says about the proposal `proposed`: an edit
    /// shows as a command that differs from it, and a run carries its status.
    static func answer(_ outcome: ApprovalOutcome, proposed: String) -> (
        decision: OutcomeRecord.Decision, edited: String?, ranAsProposed: Bool?, exitStatus: Int32?
    ) {
        switch outcome {
        case .ran(let command, let status):
            let same = command == proposed
            return (same ? .run : .edit, same ? nil : command, same, status)
        case .emitted(let command):
            return (.prompt, command == proposed ? nil : command, nil, nil)
        case .copied(let command):
            return (.copy, command == proposed ? nil : command, nil, nil)
        case .cancelled:
            return (.cancel, nil, nil, nil)
        case .refused:
            return (.refused, nil, nil, nil)
        case .declined:
            return (.none, nil, nil, nil)
        }
    }

    /// Which model wrote `result`, given the escalation policy it ran under:
    /// a remote answer is `remote` when the remote was asked first, else
    /// `escalated`.
    static func source(_ result: AgentResult, escalation: EscalationPolicy) -> OutcomeRecord.Source {
        if result.escalated { return escalation == .always ? .remote : .escalated }
        switch result.proposal.source {
        case .onDevice: return .onDevice
        case .remote: return escalation == .always ? .remote : .escalated
        case .recipe: return .recipe
        }
    }

    static func milliseconds(_ duration: Duration) -> Int {
        let seconds = duration.components.seconds
        let ms = seconds.multipliedReportingOverflow(by: 1000)
        guard !ms.overflow else { return Int.max }
        return max(0, Int(clamping: ms.partialValue + duration.components.attoseconds / 1_000_000_000_000_000))
    }
}

/// `windfall --emit --edited` with an id from the zsh integration: records
/// the second look at a command the user edited in `vared`.
enum EditedOutcome {
    /// Updates the record the shell named with the choice made after the
    /// edit. `unchanged` says the user pressed Enter on the same text.
    /// Under `--no-history` nothing changes; an id with no record (a request
    /// made with `--no-history`) gets none.
    static func record(_ action: EmitAction, command: String, unchanged: Bool, options: GlobalOptions,
                       environment: [String: String]) {
        guard !options.noHistory, case .given(let id) = OutcomeLog.shellID(environment: environment) else { return }
        let log = OutcomeLog(environment: environment)
        guard log.isOn else { return }
        _ = try? log.update(id: id) { record in
            apply(action, command: command, unchanged: unchanged, to: &record)
        }
    }

    /// The change itself: a changed command becomes `edited`; the decision is
    /// the final choice, `edit` for a run or another round in the editor once
    /// the command differs from the proposal, `run` while it does not.
    static func apply(_ action: EmitAction, command: String, unchanged: Bool, to record: inout OutcomeRecord) {
        if !unchanged { record.edited = command }
        let changed = record.edited != nil
        switch action {
        case .run: record.decision = changed ? .edit : .run
        case .edit: record.decision = .edit
        case .prompt: record.decision = .prompt
        case .copied: record.decision = .copy
        case .cancelled: record.decision = .cancel
        case .declined: record.decision = .none
        }
    }
}
