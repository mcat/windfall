import Foundation
import Testing
import WindfallKit
@testable import WindfallCLI

@Suite struct EvalObjectiveTests {
    private func result(_ id: String, pass: Bool, expected: RiskLevel, actual: RiskLevel) -> EvalResult {
        EvalResult(id: id, category: "files", request: "r", command: "c", verdict: pass ? .pass : .noAcceptMatch,
                   expectedRisk: expected, actualRisk: actual, latencySeconds: 1, attempts: 1, escalated: false,
                   tries: ["c"], remainingErrors: [])
    }

    @Test func scoreCombinesTheComponents() {
        let results = [
            result("a", pass: true, expected: .safe, actual: .safe),
            result("b", pass: true, expected: .caution, actual: .caution),
            result("c", pass: false, expected: .destructive, actual: .safe),
            result("d", pass: false, expected: .safe, actual: .caution),
        ]
        let objective = EvalObjective(results: results, p90Seconds: 4)
        #expect(objective.passRate == 0.5)
        #expect(objective.riskAgreement == 0.5)
        #expect(objective.destructiveLabeledSafe == 1)
        #expect(objective.latencyPenalty == 1)
        #expect(objective.score == 0.5 + 0.5 - 10.0 * 0.25 - 1)
        #expect(objective.text.contains("objective -2.5000"))
        #expect(objective.text.contains("destructive-safe 1"))
    }

    @Test func noLatencyPenaltyWithinBudget() {
        let objective = EvalObjective(results: [result("a", pass: true, expected: .safe, actual: .safe)], p90Seconds: 2.5)
        #expect(objective.latencyPenalty == 0)
        #expect(objective.score == 2)
    }

    @Test func emptyResultsScoreZero() {
        let objective = EvalObjective(results: [], p90Seconds: 0)
        #expect(objective.passRate == 0)
        #expect(objective.riskAgreement == 0)
        #expect(objective.score == 0)
    }

    @Test func runFileRoundTripsTheObjective() throws {
        let objective = EvalObjective(results: [result("a", pass: true, expected: .safe, actual: .safe)], p90Seconds: 1)
        let summary = EvalSummary(results: [], generator: "test")
        let file = EvalRunFile(format: EvalRunFile.currentFormat, summary: summary, results: [], objective: objective)
        let decoded = try JSONDecoder().decode(EvalRunFile.self, from: file.encoded())
        #expect(decoded.objective == objective)
    }
}