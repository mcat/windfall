import Foundation
import Testing
import WindfallKit
@testable import WindfallRecall

@Suite struct PerformanceTests {
    /// About 600 varied recipes built from the fixture.
    static func corpus() -> [Recipe] {
        let qualifiers = ["", "quickly", "in my home folder", "for the project", "on macOS", "again",
                          "with details", "recursively", "as root", "in the background", "for today",
                          "safely", "verbosely", "per user", "by size", "by date", "in json", "twice", "now"]
        var out: [Recipe] = []
        for (i, q) in qualifiers.enumerated() {
            for r in Fixture.recipes {
                var copy = r
                copy.request = "\(r.request) \(q) v\(i)"
                out.append(copy)
            }
        }
        return out
    }

    @Test func indexAndQueryAreFast() {
        let corpus = Self.corpus()
        #expect(corpus.count >= 600)
        _ = Synonyms.related(to: "warm") // load the table outside the timing

        let clock = ContinuousClock()
        var retriever: BM25Retriever?
        let indexTime = clock.measure { retriever = BM25Retriever(recipes: corpus) }
        guard let retriever else { return }

        let queries = cases.map(\.query)
        let queryTime = clock.measure {
            for q in queries { _ = retriever.top(5, for: q) }
        }
        let perQuery = queryTime / queries.count
        print("recall perf: index \(corpus.count) recipes in \(indexTime), \(perQuery) per query")
        // Targets are 20 ms and 2 ms in release. Debug builds get generous slack.
        #expect(indexTime < .milliseconds(200))
        #expect(perQuery < .milliseconds(20))
    }
}
