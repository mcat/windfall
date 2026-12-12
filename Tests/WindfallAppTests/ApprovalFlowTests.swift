import Testing
import WindfallKit
@testable import WindfallApp

@Suite struct ApprovalFlowTests {
    let runner = FakeRunner(status: 0)
    let history = FakeHistory()

    func flow(_ decision: ApprovalDecision, runner: FakeRunner? = nil) -> ApprovalFlow {
        ApprovalFlow(classifier: FakeClassifier(), runner: runner ?? self.runner, history: history, decide: { _, _ in decision })
    }

    func handle(_ flow: ApprovalFlow, _ command: String = "ls", mode: InvocationMode = .direct, ui: FakeUI) -> ApprovalOutcome {
        flow.handle(result(command), request: "list", context: sampleContext(), mode: mode, ui: ui)
    }

    @Test func policyRequiresTypedYesForDestructive() {
        for mode in [InvocationMode.direct, .widget] {
            #expect(ApprovalPolicy.decide(RiskAssessment(level: .safe), mode: mode) == .confirm)
            #expect(ApprovalPolicy.decide(RiskAssessment(level: .caution), mode: mode) == .confirm)
            #expect(ApprovalPolicy.decide(RiskAssessment(level: .destructive), mode: mode) == .confirmTyped)
        }
    }

    @Test func defaultPolicyGuardsDestructiveAcrossDirectAndWidget() {
        let classifier = FakeClassifier()
        let defaultFlow = ApprovalFlow(classifier: classifier, runner: runner, history: history)
        let destructive = result("rm -rf ~/project", risk: RiskAssessment(level: .destructive, reasons: ["deletes"]))

        let directDenied = FakeUI(keys: [.run], typedYes: false)
        #expect(defaultFlow.handle(destructive, request: "wipe", context: sampleContext(), mode: .direct, ui: directDenied) == .cancelled)
        #expect(directDenied.typedPrompts == ["rm -rf ~/project"])
        #expect(directDenied.keyPrompts == 0)
        #expect(runner.ran.current.isEmpty)

        let directAllowed = FakeUI(typedYes: true)
        #expect(defaultFlow.handle(destructive, request: "wipe", context: sampleContext(), mode: .direct, ui: directAllowed)
            == .ran(command: "rm -rf ~/project", status: 0))
        #expect(history.recorded.current.isEmpty)

        let widgetDenied = FakeUI(typedYes: false)
        #expect(defaultFlow.handle(destructive, request: "wipe", context: sampleContext(), mode: .widget, ui: widgetDenied) == .cancelled)
        #expect(widgetDenied.typedPrompts == ["rm -rf ~/project"])

