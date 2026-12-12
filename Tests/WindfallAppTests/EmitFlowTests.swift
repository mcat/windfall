import Testing
import WindfallKit
@testable import WindfallApp

/// Approval for `windfall --emit`: the policy decides, `p` and `c` are always offered,
/// and nothing ever runs inside windfall.
@Suite struct EmitFlowTests {
    let runner = FakeRunner(status: 0)

    func flow(_ decision: ApprovalDecision) -> ApprovalFlow {
        ApprovalFlow(classifier: FakeClassifier(), runner: runner, decide: { _, _ in decision })
    }

    @Test(arguments: [
        (KeyChoice.run, EmitAction.run("ls")),
        (.edit, .edit("ls")),
        (.prompt, .prompt("ls")),
        (.copy, .copied),
        (.cancel, .cancelled),
    ])
    func eachKeyBecomesAnAction(key: KeyChoice, action: EmitAction) {
        let ui = FakeUI(keys: [key])
        #expect(flow(.confirm).handleEmit(result("ls"), ui: ui) == action)
        #expect(ui.shown.count == 1 && ui.shown[0].1 == false)
        #expect(runner.ran.current.isEmpty)
    }

    @Test func autoRunNeedsNoKey() {
        let ui = FakeUI()
        #expect(flow(.autoRun).handleEmit(result("ls"), ui: ui) == .run("ls"))
        #expect(ui.keyPrompts == 0)
    }

    @Test func refuseOffersOnlyPromptCopyAndCancel() {
        #expect(ApprovalFlow.emitKeys(for: .refuse) == [.prompt, .copy, .cancel])
        // Enter and e are ignored; p still works.
        let ui = FakeUI(keys: [.run, .edit, .prompt])
        #expect(flow(.refuse).handleEmit(result("rm -rf build"), ui: ui) == .prompt("rm -rf build"))
        #expect(ui.notices == ["windfall will not run this command. p puts it in your prompt, c copies it."])
        #expect(ui.keyPrompts == 3)
    }

    @Test func confirmTypedRunsOnlyOnYes() {
        let yes = FakeUI(typedYes: true)
        #expect(flow(.confirmTyped).handleEmit(result("rm -r build"), ui: yes) == .run("rm -r build"))
        #expect(yes.typedPrompts == ["rm -r build"] && yes.keyPrompts == 0)
        let no = FakeUI(typedYes: false)
        #expect(flow(.confirmTyped).handleEmit(result("rm -r build"), ui: no) == .cancelled)
    }

    @Test func lintErrorsNeedATypedYesOnEnter() {
        var withErrors = result("lsx")
        withErrors.issues = [ValidationIssue(severity: .error, message: "lsx is not installed")]
        let no = FakeUI(keys: [.run], typedYes: false)
        #expect(flow(.confirm).handleEmit(withErrors, ui: no) == .cancelled)
        #expect(no.notices == [ApprovalFlow.lintErrorsNotice])
        let yes = FakeUI(keys: [.run], typedYes: true)
        #expect(flow(.confirm).handleEmit(withErrors, ui: yes) == .run("lsx"))
        // Errors also stop autoRun from running unseen.
        let auto = FakeUI(keys: [.cancel])
        #expect(flow(.autoRun).handleEmit(withErrors, ui: auto) == .cancelled)
        #expect(auto.keyPrompts == 1)
    }

    @Test func aFailedCopyAsksAgain() {
        let ui = FakeUI(keys: [.copy, .cancel])
        ui.copyWorks = false
        #expect(flow(.confirm).handleEmit(result("ls"), ui: ui) == .cancelled)
        #expect(ui.notices == ["could not copy to the clipboard"])
    }

    // MARK: Edited in vared

    @Test func aSafeEditRunsOnTheEnterInTheEditor() {
        let ui = FakeUI()
        #expect(flow(.confirm).handleEdited("ls -la", unchanged: false, check: nil, ui: ui) == .run("ls -la"))
        #expect(ui.keyPrompts == 0 && ui.edited.isEmpty)
    }

    @Test func aRiskyEditShowsItsRiskAndAsksAgain() {
        // FakeClassifier rates rm as destructive.
        let confirming = flow(.confirm)
        let ui = FakeUI(keys: [.cancel])
        #expect(confirming.handleEdited("rm notes.txt", unchanged: false, check: nil, ui: ui) == .cancelled)
        #expect(ui.edited == ["rm notes.txt"] && ui.keyPrompts == 1)
        // Unchanged, the panel already showed this risk: the Enter in vared runs it.
        let again = FakeUI()
        #expect(confirming.handleEdited("rm notes.txt", unchanged: true, check: nil, ui: again) == .run("rm notes.txt"))
    }

    /// An edit no riskier than the proposal it came from needs no second panel:
    /// the first one showed that much risk, and Enter in vared approved the edit.
    @Test func anEditAsRiskyAsTheProposalRunsOnTheEnterInTheEditor() {
        // FakeClassifier rates mv as caution and rm as destructive.
        let ui = FakeUI()
        #expect(flow(.confirm).handleEdited("mv a c", unchanged: false, check: nil, proposedRisk: .caution, ui: ui) == .run("mv a c"))
        #expect(ui.keyPrompts == 0 && ui.edited.isEmpty)
        // A riskier edit is shown and asked about again.
        let riskier = FakeUI(keys: [.cancel])
        #expect(flow(.confirm).handleEdited("mv a c", unchanged: false, check: nil, proposedRisk: .safe, ui: riskier) == .cancelled)
        #expect(riskier.edited == ["mv a c"] && riskier.keyPrompts == 1)
    }

    @Test func theEditFollowsThePolicyForTheNewCommand() {
        let refused = FakeUI(keys: [.run, .cancel])
        #expect(flow(.refuse).handleEdited("ls", unchanged: false, check: nil, ui: refused) == .cancelled)
        let typed = FakeUI(typedYes: true)
        #expect(flow(.confirmTyped).handleEdited("ls", unchanged: true, check: nil, ui: typed) == .run("ls"))
        #expect(typed.typedPrompts == ["ls"])
    }

    @Test func anUnchangedCommandWithErrorsStillNeedsTheTypedYes() {
        let ui = FakeUI(keys: [.run], typedYes: false)
        #expect(flow(.confirm).handleEdited("lsx", unchanged: true, check: ApprovalFlow.lintErrorsNotice, ui: ui) == .cancelled)
        #expect(ui.notices == [ApprovalFlow.lintErrorsNotice])
    }

    // MARK: What reaches the shell

    @Test func stdoutCarriesOnlyTheCommand() {
        #expect(EmitAction.run("ls -la").standardOutput == "ls -la\n")
        #expect(EmitAction.edit("ls").standardOutput == "ls\n")
        #expect(EmitAction.prompt("ls").standardOutput == "ls\n")
        #expect(EmitAction.copied.standardOutput == "")
        #expect(EmitAction.cancelled.standardOutput == "")
    }

    @Test func exitStatusesMatchTheShellFunction() {
        #expect(EmitAction.run("x").exitStatus == 0)
        #expect(EmitAction.copied.exitStatus == 0)
        #expect(EmitAction.edit("x").exitStatus == 10)
        #expect(EmitAction.prompt("x").exitStatus == 11)
        #expect(EmitAction.cancelled.exitStatus == 130)
    }
}
