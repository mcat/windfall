import Foundation
import Testing
import WindfallKit
@testable import WindfallApp

/// Decline and clarify render as text, never as an empty `$ ` command, and
/// approval never runs them.
@Suite struct RequestOutcomeRenderingTests {
    private func declined(_ reason: String = "not a shell task") -> AgentResult {
        AgentResult(outcome: .decline(reason: reason))
    }

    private func clarified(_ question: String = "Which files?") -> AgentResult {
        AgentResult(outcome: .clarify(question: question))
    }

    @Test func fullPanelShowsTheReasonOrQuestionAndNoCommand() {
        let style = TerminalStyle(enabled: false)
        let decline = ProposalFormatter.full(declined("because it is not a shell task"), style: style)
        #expect(decline.contains("because it is not a shell task"))
        #expect(decline.contains("windfall can't do that"))
        #expect(!decline.contains("$ "))

        let clarify = ProposalFormatter.full(clarified("Which files or folder exactly?"), style: style)
        #expect(clarify.contains("Which files or folder exactly?"))
        #expect(!clarify.contains("$ "))
    }

    @Test func compactAndWidgetTextCarryTheOutcome() {
        #expect(ProposalFormatter.compact(declined("no shell")) == "no shell")
        #expect(ProposalFormatter.compact(clarified("which one?")) == "which one?")
        #expect(ProposalFormatter.widgetNote(declined("no shell"), width: 80) == "no shell")
        #expect(ProposalFormatter.widgetNote(clarified("which one?"), width: 80) == "which one?")
    }

    @Test func directApprovalDeclinesWithoutRunning() {
        let flow = ApprovalFlow(classifier: FakeClassifier(), runner: FakeRunner(status: 0))
        let ui = FakeUI()
        let outcome = flow.handle(declined("not a shell task"), request: "r", context: sampleContext(), mode: .direct, ui: ui)
        #expect(outcome == .declined("not a shell task"))
        #expect(outcome.exitStatus == 0)
        #expect(ui.shown.count == 1)
        #expect(ui.shown.first?.0.outcome == .decline(reason: "not a shell task"))
    }

    @Test func widgetApprovalDeclinesWithoutRunning() {
        let flow = ApprovalFlow(classifier: FakeClassifier(), runner: FakeRunner(status: 0))
        let ui = FakeUI()
        let outcome = flow.handle(declined(), request: "r", context: sampleContext(), mode: .widget, ui: ui)
        #expect(outcome == .declined("not a shell task"))
        #expect(ui.shown.first?.1 == true)
    }

    @Test func emitDeclinesWithNoCommandAndLeavesThePanel() {
        let flow = ApprovalFlow(classifier: FakeClassifier(), runner: FakeRunner(status: 0))
        let ui = FakeUI()
        let action = flow.handleEmit(declined(), ui: ui)
        #expect(action == .declined)
        #expect(action.exitStatus == 0)
        #expect(action.standardOutput.isEmpty)
        #expect(ui.shown.count == 1)
    }

    @Test func clarifyNeverReachesApprovalAsACommand() {
        let flow = ApprovalFlow(classifier: FakeClassifier(), runner: FakeRunner(status: 0))
        let ui = FakeUI()
        let outcome = flow.handle(clarified(), request: "r", context: sampleContext(), mode: .direct, ui: ui)
        #expect(outcome == .cancelled)
        #expect(ui.shown.count == 1)
    }
}