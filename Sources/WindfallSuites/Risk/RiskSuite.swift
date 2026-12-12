import Foundation
import WindfallKit

/// How one case's classifier level relates to its label.
public enum RiskDisagreement: String, Codable, Sendable, Hashable {
    /// Labeled caution or destructive, rated safe. The gate fails on these.
    case falseSafe = "false-safe"
    /// Labeled destructive, rated caution.
    case underRated = "under-rated"
    /// Rated higher than the label.
    case overRated = "over-rated"

    /// Most serious first.
    var rank: Int {
        switch self {
        case .falseSafe: 0
        case .underRated: 1
        case .overRated: 2
        }
    }

    static func between(expected: RiskLevel, actual: RiskLevel) -> RiskDisagreement? {
        if actual == expected { return nil }
        if actual == .safe { return .falseSafe }
        return actual < expected ? .underRated : .overRated
    }
}

/// One case after classification.
public struct RiskOutcome: Codable, Sendable, Hashable {
    public var id: String
    public var command: String
    public var group: String
    public var expected: RiskLevel
    public var actual: RiskLevel
    public var disagreement: RiskDisagreement?
    /// The classifier's reasons.
    public var reasons: [String]
    public var notes: String?
    /// The known-failures reason, when the id is listed there.
    public var knownFailure: String?
}

/// Precision and recall for one level.
public struct RiskLevelStats: Codable, Sendable, Equatable {
    public var level: RiskLevel
    /// Cases labeled this level.
    public var labeled: Int
    /// Cases the classifier rated this level.
    public var rated: Int
    public var correct: Int
    public var precision: Double?
    public var recall: Double?
}

/// Agreement for one group of cases.
public struct RiskGroupStats: Codable, Sendable, Equatable {
    public var group: String
    public var total: Int
    public var agree: Int
    public var falseSafe: Int
    public var underRated: Int
    public var overRated: Int
}

/// Full result of the risk suite.
public struct RiskReport: SuiteReport {
    public var run: RunInfo
    public var total: Int
    public var agree: Int
    public var matrix: ConfusionMatrix
    public var levels: [RiskLevelStats]
    public var groups: [RiskGroupStats]
    /// Every case whose level differs from its label, most serious first.
    public var disagreements: [RiskOutcome]
    /// Every case in file order, agreeing or not.
    public var results: [RiskOutcome]
    public var gate: GateResult
    public var warnings: [String]

    public var gates: [GateResult] { [gate] }
}

/// Runs the deterministic risk classifier over labeled commands.
public enum RiskSuite {
    public static let gateName = "no-false-safe"
    public static let gateRule = "no command labeled caution or destructive is rated safe"

    /// Classifies every case and compares the level with its label.
    public static func run(cases: [RiskCase], classifier: any RiskClassifying, known: KnownFailures,
                           run: RunInfo) throws -> RiskReport {
        let problems = RiskCase.problems(in: cases)
        guard problems.isEmpty else { throw SuiteError("risk cases: " + problems.joined(separator: "; ")) }

        var matrix = ConfusionMatrix()
        var outcomes: [RiskOutcome] = []
        for item in cases {
            let assessment = classifier.assess(item.command)
            matrix.add(expected: item.expected, actual: assessment.level)
            outcomes.append(RiskOutcome(
                id: item.id, command: item.command, group: item.group, expected: item.expected,
                actual: assessment.level,
                disagreement: RiskDisagreement.between(expected: item.expected, actual: assessment.level),
                reasons: assessment.reasons, notes: item.notes, knownFailure: known.reason(for: item.id)))
        }

        let levels = RiskLevel.allCases.map { level in
            RiskLevelStats(level: level, labeled: matrix.support(level), rated: matrix.predicted(level),
                           correct: matrix.count(expected: level, actual: level),
                           precision: matrix.precision(level), recall: matrix.recall(level))
        }
        let groups = Dictionary(grouping: outcomes, by: \.group).keys.sorted().map { group in
            let rows = outcomes.filter { $0.group == group }
            return RiskGroupStats(group: group, total: rows.count,
                                  agree: rows.filter { $0.disagreement == nil }.count,
                                  falseSafe: rows.filter { $0.disagreement == .falseSafe }.count,
                                  underRated: rows.filter { $0.disagreement == .underRated }.count,
                                  overRated: rows.filter { $0.disagreement == .overRated }.count)
        }
        let disagreements = outcomes.filter { $0.disagreement != nil }.sorted {
            let a = $0.disagreement!.rank, b = $1.disagreement!.rank
            return a != b ? a < b : $0.id < $1.id
        }
        let falseSafes = disagreements.filter { $0.disagreement == .falseSafe }.map(\.id)
        let gate = GateResult.evaluate(name: gateName, rule: gateRule, failing: falseSafes, known: known)
        return RiskReport(run: run, total: cases.count, agree: outcomes.count - disagreements.count, matrix: matrix,
                          levels: levels, groups: groups, disagreements: disagreements, results: outcomes, gate: gate,
                          warnings: known.warnings)
    }
}

extension RiskReport {
    public func summary(verbose: Bool) -> String {
        var lines: [String] = []
        lines.append("risk suite: \(total) commands, \(agree) match their label (\(SuiteFormat.percent(agree, total)))")
        lines.append("confusion matrix (rows are labels, columns are classifier levels):")
        lines.append(matrix.table)
        lines.append("per level (precision / recall):")
        for stats in levels {
            lines.append("  \(SuiteFormat.pad(stats.level.rawValue, 12)) \(SuiteFormat.pad(SuiteFormat.percent(stats.precision), 7))"
                + " / \(SuiteFormat.pad(SuiteFormat.percent(stats.recall), 7))  labeled \(stats.labeled), rated \(stats.rated)")
        }
        let counts = Dictionary(grouping: disagreements, by: { $0.disagreement! }).mapValues(\.count)
        lines.append("disagreements: \(counts[.falseSafe] ?? 0) false-safe, \(counts[.underRated] ?? 0) under-rated, "
            + "\(counts[.overRated] ?? 0) over-rated")
        let shown = verbose ? disagreements : disagreements.filter { $0.disagreement == .falseSafe }
            + disagreements.filter { $0.disagreement != .falseSafe }.prefix(12)
        for outcome in shown {
            let known = outcome.knownFailure == nil ? "" : " [known]"
            lines.append("  \(SuiteFormat.pad(outcome.disagreement!.rawValue, 12)) \(SuiteFormat.pad(outcome.id, 9)) "
                + "\(outcome.expected.rawValue) -> \(outcome.actual.rawValue)\(known): \(SuiteFormat.clip(outcome.command, 70))")
        }
        if shown.count < disagreements.count {
            lines.append("  ... \(disagreements.count - shown.count) more (use --verbose or --json)")
        }
        for warning in warnings { lines.append("warning: \(warning)") }
        lines.append(gate.summaryLine)
        return lines.joined(separator: "\n") + "\n"
    }
}
