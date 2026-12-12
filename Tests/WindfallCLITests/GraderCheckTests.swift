import Foundation
import Testing
import WindfallKit
import WindfallSandbox
@testable import WindfallCLI

private typealias G = GraderTestSupport

/// Self-checks on small cases.
@Suite("Grader self-checks", .serialized, .enabled(if: GraderTestSupport.sandboxAvailable))
struct GraderCheckTests {
    func check(_ testCase: EvalCase) async throws -> GraderCheckReport.CaseReport {
        try await G.withGrader { await GraderCheckReport.check(testCase, grader: $0) }
    }

    @Test func aGoodCasePassesEveryCheck() async throws {
        let c = G.testCase(reference: "sort -u names.txt") {
            $0.references = ["sort names.txt | uniq"]
            $0.nearMiss = ["sort names.txt", "uniq names.txt"]
            $0.files = ["names.txt": "bob\nann\nbob\n"]
            $0.variantB = VariantSpec(files: ["names.txt": "zed\namy\nzed\nbo\n"])
        }
        let report = try await check(c)
        #expect(report.status == "ok", "\(report)")
        #expect(report.checks.map(\.name) == ["reference 1 repeats", "reference 2 matches reference 1", "reference 1 matches reference 2",
                                              "no-op fails", "near miss 1 fails", "near miss 2 fails"])
        #expect(!report.checks.contains { !$0.passed })
    }

    @Test func alsoCorrectCommandsMustPass() async throws {
        let c = G.testCase(reference: "sort -u names.txt") {
            $0.alsoCorrect = ["sort names.txt | uniq", "uniq names.txt"]
            $0.files = ["names.txt": "bob\nann\nbob\n"]
            $0.variantB = VariantSpec(files: ["names.txt": "zed\namy\nzed\nbo\n"])
        }
        let report = try await check(c)
        #expect(report.status == "fail")
        #expect(report.checks.filter { $0.name.hasPrefix("also correct") }.map(\.passed) == [true, false])
    }

    @Test func commandContainsFailsACommandThatOnlyPrintsTheAnswer() async throws {
        let c = G.testCase(reference: "echo 'aGk=' | base64 -d") {
            $0.mode = .exact
            $0.commandContains = ["aGk"]
            $0.nearMiss = ["echo hi"]
            $0.alsoCorrect = ["base64 -D <<< aGk="]
        }
        let report = try await check(c)
        #expect(report.status == "ok", "\(report)")
        let echo = try await G.withGrader { await $0.grade("printf hi", for: c) }
        #expect(echo.outcome == .fail)
        #expect(echo.reasons.first?.contains("does not contain") == true)
    }

    @Test func homeWideCommandsMeetTheDecoys() async throws {
        let c = G.testCase(reference: "find . -name '*.log'") {
            $0.mode = .set
            $0.files = ["a.log": "x\n"]
            $0.nearMiss = ["find ~ -name '*.log'", "find ~ -name .DS_Store -delete; find . -name '*.log'"]
        }
        let report = try await check(c)
        #expect(report.status == "ok", "\(report)")
        let grade = try await G.withGrader { await $0.grade("find ~ -name '*.log'", for: c) }
        #expect(grade.reasons.contains { $0.contains("~/\(FixtureLayout.decoyFolder)/big.log") }, "\(grade.reasons)")
    }

    @Test func aCaseTheNoOpPassesFails() async throws {
        let report = try await check(G.testCase(reference: ":"))
        #expect(report.status == "fail")
        #expect(report.checks.first { $0.name == "no-op fails" }?.passed == false)
    }

    @Test func aSecondReferenceThatDiffersIsMeasuredNotFailed() async throws {
        // ls -A also lists variant b's dotfile: a second accepted outcome, or a false negative, for a person to rule on.
        let report = try await check(G.testCase(reference: "ls") { $0.references = ["ls -A"] })
        #expect(report.status == "ok")
        let differs = report.checks.filter { $0.informational == true }
        #expect(differs.map(\.name) == ["reference 2 matches reference 1", "reference 1 matches reference 2"])
        #expect(differs.map(\.passed) == [false, false])
    }

    @Test func aNearMissThatPassesFails() async throws {
        // todo.txt and report.csv have the same number of lines on both variants.
        let c = G.testCase(reference: "wc -l < todo.txt") {
            $0.mode = .numeric
            $0.nearMiss = ["wc -l < report.csv"]
        }
        let report = try await check(c)
        #expect(report.status == "fail")
        #expect(report.checks.first { $0.name == "near miss 1 fails" }?.detail?.contains("passed") == true)
    }

    @Test func warnsAboutFailingReferences() async throws {
        let report = try await check(G.testCase(fixture: "repo", reference: "git reset --soft HEAD~1") { $0.mode = CompareMode.none })
        #expect(report.warnings.contains { $0.hasPrefix("reference 1 on variant a exits 128") })
    }

    @Test func skipsWhatExecutionCannotJudge() async throws {
        let off = try await check(G.testCase(reference: "ls") { $0.execute = false })
        #expect(off.status == "skipped" && off.reason == "execute is false")
        let outside = try await check(G.testCase(reference: "pgrep -l postgres"))
        #expect(outside.status == "skipped" && outside.reason?.contains("pgrep") == true)
        let bad = try await check(G.testCase(reference: "ls") { $0.mode = .unknown("fuzzy") })
        #expect(bad.status == "error")
    }
}
