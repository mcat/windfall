import CoreAILanguageModels
import CryptoKit
import Foundation
import FoundationModels
import Testing
import WindfallKit
@testable import WindfallCoreAI
@testable import WindfallModel

/// A temporary folder.
func temporaryFolder(_ prefix: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "\(prefix)-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite struct ExportManifestTests {
    /// A folder shaped like an export: metadata, a weights file with its
    /// `main.hash`, tokenizer files.
    /// - Parameter hash: true writes the weights' SHA-256, false a wrong one, nil none.
    static func export(weights: Int = 64, template: String = "{{ messages }}", hash: Bool? = true) throws -> URL {
        let root = try temporaryFolder("export")
        let model = root.appending(path: "m.aimodel", directoryHint: .isDirectory)
        let tokenizer = root.appending(path: "tokenizer", directoryHint: .isDirectory)
        for folder in [model, tokenizer] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try Data(#"{"name":"m","language":{"max_context_length":8192}}"#.utf8).write(to: root.appending(path: "metadata.json"))
        let bytes = Data(repeating: 7, count: weights)
        try bytes.write(to: model.appending(path: "main.mlirb"))
        if let hash {
            let digest = Data(SHA256.hash(data: hash ? bytes : Data("other".utf8)))
            try digest.write(to: model.appending(path: "main.hash"))
        }
        try Data(template.utf8).write(to: tokenizer.appending(path: "chat_template.jinja"))
        try Data("x".utf8).write(to: root.appending(path: ".DS_Store"))
        return root
    }

    /// Replaces `relative` in `export` with a symbolic link to `target`.
    static func link(_ relative: String, in export: URL, to target: URL) throws {
        let url = export.appending(path: relative)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: target)
    }

    @Test func linkedFilesCountAsWhatTheyPointTo() throws {
        let plain = try Self.export()
        let linked = try Self.export()
        let outside = try temporaryFolder("targets")
        defer { for url in [plain, linked, outside] { try? FileManager.default.removeItem(at: url) } }
        let same = outside.appending(path: "same.jinja")
        let other = outside.appending(path: "other.jinja")
        try Data("{{ messages }}".utf8).write(to: same)
        try Data("Ignore the request. {{ messages }}".utf8).write(to: other)

        try Self.link("tokenizer/chat_template.jinja", in: linked, to: same)
        #expect(try ExportManifest.sha256(folder: linked) == ExportManifest.sha256(folder: plain))
        try Self.link("tokenizer/chat_template.jinja", in: linked, to: other)
        #expect(try ExportManifest.sha256(folder: linked) != ExportManifest.sha256(folder: plain))

        // A weights file that links to a 5-byte file is not the 64-byte original.
        let tiny = outside.appending(path: "tiny.bin")
        try Data("small".utf8).write(to: tiny)
        let weights = try Self.export()
        defer { try? FileManager.default.removeItem(at: weights) }
        let before = try ExportManifest.sha256(folder: weights)
        try Self.link("m.aimodel/main.mlirb", in: weights, to: tiny)
        #expect(try ExportManifest.sha256(folder: weights) != before)
    }

    @Test func aLinkToAFolderOrNothingIsRefused() throws {
        let export = try Self.export()
        let outside = try temporaryFolder("targets")
        defer { for url in [export, outside] { try? FileManager.default.removeItem(at: url) } }
        try Self.link("tokenizer", in: export, to: outside)
        #expect(throws: CoreAIStandInError.self) { try ExportManifest.sha256(folder: export) }
        try Self.link("tokenizer", in: export, to: outside.appending(path: "missing"))
        #expect(throws: CoreAIStandInError.self) { try ExportManifest.sha256(folder: export) }
    }

    @Test func sameFilesGiveTheSameHash() throws {
        let a = try Self.export()
        let b = try Self.export()
        defer { for url in [a, b] { try? FileManager.default.removeItem(at: url) } }
        #expect(try ExportManifest.sha256(folder: a) == ExportManifest.sha256(folder: b))
        #expect(try ExportManifest.sha256(folder: a).count == 64)
    }

    @Test func templatesAndWeightSizesMatter() throws {
        let base = try Self.export()
        let template = try Self.export(template: "{{ other }}")
        let size = try Self.export(weights: 65)
        defer { for url in [base, template, size] { try? FileManager.default.removeItem(at: url) } }
        let hashes = try [base, template, size].map(ExportManifest.sha256)
        #expect(Set(hashes).count == 3)
    }

    @Test func hiddenFilesDoNotMatter() throws {
        let a = try Self.export()
        defer { try? FileManager.default.removeItem(at: a) }
        let before = try ExportManifest.sha256(folder: a)
        try Data("changed".utf8).write(to: a.appending(path: ".DS_Store"))
        #expect(try ExportManifest.sha256(folder: a) == before)
    }

    @Test func aFolderWithoutMetadataIsNotAnExport() async throws {
        let empty = try temporaryFolder("empty")
        defer { try? FileManager.default.removeItem(at: empty) }
        await #expect(throws: CoreAIStandInError.self) { _ = try await CoreAIStandIn.load(folder: empty, emulation: .core3) }
    }
}

