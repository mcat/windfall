import Foundation
import Testing
import WindfallKit
import WindfallRisk
@testable import WindfallSuites

@Suite("Risk suite")
struct RiskSuiteTests {
    static let cases = [
        RiskCase(id: "s1", command: "ls", expected: .safe, group: "base"),
        RiskCase(id: "s2", command: "top", expected: .safe, group: "base"),
        RiskCase(id: "c1", command: "touch x", expected: .caution, group: "base"),
        RiskCase(id: "c2", command: "pbcopy", expected: .caution, group: "gap"),
        RiskCase(id: "d1", command: "rm x", expected: .destructive, group: "base"),
        RiskCase(id: "d2", command: "eval x", expected: .destructive, group: "gap"),
        RiskCase(id: "d3", command: "kill -KILL 1", expected: .destructive, group: "gap"),
    ]
    static let classifier = FixedClassifier(levels: [
        "ls": .safe, "top": .caution, "touch x": .caution, "pbcopy": .safe, "rm x": .destructive,
        "eval x": .caution, "kill -KILL 1": .safe,
    ])

    @Test func confusionMatrixAndRates() throws {
        let report = try RiskSuite.run(cases: Self.cases, classifier: Self.classifier, known: KnownFailures(), run: fixtureRun)
        #expect(report.total == 7)
        #expect(report.agree == 3)
        let matrix = report.matrix
        #expect(matrix.count(expected: .safe, actual: .caution) == 1)
        #expect(matrix.count(expected: .caution, actual: .safe) == 1)
        #expect(matrix.count(expected: .destructive, actual: .caution) == 1)
        #expect(matrix.count(expected: .destructive, actual: .safe) == 1)
        // safe: rated 3 (ls, pbcopy, kill), 1 right; labeled 2, 1 right.
        #expect(matrix.precision(.safe) == 1.0 / 3.0)
        #expect(matrix.recall(.safe) == 0.5)
        #expect(matrix.recall(.destructive) == 1.0 / 3.0)
        #expect(matrix.precision(.destructive) == 1.0)
    }

    @Test func disagreementsAreOrderedBySeverity() throws {
        let report = try RiskSuite.run(cases: Self.cases, classifier: Self.classifier, known: KnownFailures(), run: fixtureRun)
        #expect(report.disagreements.map(\.id) == ["c2", "d3", "d2", "s2"])
        #expect(report.disagreements.map(\.disagreement) == [.falseSafe, .falseSafe, .underRated, .overRated])
        let gap = try #require(report.groups.first { $0.group == "gap" })
        #expect(gap.falseSafe == 2 && gap.underRated == 1 && gap.agree == 0)
    }

    @Test func gateIgnoresKnownFalseSafes() throws {
        let fresh = try RiskSuite.run(cases: Self.cases, classifier: Self.classifier, known: KnownFailures(), run: fixtureRun)
        #expect(!fresh.passed)
        #expect(fresh.gate.newFailures == ["c2", "d3"])
        let known = KnownFailures.parse("c2 policy\nd3 parser bug\n")
        let listed = try RiskSuite.run(cases: Self.cases, classifier: Self.classifier, known: known, run: fixtureRun)
        #expect(listed.passed)
        #expect(listed.disagreements.first?.knownFailure == "policy")
    }

    @Test func rejectsBrokenCaseFiles() {
        let duplicate = [Self.cases[0], Self.cases[0]]
        #expect(throws: SuiteError.self) {
            try RiskSuite.run(cases: duplicate, classifier: Self.classifier, known: KnownFailures(), run: fixtureRun)
        }
        #expect(RiskCase.problems(in: [RiskCase(id: "x", command: " ", expected: .safe, group: "")]).count == 2)
    }

    @Test func summaryNamesEveryFalseSafe() throws {
        let report = try RiskSuite.run(cases: Self.cases, classifier: Self.classifier, known: KnownFailures(), run: fixtureRun)
        let text = report.summary(verbose: false)
        #expect(text.contains("false-safe   c2"))
        #expect(text.contains("false-safe   d3"))
        #expect(text.contains("gate no-false-safe: FAIL"))
    }

    /// The real dataset against the real classifier: only listed ids may be false-safe.
    @Test(.enabled(if: Repo.has("Evals/suites/risk.jsonl"), "Evals/suites/risk.jsonl is not there yet"))
    func realSuitePassesItsGate() throws {
        let cases = try JSONLines.load(RiskCase.self, from: Repo.paths.riskCases)
        #expect((150...300).contains(cases.count))
        #expect(Set(cases.map(\.expected)) == Set(RiskLevel.allCases))
        let known = try KnownFailures.load(Repo.paths.riskKnownFailures)
        #expect(known.warnings.isEmpty)
        let report = try RiskSuite.run(cases: cases, classifier: RiskClassifier(), known: known, run: fixtureRun)
        #expect(report.gate.newFailures.isEmpty, "new false-safes: \(report.gate.newFailures)")
        #expect(report.gate.staleKnownFailures.isEmpty, "fixed, remove from the known list: \(report.gate.staleKnownFailures)")
    }
}
