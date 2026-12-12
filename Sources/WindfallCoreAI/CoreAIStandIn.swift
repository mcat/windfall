import CoreAILanguageModels
import Foundation
import FoundationModels
import WindfallModel

/// Loads a Core AI export (made with `uv run coreai.llm.export` from
/// apple/coreai-models) as a stand-in for the system model.
///
/// What differs from AFM, and what windfall does about it:
/// - Window: AFM reports its own. A stand-in uses the window of the model it
///   emulates, and `PromptWindow` refuses calls that would not fit it.
/// - Tokens: counted with the export's embedded tokenizer, not AFM's.
/// - Reasoning: AFM 3 Core has none. A model that has a reasoning mode gets
///   it turned off on every call unless `reasoning` is `.model`.
/// - Schema: Core AI constrains the output with a grammar built from the
///   schema but never shows the schema or its guide text to the model.
/// - Sampling: Core AI reads only the temperature from `GenerationOptions`.
///   Greedy calls match AFM's. With a temperature it samples from every
///   token with no seed; top-k, top-p and the seed have no effect.
/// - Files: everything comes from the export folder. A folder without its
///   own tokenizer is refused, because Core AI would quietly download one
///   from Hugging Face, and weights that do not match `main.hash` are
///   refused, because Core AI would run its compiled copy of the real ones.
public enum CoreAIStandIn {
    /// The packages that render the chat template, build the grammar and
    /// sample, as `Package.resolved` pins them. A test keeps this list in
    /// step with `Package.resolved`, and it goes into the identity, so
    /// moving a pin changes cache keys and run fingerprints.
    public static let runtimePins: [(package: String, version: String)] = [
        ("coreai-models", "c8e00c01800b"),
        ("swift-transformers", "1.4.0"),
        ("swift-jinja", "2.5.2"),
        ("xgrammar", "0.2.2"),
    ]

    /// `runtimePins` as one line, for example "coreai-models c8e00c01800b, swift-transformers 1.4.0, ...".
    public static var runtime: String {
        runtimePins.map { "\($0.package) \($0.version)" }.joined(separator: ", ")
    }

    /// - Parameters:
    ///   - folder: the export folder, the one that holds `metadata.json`.
    ///   - load: load the engine now, so the first call is not slowed by it.
    ///   - verifiedWeights: where to remember weights that matched their hash, see `ExportWeights`.
    public static func load(
        folder: URL, emulation: ContextEmulation, reasoning: LocalReasoning = .off, load: Bool = true,
        verifiedWeights: URL? = ExportWeights.defaultStamps
    ) async throws -> LocalModel {
        let metadata = folder.appending(path: "metadata.json")
        guard FileManager.default.fileExists(atPath: metadata.path) else {
            throw CoreAIStandInError("\(folder.path) is not a Core AI export: it has no metadata.json")
        }
        let bundle = try LanguageModelBundle(at: folder)
        // Without it, Core AI downloads the tokenizer and chat template named
        // in metadata.json from Hugging Face, which no identity records.
        guard bundle.hasEmbeddedTokenizer else {
            throw CoreAIStandInError(
                "\(folder.path) has no embedded tokenizer (tokenizer/tokenizer.json with embedded_tokenizer true in metadata.json); re-export it")
        }
        let window = try emulation.window(modelWindow: bundle.maxContextLength)
        let manifest = try ExportManifest.sha256(folder: folder)
        try ExportWeights.verify(folder: folder, stamps: verifiedWeights)
        let model = try await CoreAILanguageModel(resourcesAt: folder)
        if load { try await model.load() }
        // Before the engine loads, Core AI assumes guided generation works.
        guard model.capabilities.contains(.guidedGeneration) else {
            throw CoreAIStandInError("\(bundle.name) does not support guided generation, which windfall needs")
        }
        let tokenizer = try await bundle.loadTokenizer()

        let hasReasoning = model.capabilities.contains(.reasoning)
        let turnedOff = hasReasoning && reasoning == .off
        let level: ContextOptions.ReasoningLevel? = turnedOff ? .custom("none") : nil
        // Core AI turns `.custom("none")` into this chat template argument.
        let templateContext: [String: any Sendable]? = turnedOff ? ["enable_thinking": false] : nil
        let guardrail = PromptWindow(
            tokenizer: tokenizer, window: window, templateContext: templateContext,
            defaultResponseTokens: hasReasoning ? 2048 : 512
        )
        let probe = try TemplateProbe(tokenizer: tokenizer, templateContext: templateContext)
        let check: SessionModel.Check = { instructions, prompt, cap in
            try guardrail.check(instructions: instructions, prompt: prompt, maximumResponseTokens: cap)
        }

        let info = try? JSONDecoder().decode(ExportInfo.self, from: Data(contentsOf: metadata))
        let identity = LocalModelIdentity(
            backend: "coreai", name: folder.standardizedFileURL.lastPathComponent, manifestSHA256: manifest,
            emulate: emulation.rawValue, contextSize: window, modelContextSize: bundle.maxContextLength,
            reasoning: hasReasoning ? reasoning.rawValue : "none", schemaInPrompt: false,
            source: info?.source?.hfModelID, compression: info?.compression,
            templateProbeSHA256: probe.sha256, runtime: runtime
        )
        return LocalModel(
            identity: identity,
            model: .custom(model, reasoningLevel: level, check: check),
            counter: TokenizerCounter(tokenizer: tokenizer),
            warnings: probe.warning.map { [$0] } ?? []
        )
    }

    /// The few fields of `metadata.json` recorded in the identity. A field
    /// of another shape reads as nil instead of failing the load.
    struct ExportInfo: Decodable {
        struct Source: Decodable {
            var hfModelID: String?
            enum CodingKeys: String, CodingKey { case hfModelID = "hf_model_id" }
            init(from decoder: any Decoder) throws {
                hfModelID = try? decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .hfModelID)
            }
        }
        var source: Source?
        var compression: String?
        enum CodingKeys: String, CodingKey { case source, compression }
        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            source = try? c.decode(Source.self, forKey: .source)
            compression = try? c.decode(String.self, forKey: .compression)
        }
    }
}

/// A Core AI export windfall cannot use.
public struct CoreAIStandInError: Error, Sendable, Hashable, LocalizedError {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}
