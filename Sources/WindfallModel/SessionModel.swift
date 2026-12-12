import Foundation
import FoundationModels

/// The language model a generator opens its sessions on.
///
/// `.system` is Apple's on-device model, `SystemLanguageModel.default`. It is
/// the default everywhere and makes exactly the calls windfall always made.
/// windfall-lab passes another `LanguageModel`, such as a Core AI export of
/// an open model, with `custom`.
public struct SessionModel: Sendable {
    /// Runs before every call on a custom model. It throws to stop a call
    /// that must not reach the model, such as a prompt over the window.
    public typealias Check = @Sendable (_ instructions: String, _ prompt: String, _ maximumResponseTokens: Int?) async throws -> Void

    enum Kind: Sendable {
        case system
        case custom(any LanguageModel, reasoningLevel: ContextOptions.ReasoningLevel?, check: Check)
    }

    let kind: Kind

    /// `SystemLanguageModel.default`.
    public static let system = SessionModel(kind: .system)

    /// Another language model.
    /// - Parameters:
    ///   - reasoningLevel: sent as `ContextOptions.reasoningLevel` on every
    ///     call. Nil leaves the model's own default.
    ///   - check: runs before every call, see ``Check``.
    public static func custom(
        _ model: some LanguageModel,
        reasoningLevel: ContextOptions.ReasoningLevel? = nil,
        check: @escaping Check = { _, _, _ in }
    ) -> SessionModel {
        SessionModel(kind: .custom(model, reasoningLevel: reasoningLevel, check: check))
    }

    public var isSystem: Bool {
        if case .system = kind { return true }
        return false
    }

    /// Asks a fresh session for a `CommandDraft`, or, when `exampleChoices`
    /// is above 0, for `ExampleChoice.schema(count: exampleChoices)`: the same
    /// draft with the example the command adapts.
    ///
    /// It runs the functions the first call of a `CommandSession` runs
    /// (`HarnessFeatures.sessionRetry`): a custom model's check, then
    /// `openSession`, then `respond(in:)`. So the switch-off call and the
    /// first attempt with the switch on send the SDK the same call by
    /// construction, on the system model too, which no test can open.
    func draft(instructions: String, prompt: String, options: GenerationOptions, exampleChoices: Int = 0) async throws -> RawDraft {
        try await checkTurn(instructions: instructions, history: [], prompt: prompt, maximumResponseTokens: options.maximumResponseTokens)
        let session = openSession(instructions: instructions)
        return try await respond(in: session, prompt: prompt, options: options, exampleChoices: exampleChoices).draft
    }

    /// Asks a fresh session for plain text.
    func text(instructions: String, prompt: String, options: GenerationOptions) async throws -> String {
        switch kind {
        case .system:
            let session = LanguageModelSession(model: .default, tools: [], instructions: instructions)
            return try await session.respond(to: prompt, options: options).content
        case .custom(let model, let level, let check):
            try await check(instructions, prompt, options.maximumResponseTokens)
            let session = Self.session(model, instructions: instructions)
            return try await session.respond(to: prompt, options: options, contextOptions: ContextOptions(reasoningLevel: level)).content
        }
    }

    private static func session(_ model: some LanguageModel, instructions: String) -> LanguageModelSession {
        LanguageModelSession(model: model, tools: [], instructions: instructions)
    }

    // MARK: Sessions that take more than one turn (`HarnessFeatures.sessionRetry`)
    // `draft` runs these too, so a fresh call and a session's first call share them.

    /// A session with these instructions, the one `draft` opens, here kept
    /// for more turns (`CommandSession`).
    func openSession(instructions: String) -> LanguageModelSession {
        switch kind {
        case .system: LanguageModelSession(model: .default, tools: [], instructions: instructions)
        case .custom(let model, _, _): Self.session(model, instructions: instructions)
        }
    }

    /// Runs a custom model's check before a turn: the instructions and, as
    /// the prompt, every earlier prompt and answer of the session (`history`)
    /// before this prompt, so a stand-in's emulated window covers the
    /// transcript. With no history the prompt is checked alone, as for a
    /// fresh call (`draft`). Nothing on the system model.
    func checkTurn(instructions: String, history: [SessionTurn], prompt: String, maximumResponseTokens: Int?) async throws {
        guard case .custom(_, _, let check) = kind else { return }
        try await check(instructions, Self.transcriptText(history, prompt: prompt), maximumResponseTokens)
    }

    /// Asks `session` for its next response, a `CommandDraft` or, when
    /// `exampleChoices` is above 0, `ExampleChoice.schema(count: exampleChoices)`.
    /// On a custom model the schema goes in the prompt and the reasoning
    /// level in the context options. The answer carries that response's own
    /// token counts (`Response.usage`).
    func respond(in session: LanguageModelSession, prompt: String, options: GenerationOptions, exampleChoices: Int) async throws -> SessionAnswer {
        switch kind {
        case .system:
            if exampleChoices > 0 {
                let response = try await session.respond(to: prompt, schema: ExampleChoice.schema(count: exampleChoices), options: options)
                return SessionAnswer(draft: try ExampleChoice.draft(from: response.content), usage: SessionUsage(response.usage))
            }
            let response = try await session.respond(to: prompt, generating: CommandDraft.self, options: options)
            return SessionAnswer(draft: RawDraft(command: response.content.command, explanation: response.content.explanation),
                                 usage: SessionUsage(response.usage))
        case .custom(_, let level, _):
            let contextOptions = ContextOptions(includeSchemaInPrompt: true, reasoningLevel: level)
            if exampleChoices > 0 {
                let response = try await session.respond(
                    to: prompt, schema: ExampleChoice.schema(count: exampleChoices), options: options, contextOptions: contextOptions
                )
                return SessionAnswer(draft: try ExampleChoice.draft(from: response.content), usage: SessionUsage(response.usage))
            }
            let response = try await session.respond(
                to: prompt, generating: CommandDraft.self, options: options, contextOptions: contextOptions
            )
            return SessionAnswer(draft: RawDraft(command: response.content.command, explanation: response.content.explanation),
                                 usage: SessionUsage(response.usage))
        }
    }

    /// The session's token counts so far (`LanguageModelSession.usage`), which
    /// add up every response it gave, or nil when the SDK has no input count.
    func usage(of session: LanguageModelSession) -> SessionUsage? {
        SessionUsage(session.usage)
    }

    /// Earlier prompts and answers, then `prompt`, separated by blank lines:
    /// what a custom model's check counts for a turn. With no history it is `prompt`.
    static func transcriptText(_ history: [SessionTurn], prompt: String) -> String {
        (history.flatMap { [$0.prompt, "\($0.draft.command)\n\($0.draft.explanation)"] } + [prompt]).joined(separator: "\n\n")
    }
}
