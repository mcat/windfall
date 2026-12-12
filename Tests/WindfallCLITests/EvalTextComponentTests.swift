import Foundation
import Testing
import WindfallApp
import WindfallKit
import WindfallModel
import WindfallRecall
@testable import WindfallCLI

@Suite struct EvalTextComponentTests {
    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "text-cfg-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @discardableResult
    private func write(_ text: String, _ name: String, in folder: URL) throws -> URL {
        let url = folder.appending(path: name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @Test func keysDecodeAndUnknownKeysStayErrors() throws {
        let config = try EvalConfig.decode(Data(
            #"{"exampleTemplateFile":"e.txt","retryTemplateFile":"r.txt","synonymFile":"s.json"}"#.utf8
        ))
        #expect(config.exampleTemplateFile == "e.txt")
        #expect(config.retryTemplateFile == "r.txt")
        #expect(config.synonymFile == "s.json")
        #expect(throws: ArgumentError.self) {
            try EvalConfig.decode(Data(#"{"exampleTemplate":"e.txt"}"#.utf8))
        }
    }

    @Test func filesResolveRelativeToTheConfigAndAreHashedByContent() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let example = try write("Q: {request}\nA: {command}\n", "example.txt", in: folder)
        let retry = try write(
            "Prev:{previousLead}{previous}{previousTrail}\n{issues?}Problems:\n{issues}\n{dryRun}\nAgain.",
            "retry.txt", in: folder
        )
        let synonym = try write(
            #"{"phrases":[["vanish","delete"]],"groups":[["delete","obliterate"]]}"#,
            "synonyms.json", in: folder
        )
        let config = try write(
            #"{"exampleTemplateFile":"example.txt","retryTemplateFile":"retry.txt","synonymFile":"synonyms.json"}"#,
            "c.json", in: folder
        )

        let first = try EvalSettings.load(path: config.path)
        #expect(first.exampleTemplate == "Q: {request}\nA: {command}")
        #expect(first.retryTemplate.hasSuffix("Again."))
        #expect(first.synonymTable?.phrases == [["vanish", "delete"]])
        #expect(first.synonymTable?.groups == [["delete", "obliterate"]])
        #expect(first.bm25.synonymTable == first.synonymTable)

        try "Q: {request}\nA: {command}\n// edited".write(to: example, atomically: true, encoding: .utf8)
        let second = try EvalSettings.load(path: config.path)
        #expect(first.sha256 != second.sha256)

        try "Prev:{previousLead}{previous}{previousTrail}\n{issues?}Problems:\n{issues}\n{dryRun}\nAgain!"
            .write(to: retry, atomically: true, encoding: .utf8)
        let third = try EvalSettings.load(path: config.path)
        #expect(second.sha256 != third.sha256)

        try #"{"phrases":[["vanish","delete"]],"groups":[["delete","obliterate","erase"]]}"#
            .write(to: synonym, atomically: true, encoding: .utf8)
        let fourth = try EvalSettings.load(path: config.path)
        #expect(third.sha256 != fourth.sha256)
    }

    @Test func emptyAndUnreadableFilesAreErrors() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try write(" \n", "empty.txt", in: folder)
        try write("", "empty.json", in: folder)
        try write("{not json", "bad.json", in: folder)
        for key in ["exampleTemplateFile", "retryTemplateFile"] {
            let empty = try write("{\"\(key)\":\"empty.txt\"}", "empty-cfg.json", in: folder)
            #expect(throws: ArgumentError.self) { try EvalSettings.load(path: empty.path) }
            let missing = try write("{\"\(key)\":\"missing.txt\"}", "missing-cfg.json", in: folder)
            #expect(throws: ArgumentError.self) { try EvalSettings.load(path: missing.path) }
        }
        for name in ["empty.json", "bad.json", "missing.json"] {
            let config = try write("{\"synonymFile\":\"\(name)\"}", "syn-cfg.json", in: folder)
            #expect(throws: ArgumentError.self) { try EvalSettings.load(path: config.path) }
        }
    }

    /// The hash structure before the text-component keys existed. A config
    /// without them must hash exactly as it did then.
    private struct OldHashed: Encodable {
        var config: EvalConfig
        var rulesSHA256: String
    }

    @Test func noTextComponentKeysKeepsTheOldConfigHash() {
        let old = EvalHash.sha256(json: OldHashed(
            config: EvalConfig(), rulesSHA256: EvalHash.sha256(PromptBuilder.defaultCommandRole)
        ))
        #expect(EvalSettings.standard.sha256 == old)
        #expect(EvalSettings.standard.exampleTemplate == PromptBuilder.defaultExampleTemplate)
        #expect(EvalSettings.standard.retryTemplate == PromptBuilder.defaultRetryTemplate)
        #expect(EvalSettings.standard.synonymTable == nil)
        #expect(EvalSettings.standard.bm25.synonymTable == nil)
    }
}