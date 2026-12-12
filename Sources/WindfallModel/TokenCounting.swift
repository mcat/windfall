import Foundation
import FoundationModels

/// Counts tokens for prompt budgeting. Injected so tests can use a fake.
public protocol TokenCounting: Sendable {
    func tokenCount(_ text: String) async throws -> Int
}

/// A rough estimate: one token per three characters, rounded up.
/// Used for remote models and as a fallback when the real counter fails.
public struct EstimatedTokenCounter: TokenCounting {
    public var charactersPerToken: Double

    public init(charactersPerToken: Double = 3.0) {
        self.charactersPerToken = charactersPerToken
    }

    public func tokenCount(_ text: String) async throws -> Int {
        Int((Double(text.count) / charactersPerToken).rounded(.up))
    }
}

/// Counts tokens with the on-device model's own tokenizer.
public struct SystemTokenCounter: TokenCounting {
    public init() {}

    public func tokenCount(_ text: String) async throws -> Int {
        do {
            return try await SystemLanguageModel.default.tokenCount(for: Instructions(text))
        } catch {
            return try await EstimatedTokenCounter().tokenCount(text)
        }
    }
}
