import Foundation

/// The exact McNemar test: a two-sided binomial test with p = 0.5 on the
/// discordant cases only. No normal approximation.
enum McNemar {
    /// Two-sided p-value for `better` cases that improved and `worse` cases
    /// that got worse: twice the smaller binomial tail, capped at 1.
    ///
    /// Binomial coefficients are built up term by term in double precision,
    /// which is exact for n up to about 56 and accurate to about 1e-15 beyond.
    /// Above 1000 discordant cases the sum runs in log space to avoid overflow.
    static func exactPValue(better: Int, worse: Int) -> Double {
        let n = better + worse
        guard n > 0 else { return 1 }
        let k = min(better, worse)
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
