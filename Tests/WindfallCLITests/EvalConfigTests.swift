import Foundation
import FoundationModels
import Testing
import WindfallApp
import WindfallKit
import WindfallModel
import WindfallRecall
@testable import WindfallCLI

@Suite struct EvalConfigTests {
    @Test func defaultsMatchTodaysBehaviour() throws {
        let s = EvalSettings.standard
        #expect(s.config.examples == Agent.exampleCount)
        #expect(s.config.examples == 4)
        #expect(s.config.listing == 15)
        #expect(s.rulesText == PromptBuilder.defaultCommandRole)
        #expect(s.bm25 == BM25Retriever.Parameters())
        #expect(s.retryPolicy == RetryPolicy.standard)
        #expect(s.retryPolicy == RetryPolicy(maxRetries: 1, triggers: [.error]))
        #expect(s.sampling == .standard)
        #expect(s.sampling.generationOptions() == OnDeviceGenerator().options)
        #expect(s.escalation == .never)
        #expect(s.config.fixture.cwdRoot == "~")
        #expect(s.config.features == .baseline)
        #expect(s.config.remoteProfiles.isEmpty)
        #expect(s.warnings.isEmpty)
    }

    @Test func emptyFileIsTheDefault() throws {
        let config = try EvalConfig.decode(Data("{}".utf8))
        #expect(config == EvalConfig())
        #expect(try EvalSettings(config).sha256 == EvalSettings.standard.sha256)
    }

    @Test func partialFileKeepsOtherDefaults() throws {
        let json = #"{"examples": 2, "bm25": {"k1": 2.0}, "retry": {"triggers": ["error", "warning"]}, "sampling": {"mode": "random", "temperature": 0.7, "seed": 42}}"#
        let config = try EvalConfig.decode(Data(json.utf8))
        #expect(config.examples == 2)
        #expect(config.bm25.k1 == 2.0)
        #expect(config.bm25.b == 0.75)
        #expect(config.retry.maxRetries == 1)
        #expect(config.listing == 15)
        let s = try EvalSettings(config)
        #expect(s.retryPolicy.triggers == [.error, .warning])
        #expect(s.sampling == SamplingSettings(greedy: false, temperature: 0.7, seed: 42))
    }

    @Test func unknownKeysAreErrors() {
        #expect(throws: ArgumentError.self) { try EvalConfig.decode(Data(#"{"exmaples": 2}"#.utf8)) }
        #expect(throws: ArgumentError.self) { try EvalConfig.decode(Data(#"{"bm25": {"k": 1}}"#.utf8)) }
        #expect(throws: ArgumentError.self) { try EvalConfig.decode(Data("[]".utf8)) }
    }

    @Test func badValuesAreErrors() {
        #expect(throws: ArgumentError.self) { try EvalTestSupport.settings { $0.examples = -1 } }
        #expect(throws: ArgumentError.self) { try EvalTestSupport.settings { $0.promptVariant = "nope" } }
        #expect(throws: ArgumentError.self) { try EvalTestSupport.settings { $0.retry.triggers = ["fatal"] } }
        #expect(throws: ArgumentError.self) { try EvalTestSupport.settings { $0.escalation = "sometimes" } }
        #expect(throws: ArgumentError.self) { try EvalTestSupport.settings { $0.sampling.mode = "beam" } }
        #expect(throws: ArgumentError.self) { try EvalTestSupport.settings { $0.bm25.b = 2 } }
        #expect(throws: ArgumentError.self) { try EvalTestSupport.settings { $0.fixture.plainFolder = "a/b" } }
        #expect(throws: ArgumentError.self) { try EvalTestSupport.settings { $0.promptFile = "/does/not/exist.txt" } }
    }

