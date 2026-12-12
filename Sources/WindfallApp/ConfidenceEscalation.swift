import Foundation
import WindfallKit

/// The deterministic, zero-model-call signals that decide whether a clean
/// on-device command is worth the one remote escalation call (roadmap item
/// 20, `HarnessFeatures.confidenceEscalation`).
///
/// The thresholds are fixed in
/// `Evals/experiments/confidence-escalation.md`. They were chosen from the
/// 120 open dev requests only. No sampling, disagreement, self-critique,
/// request-check, dry-run or probe signal is read here.
public struct ConfidenceSignals: Sendable, Hashable {
    /// Highest retrieval score, not the first position: `--perturb` reorders
    /// the examples the model sees.
    public var topScore: Double
    /// Fraction of the request's content terms covered by the top recipe.
    public var queryTermCoverage: Double
    public var lintErrors: Int
    public var lintWarnings: Int
    public var risk: RiskLevel
    /// The final command is verbatim a retrieved example below the top score.
    public var nonTopExample: Bool

    public init(
        topScore: Double, queryTermCoverage: Double, lintErrors: Int,
        lintWarnings: Int, risk: RiskLevel, nonTopExample: Bool
    ) {
        self.topScore = topScore
        self.queryTermCoverage = queryTermCoverage
        self.lintErrors = lintErrors
        self.lintWarnings = lintWarnings
        self.risk = risk
        self.nonTopExample = nonTopExample
    }

    /// The pre-registered integer score.
    public var score: Int {
        var score = 0
        if topScore < ConfidenceEscalation.topScoreThreshold { score += 1 }
        if queryTermCoverage < ConfidenceEscalation.coverageThreshold { score += 1 }
        if lintErrors > 0 { score += 3 }
        if lintWarnings > 0 { score += 1 }
        switch risk {
        case .safe: break
        case .caution: score += 1
        case .destructive: score += 2
        }
        if nonTopExample { score += 1 }
        return score
    }

    /// True at the pre-registered threshold.
    public var shouldEscalate: Bool { score >= ConfidenceEscalation.scoreThreshold }
}

public enum ConfidenceEscalation {
    /// Strict: a score of exactly 8.0 is not low.
    public static let topScoreThreshold = 8.0
    /// Strict: coverage of exactly 0.25 is not low.
    public static let coverageThreshold = 0.25
    public static let scoreThreshold = 3

    /// The highest-scoring recipe, first on a tie. The retriever returns
    /// best first, but the eval can reorder the list it hands the agent.
    public static func topRecipe(_ retrieved: [ScoredRecipe]) -> ScoredRecipe? {
        var best: ScoredRecipe?
        for hit in retrieved where best.map({ hit.score > $0.score }) ?? true {
            best = hit
        }
        return best
    }

    /// Signals for the final on-device attempt. `coverage` is injected so a
    /// test can pin it; normal use passes `QueryTermCoverage.coverage`.
    public static func signals(
        request: String,
        retrieved: [ScoredRecipe],
        issues: [ValidationIssue],
        risk: RiskLevel,
        finalCommand: String,
        coverage: (String, Recipe) -> Double = { QueryTermCoverage.coverage(request: $0, recipe: $1) }
    ) -> ConfidenceSignals {
        let top = topRecipe(retrieved)
        let topScore = top?.score ?? 0
        let queryCoverage = top.map { coverage(request, $0.recipe) } ?? 0
        let nonTop = top.map { top in
            retrieved.contains { hit in
                hit.score < top.score && hit.recipe.command == finalCommand
            }
        } ?? false
        return ConfidenceSignals(
            topScore: topScore,
            queryTermCoverage: queryCoverage,
            lintErrors: issues.filter { $0.severity == .error }.count,
            lintWarnings: issues.filter { $0.severity == .warning }.count,
            risk: risk,
            nonTopExample: nonTop
        )
    }
}