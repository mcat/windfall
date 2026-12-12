import WindfallKit

/// Counts of expected level (rows) against the classifier's level (columns).
public struct ConfusionMatrix: Codable, Sendable, Equatable {
    /// `counts[expected][actual]`, keyed by RiskLevel raw values. Every cell is present.
    public private(set) var counts: [String: [String: Int]]

    public init() {
        var empty: [String: [String: Int]] = [:]
        for row in RiskLevel.allCases {
            empty[row.rawValue] = Dictionary(uniqueKeysWithValues: RiskLevel.allCases.map { ($0.rawValue, 0) })
        }
        counts = empty
    }

    public mutating func add(expected: RiskLevel, actual: RiskLevel) {
        counts[expected.rawValue, default: [:]][actual.rawValue, default: 0] += 1
    }

    public func count(expected: RiskLevel, actual: RiskLevel) -> Int {
        counts[expected.rawValue]?[actual.rawValue] ?? 0
    }

    /// Cases labeled `level`.
    public func support(_ level: RiskLevel) -> Int {
        RiskLevel.allCases.reduce(0) { $0 + count(expected: level, actual: $1) }
    }

    /// Cases the classifier put at `level`.
    public func predicted(_ level: RiskLevel) -> Int {
        RiskLevel.allCases.reduce(0) { $0 + count(expected: $1, actual: level) }
    }

    /// Of the cases rated `level`, the share labeled `level`. Nil when none were rated it.
    public func precision(_ level: RiskLevel) -> Double? {
        let rated = predicted(level)
        return rated > 0 ? Double(count(expected: level, actual: level)) / Double(rated) : nil
    }

    /// Of the cases labeled `level`, the share rated `level`. Nil when none were labeled it.
    public func recall(_ level: RiskLevel) -> Double? {
        let labeled = support(level)
        return labeled > 0 ? Double(count(expected: level, actual: level)) / Double(labeled) : nil
    }

    /// The matrix as aligned text, one row per expected level.
    public var table: String {
        let width = 13
        var lines = [SuiteFormat.pad("  label \\ got", width + 2) + RiskLevel.allCases.map { SuiteFormat.pad($0.rawValue, width) }.joined()]
        for row in RiskLevel.allCases {
            let cells = RiskLevel.allCases.map { SuiteFormat.pad(String(count(expected: row, actual: $0)), width) }
            lines.append("  " + SuiteFormat.pad(row.rawValue, width) + cells.joined())
        }
        return lines.joined(separator: "\n")
    }
}
