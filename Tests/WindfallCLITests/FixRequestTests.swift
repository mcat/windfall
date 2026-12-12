import Testing
import WindfallKit
@testable import WindfallApp
@testable import WindfallCLI

@Suite struct FixRequestTests {
    func result(_ command: String, risk: RiskAssessment = RiskAssessment(level: .safe), issues: [ValidationIssue] = []) -> AgentResult {
        AgentResult(proposal: Proposal(command: command, explanation: "", source: .onDevice), risk: risk, issues: issues, attempts: 1, escalated: false)
    }

    @Test func theRequestNamesTheCommandAndItsStatus() {
        #expect(FixRequest.request(command: "git pussh", status: 1) == "fix this command, which failed with exit 1: git pussh")
    }

    @Test func theExcerptKeepsTheEnd() throws {
        let output = (1...200).map { "line \($0)" }.joined(separator: "\n")
        let excerpt = try #require(FixRequest.excerpt(output))
        #expect(excerpt.hasPrefix("line 1\n"))
        #expect(excerpt.hasSuffix("line 200"))
        #expect(!excerpt.contains("line 100\n"))
        #expect(FixRequest.excerpt(nil) == nil)
        #expect(FixRequest.excerpt("  \n") == nil)
    }

    @Test func theSameCommandIsNoFix() {
        #expect(FixRequest.isSame("git  push origin", as: "git push origin"))
        #expect(!FixRequest.isSame("git push origin", as: "git pussh origin"))
        #expect(FixRequest.isSame("grep -rn 'TODO' scr", as: "grep -rn TODO scr"))
    }

    @Test(arguments: [
        ("git pussh origin main", "git push origin main", "pussh → push"),
        ("mkdir a/b/c", "mkdir -p a/b/c", "added -p"),
        ("ls --color=auto -la", "ls -la", "dropped --color=auto"),
        ("du --max-depth=1 -h .", "du -d 1 -h .", "--max-depth=1 → -d 1"),
        ("lsx_missing", "echo FIXED_IT", "new command, was lsx_missing"),
        ("a b c d", "x y z d", "new command, was a b c d"),
        ("ls", "ls", "same command"),
        ("grep -rn TODO scr", "grep -rn 'TODO' .", "scr → ."),
    ])
    func summariesSayWhatChanged(old: String, new: String, summary: String) {
        #expect(CommandDiff.summary(from: old, to: new) == summary)
    }

    @Test func theNoteAddsRiskAndIssuesAndFits() {
        let safe = FixRequest.note(failed: "git pussh", status: 1, result: result("git push"), width: 0)
        #expect(safe == "fix for exit 1: pussh → push")
        let risky = FixRequest.note(
            failed: "mv a", status: 64,
            result: result("mv a b", risk: RiskAssessment(level: .caution, reasons: ["moves files"]),
                           issues: [ValidationIssue(severity: .warning, message: "b may exist")]),
            width: 0)
        #expect(risky == "fix for exit 64: added b. caution: moves files\nwarning: b may exist")
        let cut = FixRequest.note(failed: "git pussh", status: 1, result: result("git push"), width: 20)
        #expect(cut == "fix for exit 1: pu…")
    }
}
