import Foundation
import WindfallKit

/// Instructions and prompt for a question about a command's output.
public struct OutputPrompt: Sendable, Hashable {
    public var instructions: String
    public var prompt: String
    public var tokenCount: Int
    /// True when part of the output was left out to fit, or was already cut.
    public var outputCut: Bool
}

extension PromptBuilder {
    /// Smallest output excerpt worth sending, in bytes. Below it the output is dropped.
    static let minimumOutputBytes = 240

    /// The output prompt, within `budget` tokens. The output is the only part
    /// that shrinks: it starts at about three bytes per token of budget and is
    /// cut, keeping head and tail, in proportion to how far over the budget it is.
    public func outputPrompt(for question: OutputQuestion, context: ShellContext) async throws -> OutputPrompt {
        let role = PromptText.outputRole(for: question)
        guard let output = question.output else {
            let prompt = PromptText.outputPrompt(question, context: context, excerpt: nil)
            let tokens = try await counter.tokenCount(role + "\n\n" + prompt)
            return OutputPrompt(instructions: role, prompt: prompt, tokenCount: tokens, outputCut: question.outputWasCut)
        }
        var maxBytes = min(output.utf8.count, max(Self.minimumOutputBytes, budget * 3))
        var last: OutputPrompt?
        for _ in 0..<8 {
            let excerpt = OutputExcerpt.make(output, maxBytes: maxBytes, alreadyCut: question.outputWasCut)
            let prompt = PromptText.outputPrompt(question, context: context, excerpt: excerpt)
            let tokens = try await counter.tokenCount(role + "\n\n" + prompt)
            let assembled = OutputPrompt(instructions: role, prompt: prompt, tokenCount: tokens, outputCut: excerpt.cut)
            if tokens <= budget { return assembled }
            last = assembled
            let shrunk = Int(Double(maxBytes) * Double(budget) / Double(tokens) * 0.9)
            guard shrunk >= Self.minimumOutputBytes else { break }
            maxBytes = shrunk
        }
        // Nothing useful fits: send the command and status alone.
        let prompt = PromptText.outputPrompt(question, context: context, excerpt: nil)
        let tokens = try await counter.tokenCount(role + "\n\n" + prompt)
        return tokens <= budget || last == nil
            ? OutputPrompt(instructions: role, prompt: prompt, tokenCount: tokens, outputCut: true)
            : last!
    }
}
