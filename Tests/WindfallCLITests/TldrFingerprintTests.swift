import Foundation
import Testing
import WindfallKit
import WindfallRecall
@testable import WindfallCLI

/// Roadmap item 18 in the run file: the tldr import is recorded only when the
/// config turns `tldrLibrary` on, so a run with it off writes the same keys as before.
@Suite struct TldrFingerprintTests {
    static let imported = [Recipe(request: "keep the Mac awake for one hour", command: "caffeinate -u -t 3600", tags: ["caffeinate"], risk: .safe)]

    static func fingerprint(tldr: Bool) async throws -> EvalFingerprint {
        let url = FileManager.default.temporaryDirectory.appending(path: "eval-\(UUID().uuidString).jsonl")
        try Data().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        var config = EvalConfig()
        config.features.tldrLibrary = tldr
        return await EvalFingerprint.collect(.init(
            evalFile: url, cases: [], store: RecipeStore(bundled: EvalTestSupport.recipes, personal: [], tldr: Self.imported),
            settings: try EvalSettings(config), model: .available(contextSize: 4096, variant: "AFM 3 Core"),
            generator: "on-device", perturbRuns: 1, cacheDirectory: nil, arguments: []
        ))
    }

    @Test func offWritesNoTldrKeys() async throws {
        let print = try await Self.fingerprint(tldr: false)
        #expect(print.tldrRecipes == nil && print.tldrLibrarySHA256 == nil)
        let json = String(decoding: try JSONEncoder().encode(print), as: UTF8.self)
        #expect(!json.contains("tldr"))
        #expect(!print.text().contains("tldr"))
    }

    @Test func onRecordsTheImportAndCompareListsIt() async throws {
        let off = try await Self.fingerprint(tldr: false)
        let on = try await Self.fingerprint(tldr: true)
        #expect(on.tldrRecipes == 1)
        #expect(on.tldrLibrarySHA256 == EvalHash.sha256(json: Self.imported))
        #expect(on.recipeLibrarySHA256 == off.recipeLibrarySHA256)
        #expect(on.text().contains("tldr recipes \(on.tldrLibrarySHA256!.prefix(12)) (1)"))
        #expect(EvalComparison.differences(off, on).contains { $0.hasPrefix("tldr recipes: - -> ") })
        #expect(!EvalComparison.differences(off, off).contains { $0.hasPrefix("tldr") })
    }

    @Test func theTraceMarksTldrExamplesOnly() throws {
        let store = RecipeStore(bundled: [Recipe(request: "keep the mac awake", command: "caffeinate -d", risk: .safe)],
                                personal: [], tldr: Self.imported)
        var parameters = BM25Retriever.Parameters()
        parameters.includeTldr = true
        let recorder = EvalRecorder()
        recorder.begin()
        let retriever = RecordingRetriever(inner: store.retriever(parameters: parameters), recorder: recorder,
                                           perturbation: .pinned(EvalConfig().fixture), caseID: "x")
        _ = retriever.top(4, for: "keep the mac awake for one hour")
        let traced = recorder.finish().retrieved
        let byCommand = Dictionary(uniqueKeysWithValues: traced.map { ($0.command, $0.origin ?? "-") })
        #expect(byCommand == ["caffeinate -u -t 3600": "tldr", "caffeinate -d": "-"])
        let curated = try #require(traced.first { $0.command == "caffeinate -d" })
        let json = String(decoding: try JSONEncoder().encode(curated), as: UTF8.self)
        #expect(!json.contains("origin"))
    }

    @Test func theEvalLoadsTheImportOnlyWithItsSwitch() throws {
        var config = EvalConfig()
        #expect(!(try EvalSettings(config)).bm25.includeTldr)
        config.features.tldrLibrary = true
        #expect(try EvalSettings(config).bm25.includeTldr)
        #expect(!Composition.features.tldrLibrary)
    }
}
