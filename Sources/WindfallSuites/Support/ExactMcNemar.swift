import Foundation

/// The exact McNemar test for paired hit-or-miss results: a two-sided binomial
/// test with p = 0.5 on the discordant pairs only, with no normal approximation.
///
/// The eval's `--compare` has the same test in WindfallCLI (`McNemar`); this
/// copy serves the model-free suites, which cannot depend on that module.
public enum ExactMcNemar {
    /// Two-sided p-value for `gained` pairs that went from miss to hit and `lost`
    /// pairs that went from hit to miss: twice the smaller binomial tail, capped at 1.
    public static func pValue(gained: Int, lost: Int) -> Double {
        let n = gained + lost
        guard n > 0 else { return 1 }
        let k = min(gained, lost)
        var tail = 0.0
        if n <= 1000 {
            var coefficient = 1.0
            for i in 0...k {
                tail += coefficient
                coefficient = coefficient * Double(n - i) / Double(i + 1)
            }
            tail = scalbn(tail, -n)
        } else {
            var logTerm = -Double(n) * log(2.0)
            for i in 0...k {
                tail += exp(logTerm)
                logTerm += log(Double(n - i)) - log(Double(i + 1))
            }
        }
        return min(1, 2 * tail)
    }
}

/// Two arms of one paired measure: each case is a hit or a miss in each arm.
public struct PairedRecall: Codable, Sendable, Equatable {
    public var cases: Int
    /// Hits in the first arm (without the change) and the second (with it).
    public var hitsWithout: Int
    public var hitsWith: Int
    public var recallWithout: Double?
    public var recallWith: Double?
    /// Cases that miss without the change and hit with it, and the reverse.
    public var gained: Int
    public var lost: Int
    /// Exact McNemar p-value on `gained` and `lost`.
    public var mcnemarP: Double

    /// Pairs `without[i]` with `with[i]`; both arrays have one entry per case.
    public init(without: [Bool], with: [Bool]) {
        precondition(without.count == with.count, "paired arms need the same cases")
        cases = without.count
        hitsWithout = without.filter { $0 }.count
        hitsWith = with.filter { $0 }.count
        recallWithout = SuiteFormat.ratio(hitsWithout, cases)
        recallWith = SuiteFormat.ratio(hitsWith, cases)
        gained = zip(without, with).filter { !$0 && $1 }.count
        lost = zip(without, with).filter { $0 && !$1 }.count
        mcnemarP = ExactMcNemar.pValue(gained: gained, lost: lost)
    }

    /// "13.3% without, 15.2% with (gained 12, lost 4), exact McNemar p = 0.077".
    public var line: String {
        "\(SuiteFormat.percent(recallWithout)) without, \(SuiteFormat.percent(recallWith)) with "
            + "(gained \(gained), lost \(lost)), exact McNemar p = \(String(format: "%.4g", mcnemarP))"
    }
}
