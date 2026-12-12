import Foundation
import FoundationModels
import WindfallModel

/// On-disk cache of on-device answers, for `windfall eval --cache [DIR]`.
///
/// The key covers the instructions, the prompt, the sampling options and
/// response cap, the response schema, the OS build, the model variant and
/// the context size. Greedy output is stable only for one OS build and model
/// asset, and Apple offers no pinning, so a change in any of them is a miss
/// rather than a stale answer. Random sampling without a seed is never cached.
/// On a windfall-lab stand-in the key also covers the stand-in's identity
/// (export, manifest hash, emulation, reasoning, chat template probe and
/// Core AI runtime), so two stand-ins never share an entry. On the system
/// model that part is absent and the key is the one it always was. A
/// stand-in's random sampling is never cached either, seed or not: Core AI
/// keeps only the temperature from `GenerationOptions` and drops the seed.
///
/// A call that asks which example the command adapts (`ModelCall.labelledExamples`,
/// `HarnessFeatures.exampleChoice`) keys on the hash of its own schema, with
/// its n allowed choices, in place of the usual one; every other call keys as before.
///
/// Under `HarnessFeatures.sessionRetry` a retry sent as the next turn of a
/// session (`SessionUse.continues`) also keys on every earlier turn of that
/// session, prompt and answer, so its key never equals a fresh call's, and
/// a fresh-session retry never reads its answer or the reverse. A first
/// attempt and a fallback retry are the fresh calls the switch-off path
/// makes, and key as those do.
///
/// Layout: one JSON file per key, `DIR/<first two hex digits>/<key>.json`.
struct ResponseCache: Sendable {
    let directory: URL
    let osBuild: String
    let modelVariant: String
    /// `localModelTag` of a windfall-lab stand-in, nil on the system model.
    var localModel: String? = nil

    /// SHA-256 of a stand-in's whole identity.
    static func localModelTag(_ identity: LocalModelIdentity) -> String {
        EvalHash.sha256(json: identity)
    }

    /// Bump when the key or entry layout changes, so old entries miss.
    static let formatVersion = 1
    static let schemaSHA256 = EvalHash.sha256(OnDeviceGenerator.commandSchemaJSON)

    /// The hash of the schema a call asks for: `ExampleChoice.schemaJSON(count:)`
    /// when it labels examples, `schemaSHA256` otherwise.
    static func schemaSHA256(for call: ModelCall) -> String {
        call.labelledExamples.isEmpty ? schemaSHA256 : EvalHash.sha256(ExampleChoice.schemaJSON(count: call.labelledExamples.count))
    }

    private struct KeyMaterial: Encodable {
        var format: Int
        var instructions: String
        var prompt: String
        var sampling: SamplingSettings
        var maximumResponseTokens: Int
        var schemaSHA256: String
        var osBuild: String
        var modelVariant: String
        var contextSize: Int
        /// Left out of the JSON when nil, so system model keys do not change.
        var localModel: String?
        /// "text" for a plain-text call (an answer case's `wf ?` prompt); nil,
        /// and left out, for a structured command call, so those keys do not change.
        var output: String?
        /// The earlier turns of the session a same-session retry continues,
        /// the opening one first. Nil, and left out, for every other call.
        var sessionTurns: [TurnMaterial]?
    }

    /// One earlier turn of a session, as a same-session retry's key holds it.
    private struct TurnMaterial: Encodable {
        var prompt: String
        var answer: RawDraft
    }

    /// True when the same prompt always gets the same answer from this
    /// cache's model. A stand-in repeats only when greedy, because Core AI
    /// ignores the seed (see `EvalCommand.standInSamplingWarning`).
    func isRepeatable(_ sampling: SamplingSettings) -> Bool {
        localModel == nil ? sampling.isRepeatable : sampling.greedy
    }