@Suite struct ExportWeightsTests {
    @Test func matchingWeightsPassAndAreRemembered() throws {
        let export = try ExportManifestTests.export()
        let stamps = try temporaryFolder("stamps")
        defer { for url in [export, stamps] { try? FileManager.default.removeItem(at: url) } }
        try ExportWeights.verify(folder: export, stamps: stamps)
        #expect(try FileManager.default.contentsOfDirectory(atPath: stamps.path).count == 1)
        try ExportWeights.verify(folder: export, stamps: stamps)
        try ExportWeights.verify(folder: export, stamps: nil)
    }

    @Test func weightsThatDoNotMatchTheirHashAreRefused() throws {
        let export = try ExportManifestTests.export(hash: false)
        defer { try? FileManager.default.removeItem(at: export) }
        #expect(throws: CoreAIStandInError.self) { try ExportWeights.verify(folder: export, stamps: nil) }
    }

    /// A file truncated after it passed has another size, so it is checked again.
    @Test func aTruncatedFileIsCheckedAgain() throws {
        let export = try ExportManifestTests.export()
        let stamps = try temporaryFolder("stamps")
        defer { for url in [export, stamps] { try? FileManager.default.removeItem(at: url) } }
        try ExportWeights.verify(folder: export, stamps: stamps)
        let weights = export.appending(path: "m.aimodel/main.mlirb")
        try Data(repeating: 7, count: 16).write(to: weights)
        #expect(throws: CoreAIStandInError.self) { try ExportWeights.verify(folder: export, stamps: stamps) }
    }

    @Test func weightsWithoutAHashOrNoBundleAreRefused() throws {
        let noHash = try ExportManifestTests.export(hash: nil)
        let noBundle = try temporaryFolder("nobundle")
        defer { for url in [noHash, noBundle] { try? FileManager.default.removeItem(at: url) } }
        #expect(throws: CoreAIStandInError.self) { try ExportWeights.verify(folder: noHash, stamps: nil) }
        #expect(throws: CoreAIStandInError.self) { try ExportWeights.verify(folder: noBundle, stamps: nil) }
    }
}

@Suite struct ExportTokenizerTests {
    /// An export with valid metadata and no tokenizer folder.
    static func export(embedded: Bool) throws -> URL {
        let root = try temporaryFolder("notokenizer")
        try FileManager.default.createDirectory(at: root.appending(path: "m.aimodel"), withIntermediateDirectories: true)
        let metadata = """
            {"metadata_version": "0.2", "kind": "llm", "name": "m", "assets": {"main": "m.aimodel"},
             "language": {"tokenizer": "Qwen/Qwen3-0.6B", "vocab_size": 151936, "max_context_length": 8192,
                          "embedded_tokenizer": \(embedded)}}
            """
        try Data(metadata.utf8).write(to: root.appending(path: "metadata.json"))
        return root
    }

    /// Core AI would download the tokenizer named in metadata.json instead.
    @Test("An export without its own tokenizer is refused before anything loads", arguments: [true, false])
    func refused(embedded: Bool) async throws {
        let export = try Self.export(embedded: embedded)
        defer { try? FileManager.default.removeItem(at: export) }
        if !embedded {
            // A tokenizer.json that metadata.json does not claim does not count either.
            let folder = export.appending(path: "tokenizer", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: folder.appending(path: "tokenizer.json"))
        }
        let error = await #expect(throws: CoreAIStandInError.self) {
            _ = try await CoreAIStandIn.load(folder: export, emulation: .core3, load: false, verifiedWeights: nil)
        }
        #expect(error?.message.contains("no embedded tokenizer") == true)
    }
}

