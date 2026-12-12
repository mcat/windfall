import Foundation
import FoundationModels
import WindfallKit

/// The on-device model's answer before cleanup.
public struct RawDraft: Sendable, Hashable, Codable {
    public var command: String
    public var explanation: String
    /// The example the command adapts, "1" to n or "none", when the call
    /// asked for it (`ModelCall.labelledExamples`, `ExampleChoice`). Nil, and
    /// absent from a cache entry, otherwise.
    public var basedOnExample: String?

    public init(command: String, explanation: String, basedOnExample: String? = nil) {
        self.command = command
        self.explanation = explanation
        self.basedOnExample = basedOnExample
    }
}

/// One assembled call to the on-device model: what is sent and what shaped it.
///
/// `OnDeviceGenerator` builds it and hands it to its responder. The eval
/// replaces the responder to trace and cache calls.
public struct ModelCall: Sendable {
    public var instructions: String
    public var prompt: String
    public var options: GenerationOptions
    /// Token count of instructions plus prompt, as measured by the builder's counter.
    public var tokenCount: Int
    /// The context window the token budget was derived from.
    public var contextSize: Int
    /// The examples that survived budget trimming, in prompt order.
    public var examplesUsed: [Recipe]
    /// How many listing entries made it into the instructions.
    public var listingCount: Int
    /// The examples the prompt labels "Example 1:" to "Example n:", in label
    /// order, when the call asks which one the command adapts
    /// (`HarnessFeatures.exampleChoice`). The responder then asks for
    /// `ExampleChoice.schema(count:)` with n of them. Empty otherwise, and the
    /// call uses the usual `CommandDraft` schema.
    public var labelledExamples: [Recipe]
    /// The session the call opens or continues (`HarnessFeatures.sessionRetry`,
    /// `CommandSession`). Nil, as always, with the switch off: the responder
    /// then opens a session for the call alone.
    public var session: CommandSession?
    /// How the call uses `session`. Nil when `session` is.
    public var sessionUse: SessionUse?

    public init(
        instructions: String, prompt: String, options: GenerationOptions, tokenCount: Int,
        contextSize: Int, examplesUsed: [Recipe], listingCount: Int, labelledExamples: [Recipe] = []
    ) {
        self.instructions = instructions
        self.prompt = prompt
        self.options = options
        self.tokenCount = tokenCount
        self.contextSize = contextSize
        self.examplesUsed = examplesUsed
        self.listingCount = listingCount
        self.labelledExamples = labelledExamples
    }
}

/// Sampling settings in a plain form that can be stored, compared and hashed.
///
/// `GenerationOptions` is opaque, so the eval describes sampling with this
/// type and turns it into options with `generationOptions`.
public struct SamplingSettings: Sendable, Hashable, Codable {
    /// Greedy decoding. The other fields are ignored when true.
    public var greedy: Bool
    public var temperature: Double?
    /// Sample from the k most likely tokens.
    public var topK: Int?
    /// Sample from the smallest set of tokens whose probability reaches this.
    public var topP: Double?
    public var seed: UInt64?

    public init(greedy: Bool = true, temperature: Double? = nil, topK: Int? = nil, topP: Double? = nil, seed: UInt64? = nil) {
        self.greedy = greedy
        self.temperature = temperature
        self.topK = topK
        self.topP = topP
        self.seed = seed
    }

    /// What windfall uses today.
    public static let standard = SamplingSettings()

    /// The options to send. With neither topK nor topP, random sampling uses
    /// the whole distribution (probability threshold 1).
    public func generationOptions(maximumResponseTokens: Int = OnDeviceGenerator.maximumResponseTokens) -> GenerationOptions {
        if greedy {
            return GenerationOptions(samplingMode: .greedy, maximumResponseTokens: maximumResponseTokens)
        }
        let mode: GenerationOptions.SamplingMode = if let topK {
            .random(top: topK, seed: seed)
        } else {
            .random(probabilityThreshold: topP ?? 1.0, seed: seed)
        }
        return GenerationOptions(samplingMode: mode, temperature: temperature, maximumResponseTokens: maximumResponseTokens)
    }

    /// True when the same prompt always gets the same answer on one OS build.
    public var isRepeatable: Bool { greedy || seed != nil }
}
