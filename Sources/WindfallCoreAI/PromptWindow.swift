import Foundation
import Tokenizers
import WindfallModel

/// Counts tokens with a stand-in's own tokenizer, for the prompt budget.
///
/// `PromptBuilder` counts instructions and prompt as one text, so this
/// counts the plain encoding of that text. The chat template adds a few
/// framing tokens on top, which the budget's reserve covers; `PromptWindow`
/// counts those exactly.
public struct TokenizerCounter: TokenCounting {
    let tokenizer: any Tokenizer

    public init(tokenizer: any Tokenizer) {
        self.tokenizer = tokenizer
    }

    public func tokenCount(_ text: String) async throws -> Int {
        tokenizer.encode(text: text).count
    }
}

/// Stops a call whose prompt and response cap do not fit in the window.
///
/// Core AI crashes the process, with no error to catch, when a prompt
/// outgrows the export's window. So every call is counted first, exactly as
/// the Core AI executor will tokenize it (instructions as the system
/// message, the prompt as the user message, through the chat template with
/// the same template arguments), and refused with `contextSizeExceeded`,
/// the error AFM gives, when it would not fit the emulated window.
public struct PromptWindow: Sendable {
    let tokenizer: any Tokenizer
    /// The emulated window, never above the export's own.
    public let window: Int
    /// Chat template arguments, `["enable_thinking": false]` with reasoning off.
    let templateContext: [String: any Sendable]?

    /// Core AI's response cap when the options set none (512, or 2048 for a reasoning model).
    let defaultResponseTokens: Int

    public init(tokenizer: any Tokenizer, window: Int, templateContext: [String: any Sendable]?, defaultResponseTokens: Int) {
        self.tokenizer = tokenizer
        self.window = window
        self.templateContext = templateContext
        self.defaultResponseTokens = defaultResponseTokens
    }

    /// The prompt's token count as the executor will send it.
    public func promptTokens(instructions: String, prompt: String) throws -> Int {
        var messages: [Message] = []
        if !instructions.isEmpty { messages.append(["role": "system", "content": instructions]) }
        if !prompt.isEmpty { messages.append(["role": "user", "content": prompt]) }
        guard !messages.isEmpty else { return 0 }
        return try tokenizer.applyChatTemplate(messages: messages, tools: nil, additionalContext: templateContext).count
    }

    /// Throws `contextSizeExceeded` when the call would not fit.
    public func check(instructions: String, prompt: String, maximumResponseTokens: Int?) throws {
        let needed = try promptTokens(instructions: instructions, prompt: prompt) + (maximumResponseTokens ?? defaultResponseTokens)
        if needed > window { throw WindfallModelError.contextSizeExceeded }
    }
}
