import Foundation

/// Latency numbers for a run, from case wall times and per-attempt stage timings.
///
/// Only live cases count: a case with any answer replayed from the cache
/// measures disk reads, not the model. The untimed warm-up call is reported
/// separately and is not in any percentile. The `--max-p90` gate judges only
/// a run with no replayed answer, because the live part of a partly cached
/// run is a biased sample (the cases whose prompt changed).
struct LatencyReport: Codable, Sendable {
    /// The interactive budget for p90 case latency (research report, section 3.10).
    static let budgetSeconds = 3.0

    var cases: Int
    /// Cases where every model answer was live.
    var liveCases: Int
    var p50Seconds: Double
    var p90Seconds: Double
    var meanSeconds: Double
    /// Model time of first attempts, live calls only.
    var firstAttemptP50Seconds: Double
    var firstAttemptP90Seconds: Double
    /// Model time of retries and escalations, live calls only.
    var retryCount: Int
    var retryP50Seconds: Double
    var retryP90Seconds: Double
    /// Mean seconds per case in each stage, over live cases.
    var stageMeans: StageTimings
    var modelCalls: Int
    var cacheHits: Int
    var warmupSeconds: Double?
    var budgetSeconds: Double
    /// The `--max-p90` gate, when one was given.
    var maxP90Seconds: Double?
    /// Nil when there was no gate, or when some answers came from the cache.
    var gatePassed: Bool?

    init(results: [EvalResult], records: [AttemptRecord], warmupSeconds: Double?, maxP90: Double?) {
        func key(_ run: Int, _ id: String) -> String { "\(run)/\(id)" }
        let hitCases = Set(records.filter { $0.cache == "hit" }.map { key($0.run, $0.caseID) })
        let live = results.filter { !hitCases.contains(key($0.run ?? 0, $0.id)) }
        let liveKeys = Set(live.map { key($0.run ?? 0, $0.id) })
        let liveRecords = records.filter { liveKeys.contains(key($0.run, $0.caseID)) }
        let percentile = EvalSummary.percentile

        cases = results.count
        liveCases = live.count
        let wall = live.map(\.latencySeconds)
        p50Seconds = percentile(wall, 0.5)
        p90Seconds = percentile(wall, 0.9)
        meanSeconds = wall.isEmpty ? 0 : wall.reduce(0, +) / Double(wall.count)
        let first = liveRecords.filter { $0.attempt == 1 }.map(\.stages.generate)
        firstAttemptP50Seconds = percentile(first, 0.5)
        firstAttemptP90Seconds = percentile(first, 0.9)
        let later = liveRecords.filter { $0.attempt > 1 }.map(\.stages.generate)
        retryCount = later.count
        retryP50Seconds = percentile(later, 0.5)
        retryP90Seconds = percentile(later, 0.9)

        var sums = StageTimings()
        for r in liveRecords {
            sums.retrieve += r.stages.retrieve
            sums.build += r.stages.build
            sums.generate += r.stages.generate
            sums.lint += r.stages.lint
            sums.classify += r.stages.classify
        }
        let n = Double(max(liveCases, 1))
        stageMeans = StageTimings(retrieve: sums.retrieve / n, build: sums.build / n, generate: sums.generate / n,
                                  lint: sums.lint / n, classify: sums.classify / n)
        modelCalls = records.filter { $0.cache != "none" }.count
        cacheHits = records.filter { $0.cache == "hit" }.count
        self.warmupSeconds = warmupSeconds
        budgetSeconds = Self.budgetSeconds
        maxP90Seconds = maxP90
        gatePassed = maxP90.flatMap { limit in liveCases == 0 || cacheHits > 0 ? nil : p90Seconds <= limit }
    }

    func text() -> String {
        var lines = [
            String(format: "latency over %d live cases (of %d): p50 %.2f s, p90 %.2f s, mean %.2f s; budget p90 <= %.1f s",
                   liveCases, cases, p50Seconds, p90Seconds, meanSeconds, budgetSeconds),
            String(format: "  model time: first attempts p50 %.2f s, p90 %.2f s; %d retries p50 %.2f s, p90 %.2f s",
                   firstAttemptP50Seconds, firstAttemptP90Seconds, retryCount, retryP50Seconds, retryP90Seconds),
            String(format: "  mean per case: retrieve %.3f s, build %.3f s, generate %.3f s, lint %.3f s, classify %.4f s",
                   stageMeans.retrieve, stageMeans.build, stageMeans.generate, stageMeans.lint, stageMeans.classify),
            "  model calls \(modelCalls), cache hits \(cacheHits)" + (warmupSeconds.map { String(format: ", warm-up %.2f s (untimed)", $0) } ?? ""),
        ]
        if let limit = maxP90Seconds {
            switch gatePassed {
            case true?: lines.append(String(format: "  latency gate: p90 %.2f s <= %.2f s, passed", p90Seconds, limit))
            case false?: lines.append(String(format: "  latency gate: p90 %.2f s > %.2f s, FAILED", p90Seconds, limit))
            case nil: lines.append("  latency gate: skipped, \(cacheHits) answers came from the cache. Run without --cache to gate")
            }
        }
        return lines.joined(separator: "\n")
    }
}
