import Foundation
import FoundationModels
import WindfallKit

/// The structured answer the on-device model fills in.
@Generable
struct CommandDraft {
    @Guide(description: "One zsh command line for macOS. No prose, no backticks, no leading $.")
    var command: String

    @Guide(description: "One short sentence saying what the command does.")
    var explanation: String
}

/// Proposes commands with a local model: Apple's on-device model
/// (`SystemLanguageModel.default`) unless `model` names another one.
///
/// Every call uses a fresh session, so there is no hidden history between
/// requests. Sampling is greedy for repeatable answers. Under
/// `HarnessFeatures.sessionRetry` a retry is the exception: it continues the
/// session of the attempt it follows (OnDeviceGenerator+Session.swift).
public struct OnDeviceGenerator: CommandGenerating {
    /// "on-device" for the system model. windfall-lab names its stand-ins,
    /// for example "coreai/qwen3-4b@core3".
    public var name = "on-device"
    /// The model sessions are opened on. `.system` unless windfall-lab sets
    /// another. `propose` goes through `responder`, so set that to
    /// `responder(for:)` the new model too, as `init(model:...)` does.
    public var model: SessionModel = .system
    public var builder: PromptBuilder
    public var options: GenerationOptions
    /// A fixed budget, or nil to derive one from the model's context window on every call.
    public var fixedBudget: Int?
    /// Reports the model's current context window. Injected so tests can fake it.
    public var contextSize: @Sendable () -> Int
    /// Sends one assembled call to the model. The default is `liveResponder`.
    /// The eval swaps it to trace and cache calls.
    public var responder: Responder = OnDeviceGenerator.liveResponder
    /// Sends one plain-text call (an answer about output, `wf ?`). Nil sends
    /// it to `model` directly. The eval sets it to trace and cache answers.
    public var textResponder: TextResponder?

    /// Sends a call and returns the raw draft.
    public typealias Responder = @Sendable (ModelCall) async throws -> RawDraft
    /// Sends a call and returns the model's text.
    public typealias TextResponder = @Sendable (ModelCall) async throws -> String

    /// Response cap for command proposals and explanations.
    public static let maximumResponseTokens = 300