    /// The cache key for a call, or nil when the call must not be cached:
    /// its sampling is not repeatable, or its options are not the ones `sampling` describes.
    /// - Parameter text: true for a plain-text call, whose key never equals a command call's.
    func key(for call: ModelCall, sampling: SamplingSettings, text: Bool = false) -> String? {
        guard isRepeatable(sampling), call.options == sampling.generationOptions() else { return nil }
        return EvalHash.sha256(json: KeyMaterial(
            format: Self.formatVersion, instructions: call.instructions, prompt: call.prompt,
            sampling: sampling, maximumResponseTokens: OnDeviceGenerator.maximumResponseTokens,
            schemaSHA256: Self.schemaSHA256(for: call), osBuild: osBuild, modelVariant: modelVariant,
            contextSize: call.contextSize, localModel: localModel, output: text ? "text" : nil,
            sessionTurns: call.sessionUse == .continues ? call.session?.turns.map { TurnMaterial(prompt: $0.prompt, answer: $0.draft) } : nil
        ))
    }

    /// One stored answer.
    struct Entry: Codable, Sendable {
        var key: String
        var draft: RawDraft?
        /// The answer of a plain-text call.
        var text: String?
        var error: CachedModelError?
        /// The unparsed output of a parsing failure.
        var rawContent: String?
        /// How long the live call took.
        var seconds: Double
        var createdAt: String
        var osBuild: String
        var modelVariant: String
        var contextSize: Int
        var localModel: String?
        var instructionsSHA256: String
        var promptSHA256: String

        init(key: String, call: ModelCall, draft: RawDraft?, error: CachedModelError?, seconds: Double, environment: ResponseCache) {
            self.key = key
            self.draft = draft
            self.error = error
            self.seconds = seconds
            createdAt = ISO8601DateFormatter().string(from: Date())
            osBuild = environment.osBuild
            modelVariant = environment.modelVariant
            localModel = environment.localModel
            contextSize = call.contextSize
            instructionsSHA256 = EvalHash.sha256(call.instructions)
            promptSHA256 = EvalHash.sha256(call.prompt)
        }
    }

    func url(for key: String) -> URL {
        directory.appending(path: String(key.prefix(2)), directoryHint: .isDirectory).appending(path: key + ".json")
    }

    /// The entry for a key, or nil on a miss or an unreadable file.
    func load(_ key: String) -> Entry? {
        guard let data = try? Data(contentsOf: url(for: key)),
              let entry = try? JSONDecoder().decode(Entry.self, from: data),
              entry.key == key else { return nil }
        return entry
    }

    /// Writes an entry. A failed write only costs a later miss, so it is ignored.
    func store(_ entry: Entry) {
        let target = url(for: entry.key)
        try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? EvalHash.canonicalJSON(entry) else { return }
        try? data.write(to: target, options: .atomic)
    }
}

/// A model error that repeats for the same prompt and is safe to replay.
///
/// Guardrail, refusal, context-size, language and parsing failures come
/// from the prompt and the greedy tokens, so they repeat. Rate limits,
/// concurrent requests, missing assets, timeouts and cancellation are passing
/// conditions and are never cached. The replayed error carries the original
/// message, so the verdict text is the same.
struct CachedModelError: Codable, Sendable, Hashable {
    /// "guardrailViolation", "refusal", "contextSizeExceeded", "unsupportedLanguage" or "generic".
    var kind: String
    /// The message of a generic error, such as a parsing failure.
    var detail: String?

    /// - Parameters:
    ///   - mapped: the error as `OnDeviceGenerator.mapError` maps it.
    ///   - raw: the error the responder threw, checked for generation errors the mapping leaves generic.
    init?(mapped: WindfallModelError, raw: any Error) {
        switch mapped {
        case .guardrailViolation: kind = "guardrailViolation"
        case .refusal: kind = "refusal"
        case .contextSizeExceeded: kind = "contextSizeExceeded"
        case .unsupportedLanguage: kind = "unsupportedLanguage"
        case .generic(let message) where Self.repeats(raw):
            kind = "generic"
            detail = message
        default: return nil
        }
    }

    /// True for a structured-output parsing failure: greedy decoding gives
    /// the same unparsable tokens for the same prompt. `WindfallModelError`
    /// maps it to a generic error, so the raw error is checked here.
    static func repeats(_ error: any Error) -> Bool {
        error is GeneratedContent.ParsingError
    }

    var error: WindfallModelError {
        switch kind {
        case "guardrailViolation": .guardrailViolation
        case "refusal": .refusal
        case "contextSizeExceeded": .contextSizeExceeded
        case "unsupportedLanguage": .unsupportedLanguage
        default: .generic(detail ?? "cached model error")
        }
    }
}
