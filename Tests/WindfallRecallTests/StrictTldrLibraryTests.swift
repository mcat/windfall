import Foundation
import Testing
import WindfallKit
@testable import WindfallRecall

@Suite struct StrictTldrLibraryTests {
    @Test func curatedScoresAndTopRanksStayIdenticalToOff() {
        let curated = [
            Recipe(request: "show calendar for current month", command: "cal", tags: ["calendar"], risk: .safe),
            Recipe(request: "show calendar for a specific year", command: "cal 2026", tags: ["calendar"], risk: .safe),
            Recipe(request: "show current date in utc", command: "date -u", tags: ["date"], risk: .safe),
            Recipe(request: "show system hostname", command: "hostname", tags: ["host"], risk: .safe),
        ]
        // A shadow tldr tier repeating the same vocabulary: in a shared index this would shift IDF.
        let tldr = (1...20).map { i in
            Recipe(request: "show calendar month \(i)", command: "ncal -\(i)", tags: ["calendar"], risk: .safe)
        }
        let store = RecipeStore(bundled: curated, personal: [], tldr: tldr)
        let offHits = store.retriever(parameters: .init()).search("show calendar month", limit: 4)
        var strict = BM25Retriever.Parameters()
        strict.strictTldr = true
        let strictHits = store.retriever(parameters: strict).search("show calendar month", limit: 4)
        // Every query stem ("show", "calendar", "month") is covered by curatedHits, so strictTldr returns offHits verbatim.
        #expect(strictHits == offHits)
    }

    @Test func appendsToEmptySlotsWhenCuratedReturnsFewerThanK() {
        let curated = [
            Recipe(request: "display calendar", command: "cal", tags: ["calendar"], risk: .safe),
        ]
        let tldr = [
            Recipe(request: "display calendar with monday first", command: "ncal -M", tags: ["ncal"], risk: .safe),
        ]
        let store = RecipeStore(bundled: curated, personal: [], tldr: tldr)
        var strict = BM25Retriever.Parameters()
        strict.strictTldr = true
        let hits = store.retriever(parameters: strict).search("display calendar monday", limit: 4)
        #expect(hits.map(\.entry.recipe.command) == ["cal", "ncal -M"])
        #expect(hits.map(\.entry.origin) == [.bundled, .tldr])
    }

    @Test func replacesOnlyFinalSlotWhenUncoveredStemMatchesTldrRequestOrTags() {
        let curated = [
            Recipe(request: "convert image format", command: "sips -s format png sample.jpg --out sample.png", tags: ["image"], risk: .caution),
            Recipe(request: "show image dimensions", command: "sips -g pixelWidth -g pixelHeight sample.png", tags: ["image"], risk: .safe),
            Recipe(request: "resize image width", command: "sips --resampleWidth 800 sample.png", tags: ["image"], risk: .caution),
            Recipe(request: "inspect image metadata", command: "mdls sample.png", tags: ["image"], risk: .safe),
        ]
        // Covers the uncovered stem "rotate" + "clockwise" AND matches 3 query stems ("rotat", "imag", "clockwis") > tail's 1 ("imag").
        let tldrHit = Recipe(
            request: "rotate an image clockwise by 90 degrees",
            command: "sips -r 90 sample.png",
            tags: ["sips", "image"],
            risk: .caution
        )
        // Only has an uncovered word inside a dummy command operand ("sample.png"), never in request/tags.
        let dummyOperandOnly = Recipe(
            request: "list archive entries",
            command: "tar -tf clockwise.tar",
            tags: ["tar"],
            risk: .safe
        )
        let store = RecipeStore(bundled: curated, personal: [], tldr: [dummyOperandOnly, tldrHit])
        let off = store.retriever().search("rotate image clockwise", limit: 4)
        var strict = BM25Retriever.Parameters()
        strict.strictTldr = true
        let on = store.retriever(parameters: strict).search("rotate image clockwise", limit: 4)
        #expect(Array(on.prefix(3)) == Array(off.prefix(3)))
        #expect(on.last?.entry.origin == .tldr)
        #expect(on.last?.entry.recipe.command == "sips -r 90 sample.png")

        // Without tldrHit, dummyOperandOnly does NOT displace rank 4 because "clockwise" is only in its command operand.
        let storeWithDummyOnly = RecipeStore(bundled: curated, personal: [], tldr: [dummyOperandOnly])
        let dummyResult = storeWithDummyOnly.retriever(parameters: strict).search("rotate image clockwise", limit: 4)
        #expect(dummyResult == off)
    }

    @Test func librarySideFilterMatchesCommittedSeedSideList() throws {
        let root = RetrievalGolden.root
        let seedText = try String(contentsOf: root.appending(path: "tools/tldr/seed-side.txt"), encoding: .utf8)
        let seedSet = Set(
            seedText.split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        )
        let records = TldrLibrary.load(
            TldrLibrary.directory(inLibrary: root.appending(path: "Sources/WindfallRecall/Recipes", directoryHint: .isDirectory)),
            warn: { _ in }
        )
        #expect(!records.isEmpty)
        for record in records {
            #expect(TldrLibrary.isSeedSide(record.pageStem) == seedSet.contains(record.pageStem))
            #expect(record.isLibrarySide == !seedSet.contains(record.pageStem))
        }
        let storeAll = RecipeStore.load(
            libraryDirectory: root.appending(path: "Sources/WindfallRecall/Recipes", directoryHint: .isDirectory),
            history: nil, warn: { _ in }, tldr: true, librarySideOnly: false
        )
        let storeLib = RecipeStore.load(
            libraryDirectory: root.appending(path: "Sources/WindfallRecall/Recipes", directoryHint: .isDirectory),
            history: nil, warn: { _ in }, tldr: true, librarySideOnly: true
        )
        #expect(!storeLib.tldr.isEmpty)
        #expect(storeLib.tldr.count < storeAll.tldr.count)
    }

    @Test func featuresWireStrictTldrWithoutEnablingSoftTldr() {
        var features = HarnessFeatures.baseline
        features.strictTldrLibrary = true
        let params = BM25Retriever.Parameters(features: features)
        #expect(params.strictTldr)
        #expect(!params.includeTldr)
    }
}