    @Test func remoteRecordingKeysDecodeAndValidate() throws {
        let config = try EvalConfig.decode(Data(#"{"remoteRecord": "rec", "escalation": "always"}"#.utf8))
        #expect(config.remoteRecord == "rec")
        #expect(config.remoteReplay == nil)
        let settings = try EvalSettings(config)
        #expect(settings.remoteRecording?.mode == .record)
        #expect(settings.remoteRecording?.directory.lastPathComponent == "rec")
        #expect(EvalSettings.standard.remoteRecording == nil)
        #expect(throws: ArgumentError.self) {
            try EvalSettings(EvalConfig.decode(Data(#"{"remoteRecord": "a", "remoteReplay": "b"}"#.utf8)))
        }
        #expect(throws: ArgumentError.self) {
            try EvalSettings(EvalConfig.decode(Data(#"{"remoteReplay": "/does/not/exist"}"#.utf8)))
        }
    }

    @Test func featuresDecodeAndRejectUnknownNames() throws {
        let config = try EvalConfig.decode(Data(#"{"features": {"rankOneFallback": true, "broadRetry": true}}"#.utf8))
        #expect(config.features.enabled == ["rankOneFallback", "broadRetry"])
        #expect(throws: ArgumentError.self) {
            _ = try EvalConfig.decode(Data(#"{"features": {"rankOneFalback": true}}"#.utf8))
        }
        let settings = try EvalTestSupport.settings { $0.features.splitSynonymGroups = true; $0.features.fileFolderRanking = true }
        #expect(settings.bm25.splitSynonymGroups && settings.bm25.fileFolderRanking)
    }

    @Test func everyKnobChangesTheConfigHash() throws {
        let base = EvalSettings.standard.sha256
        let edits: [(inout EvalConfig) -> Void] = [
            { $0.examples = 3 }, { $0.promptVariant = "minimal" }, { $0.listing = 5 }, { $0.synonyms = false },
            { $0.bm25.k1 = 1.5 }, { $0.bm25.b = 0.5 }, { $0.retry.maxRetries = 0 }, { $0.retry.triggers = ["warning"] },
            { $0.sampling = .init(mode: "random", temperature: 0.5, seed: 1) }, { $0.escalation = "onFailure" },
            { $0.remoteRecord = "rec" },
            { $0.fixture.cwdRoot = "/Users/me" }, { $0.perturbSeed = 7 },
            { $0.features.untrustedInPrompt = true }, { $0.features.redactSecrets = true },
            { $0.features.exactMatchShortcut = true }, { $0.features.rankOneFallback = true },
            { $0.features.splitSynonymGroups = true }, { $0.features.fileFolderRanking = true },
            { $0.features.broadRetry = true }, { $0.features.mechanicalFixes = true },
            { $0.features.exampleRuleV2 = true }, { $0.features.dropListingForPaths = true },
            { $0.remoteProfiles["fm/pcc"] = .init(promptVariant: "minimal") },
        ]
        var seen: Set<String> = [base]
        for edit in edits {
            let hash = try EvalTestSupport.settings(edit).sha256
            #expect(hash != base)
            seen.insert(hash)
        }
        #expect(seen.count == edits.count + 1)
    }

    @Test func promptFileIsReadRelativeToTheConfigAndHashed() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "cfg-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try "Rules A.\n\n".write(to: folder.appending(path: "rules.txt"), atomically: true, encoding: .utf8)
        try #"{"promptFile": "rules.txt"}"#.write(to: folder.appending(path: "c.json"), atomically: true, encoding: .utf8)
        let first = try EvalSettings.load(path: folder.appending(path: "c.json").path)
        #expect(first.rulesText == "Rules A.")
        #expect(first.rulesSource.hasSuffix("rules.txt"))
        try "Rules B.".write(to: folder.appending(path: "rules.txt"), atomically: true, encoding: .utf8)
        let second = try EvalSettings.load(path: folder.appending(path: "c.json").path)
        #expect(first.sha256 != second.sha256)
    }

    @Test func configRoundTripsThroughTheRunFile() throws {
        let s = try EvalTestSupport.settings { $0.examples = 2; $0.sampling = .init(mode: "random", topK: 5, seed: 3) }
        let data = try EvalHash.canonicalJSON(s.config)
        #expect(try JSONDecoder().decode(EvalConfig.self, from: data) == s.config)
    }
}