    /// - Parameters:
    ///   - budget: token limit for instructions plus prompt. Leave it nil to
    ///     use `PromptBudget.forContextSize` with the model's window, read on
    ///     every call (2800 on a 4096-token model, 6896 on an 8192-token one).
    ///   - counter: token counter; defaults to the model's own tokenizer.
    ///   - contextSize: the model's context window; defaults to `SystemLanguageModel.default.contextSize`.
    public init(
        budget: Int? = nil,
        counter: any TokenCounting = SystemTokenCounter(),
        contextSize: @escaping @Sendable () -> Int = { SystemLanguageModel.default.contextSize }
    ) {
        self.fixedBudget = budget
        self.contextSize = contextSize
        self.builder = PromptBuilder(counter: counter, budget: budget ?? PromptBudget.forContextSize(PromptBudget.fallbackContextSize))
        self.options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: Self.maximumResponseTokens)
    }

    /// A generator on another language model, with the same options and
    /// response cap as the system one.
    /// - Parameters:
    ///   - contextSize: the window the budget is derived from. A stand-in
    ///     for an AFM model reports the window of the model it stands in for.
    public init(
        model: SessionModel, name: String, budget: Int? = nil, counter: any TokenCounting,
        contextSize: @escaping @Sendable () -> Int
    ) {
        self.init(budget: budget, counter: counter, contextSize: contextSize)
        self.model = model
        self.name = name
        self.responder = Self.responder(for: model)
    }

    /// The prompt builder with the budget for this call.
    func currentBuilder() -> PromptBuilder {
        budgetedBuilder(window: contextSize())
    }

    /// The prompt builder with the budget for a context window.
    func budgetedBuilder(window: Int) -> PromptBuilder {
        var current = builder
        current.budget = fixedBudget ?? PromptBudget.forContextSize(window)
        return current
    }

    /// Proposes a command. With `exampleChoice` on in the builder's
    /// features, the prompt labels its examples and the call asks which one
    /// the command adapts (`ExampleChoice`); the proposal does not carry the
    /// answer, which only the eval's responder records. With `sessionRetry`
    /// on, see `proposeInSession`.
    public func propose(_ request: GenerationRequest) async throws -> Proposal {
        do {
            if builder.features.sessionRetry { return try await proposeInSession(request) }
            let call = try await commandCall(for: request)
            return try proposal(from: try await responder(call), examples: call.examplesUsed)
        } catch {
            throw WindfallModelError.from(error)
        }
    }

    /// The call for a command proposal in a fresh session, with the budget
    /// for the window read now.
    func commandCall(for request: GenerationRequest) async throws -> ModelCall {
        let window = contextSize()
        let current = budgetedBuilder(window: window)
        let assembled = try await current.commandPrompt(for: request, labelsExamples: current.features.exampleChoice)
        return ModelCall(
            instructions: assembled.instructions, prompt: assembled.prompt, options: options,
            tokenCount: assembled.tokenCount, contextSize: window,
            examplesUsed: assembled.examplesUsed, listingCount: assembled.listingCount,
            labelledExamples: assembled.labelledExamples
        )
    }

    /// The proposal for a model answer: the command after cleanup, which
    /// must not be empty, and the explanation trimmed.
    func proposal(from draft: RawDraft, examples: [Recipe], session: CommandSession? = nil) throws -> Proposal {
        let command = OutputCleanup.command(draft.command)
        guard !command.isEmpty else { throw WindfallModelError.malformedResponse("empty command") }
        var proposal = Proposal(
            command: command,
            explanation: draft.explanation.trimmingCharacters(in: .whitespacesAndNewlines),
            source: .onDevice,
            examplesUsed: examples
        )
        proposal.session = session.map { SessionHandle($0) }
        return proposal
    }

    /// Opens a fresh session on `SystemLanguageModel.default` and asks for a
    /// `CommandDraft`. Throws `modelUnavailable` first when the model can't run.
    public static let liveResponder: Responder = responder(for: .system)

    /// Opens a fresh session on `model` and asks for a `CommandDraft`, or for
    /// `ExampleChoice.schema(count:)` when the call labels its examples. On
    /// the system model it first throws `modelUnavailable` when the model can't run.
    /// A call with a `session` (`HarnessFeatures.sessionRetry`) is sent in
    /// that session instead, which keeps it for the next turn.
    public static func responder(for model: SessionModel) -> Responder {
        { call in
            if model.isSystem { try requireAvailable() }
            if let session = call.session { return try await session.respond(call, on: model) }
            return try await model.draft(instructions: call.instructions, prompt: call.prompt, options: call.options,
                                         exampleChoices: call.labelledExamples.count)
        }
    }

    /// Opens a fresh session on `model` and asks for plain text, as `answer` does without a `textResponder`.
    public static func textResponder(for model: SessionModel) -> TextResponder {
        { call in
            if model.isSystem { try requireAvailable() }
            return try await model.text(instructions: call.instructions, prompt: call.prompt, options: call.options)
        }
    }

    /// Maps any error from a responder to the error `propose` would throw.
    /// The eval uses it to tell repeatable errors (guardrail, refusal) from passing ones.
    public static func mapError(_ error: any Error) -> WindfallModelError {
        WindfallModelError.from(error)
    }

    /// The JSON form of the structured output schema, so a cache key or run
    /// fingerprint changes when the schema or its guides change.
    public static var commandSchemaJSON: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(CommandDraft.generationSchema) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    public func explain(_ text: String, context: ShellContext) async throws -> String {
        if model.isSystem { try Self.requireAvailable() }
        do {
            let assembled = try await currentBuilder().explainPrompt(for: text, context: context)
            let content = try await model.text(instructions: assembled.instructions, prompt: assembled.prompt, options: options)
            return OutputCleanup.lines(content, max: 6)
        } catch {
            throw WindfallModelError.from(error)
        }
    }

    static func requireAvailable() throws {
        if case .unavailable(let reason) = status() {
            throw WindfallModelError.modelUnavailable(reason)
        }
    }
}