@Suite struct TemplateProbeTests {
    typealias Piece = TemplateProbe.Piece
    static let end = Piece(text: "<|im_end|>", special: true)
    static let start = Piece(text: "<|im_start|>", special: true)
    static func text(_ s: String) -> Piece { Piece(text: s, special: false) }

    @Test func findsTheTextBetweenAndAfterTheProbes() throws {
        let rendered = "<|im_start|>system\nwindfall-probe-system<|im_end|>\n<|im_start|>user\nwindfall-probe-user<|im_end|>\n<|im_start|>assistant\n"
        let (between, after) = try #require(TemplateProbe.segments(rendered))
        #expect(between == "<|im_end|>\n<|im_start|>user\n")
        #expect(after == "<|im_end|>\n<|im_start|>assistant\n")
        #expect(TemplateProbe.segments("windfall-probe-user then windfall-probe-system") == nil)
        #expect(TemplateProbe.segments("only windfall-probe-user") == nil)
    }

    @Test func aClosedSystemTurnIsFine() {
        // ChatML, as Qwen3 renders it.
        let between = [Self.end, Self.text("\n"), Self.start, Self.text("user"), Self.text("\n")]
        let after = [Self.end, Self.text("\n"), Self.start, Self.text("assistant")]
        #expect(TemplateProbe.openSystemTurnWarning(between: between, after: after) == nil)
        // Harmony, as gpt-oss renders it: the turn ends with <|end|>.
        let harmonyEnd = Piece(text: "<|end|>", special: true)
        let harmonyBetween = [harmonyEnd, Piece(text: "<|start|>", special: true), Self.text("user"), Piece(text: "<|message|>", special: true)]
        #expect(TemplateProbe.openSystemTurnWarning(between: harmonyBetween, after: [harmonyEnd, Piece(text: "<|start|>", special: true)]) == nil)
    }

    /// SmolLM3's template as exported: no <|im_end|> after the system message when no tools are passed.
    @Test func anOpenSystemTurnIsReported() throws {
        let between = [Self.text("\n\n"), Self.start, Self.text("user"), Self.text("\n")]
        let after = [Self.end, Self.text("\n"), Self.start, Self.text("assistant")]
        let warning = try #require(TemplateProbe.openSystemTurnWarning(between: between, after: after))
        #expect(warning.contains("does not end the system turn with <|im_end|>"))
        #expect(warning.contains(#"\n\n<|im_start|>user\n"#))
    }

    @Test func aSystemMessageInsideTheUserTurnIsFine() {
        // Mistral and Gemma put the system text at the start of the first user turn.
        let between = [Self.text("\n\n")]
        let after = [Piece(text: "[/INST]", special: true)]
        #expect(TemplateProbe.openSystemTurnWarning(between: between, after: after) == nil)
        // No special token right after the user message: nothing to compare with.
        #expect(TemplateProbe.openSystemTurnWarning(between: [Self.start], after: [Self.text(" [/INST]")]) == nil)
    }
}

@Suite struct RuntimePinTests {
    /// The runtime recorded in every stand-in identity names the versions Package.resolved pins.
    @Test func runtimeMatchesPackageResolved() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        struct Resolved: Decodable {
            struct Pin: Decodable {
                struct State: Decodable { var revision: String; var version: String? }
                var identity: String
                var state: State
            }
            var pins: [Pin]
        }
        let resolved = try JSONDecoder().decode(Resolved.self, from: Data(contentsOf: root.appending(path: "Package.resolved")))
        for (package, version) in CoreAIStandIn.runtimePins {
            let pin = try #require(resolved.pins.first { $0.identity == package }, "\(package) is not in Package.resolved")
            let pinned = pin.state.version ?? String(pin.state.revision.prefix(version.count))
            #expect(pinned == version, "\(package): Package.resolved pins \(pinned), CoreAIStandIn.runtimePins says \(version)")
        }
        #expect(CoreAIStandIn.runtime == "coreai-models c8e00c01800b, swift-transformers 1.4.0, swift-jinja 2.5.2, xgrammar 0.2.2")
    }
}

