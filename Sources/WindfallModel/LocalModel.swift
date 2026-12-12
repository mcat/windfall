import Foundation
import FoundationModels

/// Which AFM 3 model's context window a stand-in model pretends to have,
/// for `windfall-lab --emulate`.
///
/// The window sets the prompt budget through ``PromptBudget``, and a call
/// whose prompt plus response cap does not fit in it fails the way AFM's
/// would, with `contextSizeExceeded`.
public enum ContextEmulation: String, Sendable, Hashable, CaseIterable, Codable {
    /// AFM 3 Core: 4096 tokens, budget 2800.
    case core3
    /// AFM 3 Core Advanced: 8192 tokens, budget 6896.
    case coreAdvanced = "core-advanced"
    /// The stand-in's own window.
    case none

    /// The emulated window, or nil for `none`.
    public var fixedWindow: Int? {
        switch self {
        case .core3: 4096
        case .coreAdvanced: 8192
        case .none: nil
        }
    }

    /// The window to use for a stand-in whose own window is `modelWindow`.
    /// Throws when the stand-in cannot hold the emulated window, or holds
    /// less than 4096 tokens, the smallest window an AFM 3 model has.
    public func window(modelWindow: Int) throws -> Int {
        let window = fixedWindow ?? modelWindow
        guard modelWindow >= PromptBudget.fallbackContextSize else {
            throw ContextEmulationError(
                "the model's window is \(modelWindow) tokens, below the \(PromptBudget.fallbackContextSize) of the smallest AFM 3 model. "
                    + "Export it with --max-context-length 4096 or more")
        }
        guard window <= modelWindow else {
            throw ContextEmulationError(
                "--emulate \(rawValue) needs a \(window)-token window and the model has \(modelWindow). "
                    + "Export it with --max-context-length \(window) or more, or use --emulate none")
        }
        return window
    }

    /// Instructions plus prompt budget for a stand-in whose own window is `modelWindow`.
    public func budget(modelWindow: Int) throws -> Int {
        PromptBudget.forContextSize(try window(modelWindow: modelWindow))
    }
}

/// A stand-in model whose window cannot hold the emulated one.
public struct ContextEmulationError: Error, Sendable, Hashable, LocalizedError {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Whether windfall turns a stand-in's reasoning off, for `windfall-lab --reasoning`.
public enum LocalReasoning: String, Sendable, Hashable, CaseIterable, Codable {
    /// Off, as on AFM 3 Core, which has no reasoning. For a model with a
    /// reasoning mode every call sends `ContextOptions(reasoningLevel: .custom("none"))`,
    /// which Core AI turns into `enable_thinking=false` in the chat template.
    case off
    /// Leave the model's chat template default. Guided calls still cannot
    /// reason, since the grammar forces JSON from the first token, but the
    /// template and so the prompt differ.
    case model
}

/// What makes one stand-in run differ from another, for run fingerprints
/// and cache keys. Weights are covered through the export's own manifest
/// files and the weight files' names and sizes; the loader checks their
/// bytes against the export's `main.hash`.
public struct LocalModelIdentity: Codable, Sendable, Hashable {
    /// "coreai".
    public var backend: String
    /// The export folder's name, for example "qwen3-4b".
    public var name: String
    /// SHA-256 over the export's metadata, tokenizer and config files, and
    /// the relative path and size of each large file.
    public var manifestSHA256: String
    /// The emulation mode's raw value: "core3", "core-advanced" or "none".
    public var emulate: String
    /// The window the prompt budget is derived from.
    public var contextSize: Int
    /// The export's own window.
    public var modelContextSize: Int
    /// "off" (turned off by windfall), "model" (the template default) or
    /// "none" (the model has no reasoning mode).
    public var reasoning: String
    /// False when the response schema and its guide text never reach the
    /// model, only the grammar that constrains its output. AFM sees both.
    public var schemaInPrompt: Bool
    /// The Hugging Face id the export records.
    public var source: String?
    /// The compression the export records, for example "4bit".
    public var compression: String?
    /// SHA-256 of the token ids the chat template gives for a fixed system
    /// and user message, rendered at load with the template arguments every
    /// call uses. It covers what the manifest cannot: values the template
    /// computes when it runs, such as the date SmolLM3 puts in its system
    /// turn, and the Jinja runtime that renders it.
    public var templateProbeSHA256: String?
    /// The packages that render the template, build the grammar and sample,
    /// for example "coreai-models c8e00c01800b, swift-transformers 1.4.0".
    public var runtime: String?

    public init(
        backend: String, name: String, manifestSHA256: String, emulate: String, contextSize: Int, modelContextSize: Int,
        reasoning: String, schemaInPrompt: Bool, source: String? = nil, compression: String? = nil,
        templateProbeSHA256: String? = nil, runtime: String? = nil
    ) {
        self.backend = backend
        self.name = name
        self.manifestSHA256 = manifestSHA256
        self.emulate = emulate
        self.contextSize = contextSize
        self.modelContextSize = modelContextSize
        self.reasoning = reasoning
        self.schemaInPrompt = schemaInPrompt
        self.source = source
        self.compression = compression
        self.templateProbeSHA256 = templateProbeSHA256
        self.runtime = runtime
    }

    /// The generator name in run files, for example "coreai/qwen3-4b@core3".
    public var generatorName: String { "\(backend)/\(name)@\(emulate)" }

    /// The model variant in run files, for example "coreai/qwen3-4b".
    public var variant: String { "\(backend)/\(name)" }

    /// One line for reports.
    public var summary: String {
        var parts = ["\(variant) (manifest \(manifestSHA256.prefix(12))"]
        if let source { parts.append(source) }
        if let compression { parts.append(compression) }
        return parts.joined(separator: ", ") + ")"
            + ", emulate \(emulate), window \(contextSize) of \(modelContextSize), reasoning \(reasoning)"
            + (schemaInPrompt ? "" : ", schema not in prompt")
            + (templateProbeSHA256.map { ", template \($0.prefix(12))" } ?? "")
    }
}

/// A stand-in for the system model: another `LanguageModel` with the token
/// counter and window the prompt builder uses for it. windfall-lab makes
/// one; the default windfall binary never does.
public struct LocalModel: Sendable {
    public var identity: LocalModelIdentity
    public var model: SessionModel
    /// The stand-in's own tokenizer, or an estimate.
    public var counter: any TokenCounting
    /// Problems found at load that do not stop the model from running,
    /// such as a chat template that leaves the system turn open.
    public var warnings: [String]

    public init(identity: LocalModelIdentity, model: SessionModel, counter: any TokenCounting, warnings: [String] = []) {
        self.identity = identity
        self.model = model
        self.counter = counter
        self.warnings = warnings
    }

    /// The window the budget is derived from: the emulated one.
    public var contextSize: Int { identity.contextSize }

    /// A generator on this model, with the system generator's options and response cap.
    public func generator() -> OnDeviceGenerator {
        let window = contextSize
        return OnDeviceGenerator(model: model, name: identity.generatorName, counter: counter, contextSize: { window })
    }

    /// The live responder for this model.
    public var responder: OnDeviceGenerator.Responder { OnDeviceGenerator.responder(for: model) }
}