        let widgetAllowed = FakeUI(typedYes: true)
        #expect(defaultFlow.handle(destructive, request: "wipe", context: sampleContext(), mode: .widget, ui: widgetAllowed)
            == .emitted("rm -rf ~/project"))

        let safe = result("ls", risk: RiskAssessment(level: .safe))
        #expect(defaultFlow.handle(safe, request: "list", context: sampleContext(), mode: .direct, ui: FakeUI(keys: [.run]))
            == .ran(command: "ls", status: 0))
    }

    @Test func autoRunRunsWithoutAskingAndIsNotRecorded() {
        let ui = FakeUI()
        let out = handle(flow(.autoRun), ui: ui)
        #expect(out == .ran(command: "ls", status: 0))
        #expect(ui.keyPrompts == 0)
        #expect(runner.ran.current == ["ls"])
        #expect(history.recorded.current.isEmpty)
    }

    @Test func confirmRunRecordsSuccess() {
        let ui = FakeUI(keys: [.run])
        let out = handle(flow(.confirm), ui: ui)
        #expect(out == .ran(command: "ls", status: 0))
        #expect(history.recorded.current == ["ls"])
    }

    @Test func destructiveRunIsNotRecorded() {
        let ui = FakeUI(keys: [.run])
        let wipe = result("rm -rf ~/project", risk: RiskAssessment(level: .destructive, reasons: ["deletes"]))
        let out = flow(.confirm).handle(wipe, request: "clean up my project folder", context: sampleContext(), mode: .direct, ui: ui)
        #expect(out == .ran(command: "rm -rf ~/project", status: 0))
        #expect(history.recorded.current.isEmpty)
    }

    @Test func lintErrorsNeedATypedYes() {
        var broken = result("wc -l <a.txt>")
        broken.issues = [ValidationIssue(severity: .error, message: "zsh can't parse this")]
        let refused = FakeUI(keys: [.run], typedYes: false)
        #expect(flow(.confirm).handle(broken, request: "count", context: sampleContext(), mode: .direct, ui: refused) == .cancelled)
        #expect(refused.typedPrompts == ["wc -l <a.txt>"])
        #expect(runner.ran.current.isEmpty)

        let accepted = FakeUI(keys: [.run], typedYes: true)
        #expect(flow(.confirm).handle(broken, request: "count", context: sampleContext(), mode: .direct, ui: accepted)
            == .ran(command: "wc -l <a.txt>", status: 0))
    }

    @Test func lintErrorsBlockAutoRun() {
        var broken = result("wc -l <a.txt>")
        broken.issues = [ValidationIssue(severity: .error, message: "zsh can't parse this")]
        let ui = FakeUI(keys: [.cancel])
        #expect(flow(.autoRun).handle(broken, request: "count", context: sampleContext(), mode: .direct, ui: ui) == .cancelled)
        #expect(ui.keyPrompts == 1)
        #expect(runner.ran.current.isEmpty)
    }

    @Test func widgetWarnsAboutLintErrors() {
        var broken = result("wc -l <a.txt>")
        broken.issues = [ValidationIssue(severity: .error, message: "zsh can't parse this")]
        let ui = FakeUI()
        #expect(flow(.confirm).handle(broken, request: "count", context: sampleContext(), mode: .widget, ui: ui) == .emitted("wc -l <a.txt>"))
        #expect(ui.notices.contains(where: { $0.contains("errors") }))
    }

    @Test func failedRunIsNotRecorded() {
        let failing = FakeRunner(status: 2)
        let out = handle(flow(.confirm, runner: failing), ui: FakeUI(keys: [.run]))
        #expect(out == .ran(command: "ls", status: 2))
        #expect(out.exitStatus == 2)
        #expect(history.recorded.current.isEmpty)
    }

    @Test func cancelRunsNothing() {
        let out = handle(flow(.confirm), ui: FakeUI(keys: [.cancel]))
        #expect(out == .cancelled)
        #expect(runner.ran.current.isEmpty)
    }

    @Test func copyDoesNotRun() {
        let out = handle(flow(.confirm), ui: FakeUI(keys: [.copy]))
        #expect(out == .copied("ls"))
        #expect(runner.ran.current.isEmpty)
    }

    @Test func failedCopyAsksAgain() {
        let ui = FakeUI(keys: [.copy, .cancel])
        ui.copyWorks = false
        #expect(handle(flow(.confirm), ui: ui) == .cancelled)
        #expect(ui.keyPrompts == 2)
        #expect(!ui.notices.isEmpty)
    }

    @Test func editReassessesAndRunsEditedCommand() {
        let ui = FakeUI(keys: [.edit, .run], edits: ["ls -la"])
        let out = handle(flow(.confirm), ui: ui)
        #expect(out == .ran(command: "ls -la", status: 0))
        #expect(ui.edited == ["ls -la"])
        #expect(history.recorded.current == ["ls -la"])
    }

    @Test func editedAutoRunStillAsks() {
        let ui = FakeUI(keys: [.edit, .cancel], edits: ["ls -la"])
        let decisions = Recorder<[RiskLevel]>([])
        let f = ApprovalFlow(classifier: FakeClassifier(), runner: runner, decide: { risk, _ in
            decisions.with { $0.append(risk.level) }
            return decisions.current.count == 1 ? .confirm : .autoRun
        })
        #expect(handle(f, ui: ui) == .cancelled)
        #expect(runner.ran.current.isEmpty)
    }

    @Test func editIntoRefusedCommandIsRefused() {
        let ui = FakeUI(keys: [.edit], edits: ["rm -rf /"])
        let f = ApprovalFlow(classifier: FakeClassifier(), runner: runner, decide: { risk, _ in
            risk.level == .destructive ? .refuse : .confirm
        })
        #expect(handle(f, ui: ui) == .refused("rm -rf /"))
        #expect(runner.ran.current.isEmpty)
    }

    @Test func emptyEditKeepsCommand() {
        let ui = FakeUI(keys: [.edit, .run], edits: ["ls"])
        #expect(handle(flow(.confirm), ui: ui) == .ran(command: "ls", status: 0))
        #expect(ui.edited.isEmpty)
    }

    @Test func confirmTypedRunsOnlyOnYes() {
        let yes = FakeUI(typedYes: true)
        #expect(handle(flow(.confirmTyped), "rm x", ui: yes) == .ran(command: "rm x", status: 0))
        #expect(yes.typedPrompts == ["rm x"])

        let no = FakeUI(typedYes: false)
        #expect(handle(flow(.confirmTyped), "rm y", ui: no) == .cancelled)
        #expect(runner.ran.current == ["rm x"])
    }

    @Test func refuseNeverRuns() {
        let ui = FakeUI(keys: [.run])
        #expect(handle(flow(.refuse), ui: ui) == .refused("ls"))
        #expect(ui.keyPrompts == 0)
        #expect(runner.ran.current.isEmpty)
    }

    @Test func widgetConfirmEmitsWithoutRunning() {
        let ui = FakeUI(keys: [.run])
        for decision in [ApprovalDecision.confirm, .autoRun] {
            #expect(handle(flow(decision), mode: .widget, ui: ui) == .emitted("ls"))
        }
        #expect(ui.keyPrompts == 0)
        #expect(ui.shown.allSatisfy { $0.1 })
        #expect(runner.ran.current.isEmpty)
    }

    @Test func widgetConfirmTypedAsksFirst() {
        #expect(handle(flow(.confirmTyped), mode: .widget, ui: FakeUI(typedYes: true)) == .emitted("ls"))
        #expect(handle(flow(.confirmTyped), mode: .widget, ui: FakeUI(typedYes: false)) == .cancelled)
        #expect(runner.ran.current.isEmpty)
    }

    @Test func widgetRefuseEmitsNothing() {
        let ui = FakeUI()
        let out = handle(flow(.refuse), mode: .widget, ui: ui)
        #expect(out == .refused("ls"))
        #expect(out.exitStatus != 0)
        #expect(!ui.notices.isEmpty)
    }
}