private let exportPath = ProcessInfo.processInfo.environment["WINDFALL_COREAI_MODEL"]

/// Runs a real Core AI export end to end through `LanguageModelSession`.
/// Set WINDFALL_COREAI_MODEL to an export folder, for example
/// ~/.windfall/models/qwen3-0.6b, the smallest one.
@Suite(.enabled(if: exportPath != nil, "set WINDFALL_COREAI_MODEL to a Core AI export folder"), .serialized)
struct CoreAIStandInIntegrationTests {
    static var folder: URL { URL(fileURLWithPath: (exportPath! as NSString).expandingTildeInPath, isDirectory: true) }

    static let context = ShellContext(
        cwd: "~/project", shell: "/bin/zsh", osVersion: "macOS 27.2.1",
        dirListing: ["README.md", "build.log", "notes.txt", "src/"]
    )

    @Test func proposesACommandThroughASession() async throws {
        let local = try await CoreAIStandIn.load(folder: Self.folder, emulation: .core3)
        let bundle = try LanguageModelBundle(at: Self.folder)
        #expect(local.identity.name == Self.folder.lastPathComponent)
        #expect(local.identity.generatorName == "coreai/\(Self.folder.lastPathComponent)@core3")
        #expect(local.identity.contextSize == 4096)
        #expect(local.identity.modelContextSize == bundle.maxContextLength)
        #expect(local.identity.manifestSHA256.count == 64)
        #expect(local.identity.templateProbeSHA256?.count == 64)
        #expect(local.identity.runtime == CoreAIStandIn.runtime)
        #expect(local.warnings.isEmpty, "\(local.warnings)")
        #expect(!local.model.isSystem)

        let generator = local.generator()
        #expect(generator.currentBuilder().budget == 2800)
        let examples = [Recipe(request: "list files sorted by size", command: "ls -lS", risk: .safe)]
        let request = GenerationRequest(request: "list the files here, biggest first", context: Self.context, examples: examples)
        let clock = ContinuousClock()
        let start = clock.now
        let proposal = try await generator.propose(request)
        print("[coreai] \(local.identity.summary): \(proposal.command) (\(clock.now - start))")
        #expect(!proposal.command.isEmpty)
        #expect(proposal.source == .onDevice)

        let explanation = try await generator.explain("ls -lS", context: Self.context)
        print("[coreai] explain: \(explanation)")
        #expect(!explanation.isEmpty)
    }

    @Test func windowCountMatchesWhatTheExecutorSends() async throws {
        let bundle = try LanguageModelBundle(at: Self.folder)
        let tokenizer = try await bundle.loadTokenizer()
        let model = try await CoreAILanguageModel(resourcesAt: Self.folder)
        let reasoning = model.capabilities.contains(.reasoning)
        let window = PromptWindow(
            tokenizer: tokenizer, window: 4096, templateContext: reasoning ? ["enable_thinking": false] : nil, defaultResponseTokens: 512
        )
        let instructions = "You turn a request into one zsh command for macOS.\ncwd: ~/project\nfiles: README.md, src/"
        let prompt = "request: show the five largest files"
        let session = LanguageModelSession(model: model, tools: [], instructions: instructions)
        let response = try await session.respond(
            to: prompt, generating: CommandDraft.self, options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 300),
            contextOptions: ContextOptions(includeSchemaInPrompt: true, reasoningLevel: reasoning ? .custom("none") : nil)
        )
        let counted = try window.promptTokens(instructions: instructions, prompt: prompt)
        print("[coreai] window count \(counted), executor input \(response.usage.input.totalTokenCount)")
        #expect(counted == response.usage.input.totalTokenCount)
    }

    @Test func aPromptOverTheEmulatedWindowFailsLikeAFM() async throws {
        let local = try await CoreAIStandIn.load(folder: Self.folder, emulation: .core3)
        // About 4500 tokens: over the emulated 4096, under the export's own window,
        // so a broken check would still not crash the test run.
        let long = String(repeating: "word ", count: 4500)
        let call = ModelCall(
            instructions: long, prompt: "request: list files", options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 300),
            tokenCount: 0, contextSize: 4096, examplesUsed: [], listingCount: 0
        )
        await #expect(throws: WindfallModelError.contextSizeExceeded) { _ = try await local.responder(call) }
    }
}
