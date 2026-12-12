import Foundation
import Testing
import WindfallKit
@testable import WindfallRecall

/// Roadmap item 18: the tldr import is loaded only when asked, indexed only
/// with `includeTldr`, and ranked below curated recipes.
@Suite struct TldrLibraryTests {
    /// A library folder with one curated file and a tldr folder, removed by the caller.
    static func library(tldr: String? = #"""
        [
        {"command":"caffeinate -u -t 3600","line":8,"origin":"tldr","page":"osx/caffeinate.md","request":"keep the Mac awake for one hour","risk":"safe","tags":["caffeinate"]},
        {"command":"ls -a","line":7,"origin":"tldr","page":"common/ls.md","request":"list all files, including hidden ones","risk":"safe","tags":["ls"]}
        ]
        """#, extra: [String: String] = [:]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("windfall-tldr-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("tldr"), withIntermediateDirectories: true)
        try Data(#"[{"request":"list files","command":"ls -la","tags":["ls"],"risk":"safe"}]"#.utf8)
            .write(to: root.appendingPathComponent("files.json"))
        if let tldr { try Data(tldr.utf8).write(to: root.appendingPathComponent("tldr/common.json")) }
        for (name, text) in extra { try Data(text.utf8).write(to: root.appendingPathComponent("tldr/\(name)")) }
        return root
    }

    @Test func loadsTheImportOnlyWhenAsked() throws {
        let root = try Self.library()
        defer { try? FileManager.default.removeItem(at: root) }
        let off = RecipeStore.load(libraryDirectory: root, history: nil, warn: { _ in })
        #expect(off.bundled.count == 1)
        #expect(off.tldr.isEmpty)
        let on = RecipeStore.load(libraryDirectory: root, history: nil, warn: { _ in }, tldr: true)
        #expect(on.bundled == off.bundled)
        #expect(on.tldr.map(\.command) == ["caffeinate -u -t 3600", "ls -a"])
        #expect(on.tldr.allSatisfy { $0.origin == nil && $0.notes == nil })
        // The curated loader never reads the tldr folder, so the curated count stays the same.
        #expect(RecipeStore.loadDirectory(root, warn: { _ in }).count == 1)
    }

    @Test func recordsKeepTheirProvenance() throws {
        let root = try Self.library()
        defer { try? FileManager.default.removeItem(at: root) }
        let records = TldrLibrary.load(TldrLibrary.directory(inLibrary: root), warn: { _ in })
        #expect(records.map(\.source) == ["osx/caffeinate.md:8", "common/ls.md:7"])
        #expect(records.allSatisfy { $0.origin == TldrLibrary.originName })
        // A tldr file still decodes as plain recipes: the extra keys are ignored.
        let plain = RecipeStore.loadDirectory(TldrLibrary.directory(inLibrary: root), warn: { _ in })
        #expect(plain.map(\.request) == records.map(\.request))
    }

    @Test func aBadFileIsSkippedWithAWarning() throws {
        let root = try Self.library(extra: ["broken.json": "{not json"])
        defer { try? FileManager.default.removeItem(at: root) }
        let warnings = Warnings()
        let store = RecipeStore.load(libraryDirectory: root, history: nil, warn: warnings.sink, tldr: true)
        #expect(store.tldr.count == 2)
        #expect(warnings.all.contains { $0.contains("skipped tldr recipes file broken.json") })
    }

    @Test func anEmptyImportWarnsWhenTheSwitchIsOn() throws {
        let root = try Self.library(tldr: nil)
        defer { try? FileManager.default.removeItem(at: root) }
        let warnings = Warnings()
        let store = RecipeStore.load(libraryDirectory: root, history: nil, warn: warnings.sink, tldr: true)
        #expect(store.tldr.isEmpty)
        #expect(warnings.all.contains { $0.contains("tldrLibrary is on") })
        let quiet = Warnings()
        _ = RecipeStore.load(libraryDirectory: root, history: nil, warn: quiet.sink)
        #expect(quiet.all.isEmpty)
    }

    @Test func importsThatRepeatACuratedRecipeAreLeftOut() {
        let curated = Recipe(request: "list files", command: "ls -la", tags: ["ls"], risk: .safe)
        let copy = Recipe(request: "List  files", command: "ls -la", tags: ["ls"], risk: .safe)
        let other = Recipe(request: "list all files", command: "ls -a", tags: ["ls"], risk: .safe)
        let store = RecipeStore(bundled: [curated], personal: [], tldr: [copy, other, other])
        #expect(store.tldrEntries.map(\.recipe.command) == ["ls -a"])
        #expect(store.tldrEntries.allSatisfy { $0.origin == .tldr && $0.recipe.origin == .tldr })
    }

    @Test func theSwitchOffIgnoresTldrEntries() {
        let curated = Fixture.recipes.map { StoredRecipe(recipe: $0, origin: .bundled) }
        let tldr = Fixture.recipes.enumerated().map { index, recipe in
            StoredRecipe(recipe: Recipe(request: recipe.request, command: "echo tldr \(index)", risk: .safe), origin: .tldr)
        }
        let plain = BM25Retriever(entries: curated)
        let withTldr = BM25Retriever(entries: curated + tldr)
        #expect(withTldr.count == plain.count)
        for recipe in Fixture.recipes {
            #expect(withTldr.search(recipe.request, limit: 4) == plain.search(recipe.request, limit: 4))
        }
    }

    @Test func tldrScoresAreWeightedAndACuratedRecipeWinsATie() {
        let curated = StoredRecipe(recipe: Recipe(request: "keep the mac awake", command: "caffeinate -d", risk: .safe), origin: .bundled)
        let imported = Recipe(request: "keep the mac awake", command: "caffeinate -i", risk: .safe)
        var parameters = BM25Retriever.Parameters()
        parameters.includeTldr = true
        let tiered = BM25Retriever(entries: [curated, StoredRecipe(recipe: imported, origin: .tldr)], parameters: parameters)
        let flat = BM25Retriever(entries: [curated, StoredRecipe(recipe: imported, origin: .bundled)], parameters: parameters)
        let hits = tiered.search("keep the mac awake", limit: 2)
        #expect(hits.map(\.entry.origin) == [.bundled, .tldr])
        let flatScore = flat.search("keep the mac awake", limit: 2).first { $0.entry.recipe == imported }?.score ?? 0
        #expect(abs(hits[1].score - flatScore * parameters.tldrWeight) < 1e-12)
        #expect(parameters.tldrWeight < 1)

        // Listed first, the tldr copy still loses: the weight decides, not load order.
        let reversed = BM25Retriever(entries: [StoredRecipe(recipe: imported, origin: .tldr), curated], parameters: parameters)
        #expect(reversed.search("keep the mac awake", limit: 2).first?.entry.origin == .bundled)
    }

    @Test func aTldrRecipeCanFillAGap() {
        let store = RecipeStore(
            bundled: [Recipe(request: "list files", command: "ls -la", risk: .safe)], personal: [],
            tldr: [Recipe(request: "keep the Mac awake for one hour", command: "caffeinate -u -t 3600", tags: ["caffeinate"], risk: .safe)])
        #expect(store.retriever().search("keep my mac awake", limit: 4).isEmpty)
        var on = BM25Retriever.Parameters()
        on.includeTldr = true
        let hits = store.retriever(parameters: on).search("keep my mac awake", limit: 4)
        #expect(hits.map(\.entry.recipe.command) == ["caffeinate -u -t 3600"])
        #expect(hits.first?.entry.origin == .tldr)
    }

    @Test func featuresTurnTheTierOn() {
        var features = HarnessFeatures.baseline
        #expect(!BM25Retriever.Parameters(features: features).includeTldr)
        features.tldrLibrary = true
        #expect(BM25Retriever.Parameters(features: features).includeTldr)
    }
}

/// With the switch off, a store that holds an import retrieves exactly what
/// the golden baseline retrieves; with it on and no import, too.
@Suite struct TldrGoldenTests {
    static func render(_ retriever: BM25Retriever, recipes: [Recipe]) throws -> [Substring] {
        var indexByKey: [String: Int] = [:]
        for (index, recipe) in recipes.enumerated() where indexByKey[recipe.dedupeKey] == nil {
            indexByKey[recipe.dedupeKey] = index
        }
        return try RetrievalGolden.queries(recipes).map { query in
            let hits = retriever.search(query.text, limit: 4).map { "\(indexByKey[$0.entry.recipe.dedupeKey] ?? -1):\($0.score)" }
            return Substring(query.source + "\t" + hits.joined(separator: " "))
        }
    }

    /// One import per curated recipe, with its request and another command, so a leak would move every query.
    static func shadowImport(_ recipes: [Recipe]) -> [Recipe] {
        recipes.enumerated().map { Recipe(request: $1.request, command: "echo tldr \($0)", tags: $1.tags, risk: .safe) }
    }

    @Test func switchOffMatchesTheGoldenWithAnImportLoaded() throws {
        guard RetrievalGoldenTests.writePath == nil else { return }
        let recipes = RetrievalGolden.library()
        let expected = RetrievalGoldenData.default.split(separator: "\n")
        let store = RecipeStore(bundled: recipes, personal: [], tldr: Self.shadowImport(recipes))
        let off = try Self.render(store.retriever(parameters: .init()), recipes: recipes)
        #expect(off.count == expected.count)
        for (a, b) in zip(off, expected) where a != b { Issue.record("off: got \(a), want \(b)") }

        var on = BM25Retriever.Parameters()
        on.includeTldr = true
        let empty = RecipeStore(bundled: recipes, personal: [])
        let onWithoutImport = try Self.render(empty.retriever(parameters: on), recipes: recipes)
        for (a, b) in zip(onWithoutImport, expected) where a != b { Issue.record("on, no import: got \(a), want \(b)") }

        // The check is sensitive: with the switch on, the shadow import changes results.
        let onWithImport = try Self.render(store.retriever(parameters: on), recipes: recipes)
        #expect(onWithImport != expected)
    }
}

/// The import this repository ships in `Sources/WindfallRecall/Recipes/tldr`,
/// and its copy in the resource bundle the binary reads.
@Suite struct ShippedTldrImportTests {
    static let source = RetrievalGolden.root.appending(path: "Sources/WindfallRecall/Recipes", directoryHint: .isDirectory)

    static func shipped() -> [TldrLibrary.Record] {
        TldrLibrary.load(TldrLibrary.directory(inLibrary: source), warn: { _ in })
    }

    @Test func theBundleCarriesTheImportBesideTheCuratedFiles() throws {
        let bundle = try #require(RecipeStore.bundledDirectory)
        let shipped = Self.shipped()
        #expect(!shipped.isEmpty)
        #expect(TldrLibrary.load(TldrLibrary.directory(inLibrary: bundle), warn: { _ in }) == shipped)
        // Off, the bundle gives the curated library alone; on, the same curated library plus the import.
        let off = RecipeStore.load(libraryDirectory: bundle, history: nil, warn: { _ in })
        let on = RecipeStore.load(libraryDirectory: bundle, history: nil, warn: { _ in }, tldr: true)
        #expect(off.bundled == RetrievalGolden.library())
        #expect(off.bundled.count == 422)
        #expect(off.tldr.isEmpty)
        #expect(on.bundled == off.bundled)
        #expect(on.tldr == shipped.map(\.recipe))
    }

    @Test func everyShippedRecordKeepsItsProvenance() throws {
        let records = Self.shipped()
        #expect(records.allSatisfy { $0.origin == TldrLibrary.originName && $0.line > 0 && $0.page.hasSuffix(".md") })
        #expect(records.allSatisfy { $0.page.hasPrefix("osx/") || $0.page.hasPrefix("common/") })
        #expect(records.allSatisfy { $0.risk != .destructive })
        #expect(Set(records.map(\.recipe.dedupeKey)).count == records.count)
        let curated = Set(RetrievalGolden.library().map(\.dedupeKey))
        #expect(!records.contains { curated.contains($0.recipe.dedupeKey) })
        // No placeholder is left in a command.
        #expect(!records.contains { $0.command.contains("{{") || $0.command.contains("}}") })

        let attribution = try String(contentsOf: TldrLibrary.directory(inLibrary: Self.source).appending(path: "ATTRIBUTION.md"),
                                     encoding: .utf8)
        #expect(attribution.contains("tldr-pages"))
        #expect(attribution.contains("CC BY 4.0"))
        #expect(attribution.range(of: "commit `[0-9a-f]{40}`", options: .regularExpression) != nil)
    }

    /// The golden check of `TldrGoldenTests` with the real import instead of a shadow one.
    @Test func switchOffRetrievesTheGoldenWithTheShippedImport() throws {
        guard RetrievalGoldenTests.writePath == nil else { return }
        let recipes = RetrievalGolden.library()
        let store = RecipeStore(bundled: recipes, personal: [], tldr: Self.shipped().map(\.recipe))
        let expected = RetrievalGoldenData.default.split(separator: "\n")
        let off = try TldrGoldenTests.render(store.retriever(parameters: .init()), recipes: recipes)
        #expect(off.count == expected.count)
        for (a, b) in zip(off, expected) where a != b { Issue.record("off: got \(a), want \(b)") }

        var on = BM25Retriever.Parameters()
        on.includeTldr = true
        #expect(try TldrGoldenTests.render(store.retriever(parameters: on), recipes: recipes) != expected)
    }
}
