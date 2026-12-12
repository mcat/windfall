import Foundation
import Testing
import WindfallKit
@testable import WindfallRecall

/// With roadmap item 13's switches off, retrieval must be exactly what it
/// was before the item was written: the same top 4, in the same order, with
/// the same scores, for every recipe request and every dev request.
@Suite struct RetrievalGoldenTests {
    /// Set to a file path to write the golden source there instead of checking it.
    static let writePath = ProcessInfo.processInfo.environment["WINDFALL_WRITE_RETRIEVAL_GOLDEN"]

    @Test func switchesOffMatchTheBaseline() throws {
        if let path = Self.writePath {
            try RetrievalGolden.writeSource(to: path)
            return
        }
        let recipes = RetrievalGolden.library()
        #expect(recipes.count == 422)
        let golden = ["default": RetrievalGoldenData.default, "synonymsOff": RetrievalGoldenData.synonymsOff]
        for variant in RetrievalGolden.variants {
            let now = try RetrievalGolden.render(recipes, parameters: variant.parameters)
            let expected = try #require(golden[variant.name])
            let nowLines = now.split(separator: "\n")
            let expectedLines = expected.split(separator: "\n")
            #expect(expectedLines.count == recipes.count + (try RetrievalGolden.devRequests()).count, "\(variant.name): golden size")
            #expect(nowLines.count == expectedLines.count, "\(variant.name): line count")
            for (a, b) in zip(nowLines, expectedLines) where a != b {
                Issue.record("\(variant.name): got \(a), want \(b)")
            }
        }
    }

    @Test func expansionTableIsUnchanged() {
        guard Self.writePath == nil else { return }
        #expect(RetrievalGolden.expansionTable(Synonyms.expansions) == RetrievalGoldenData.expansions)
    }
}
