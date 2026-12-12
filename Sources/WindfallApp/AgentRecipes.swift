import Foundation
import WindfallKit

// Roadmap item 12: answers taken from a recipe without a model call.
//
// - exactMatchShortcut: when the request, normalized, equals the rank-1
//   recipe's request, and every value in the recipe's command (a file, a
//   host, a commit message) comes from the request, the recipe's command is
//   the answer. A recipe with example values goes to the model, which
//   replaces them (RecipeValues.swift).
// - rankOneFallback: when the final command still has lint errors after the
//   retry and any escalation, a lint-clean rank-1 recipe is the answer. It has
//   no relevance floor, so the recipe can be for another request; approval
//   asks for the typed "yes" the command with errors needed, and the widget
//   shows the explanation (`AgentResult.isFallback`).
//
// Both go through lint and the risk classifier like any other command, and
// neither is used when the recipe has a lint error.

extension Agent {
    /// The source reason for a request that equals its rank-1 recipe's request.
    static let exactMatchReason = "exact match"
    /// The source reason for the rank-1 recipe used after every model attempt failed lint.
    static let fallbackReason = "fallback"

    /// The recipe with the highest score, the first one on a tie. The retriever
    /// returns the best first, but the eval can reorder the examples it shows the
    /// model, so the score decides rather than the position.
    static func rankOne(_ retrieved: [ScoredRecipe]) -> Recipe? {
        var best: ScoredRecipe?
        for hit in retrieved where best.map({ hit.score > $0.score }) ?? true {
            best = hit
        }
        return best?.recipe
    }

    /// True when the recipe can be the answer as it is: its request is the
    /// same as `request`, and its command has no value the request lacks.
    static func answersAsIs(_ recipe: Recipe, request: String) -> Bool {
        sameRequest(request, recipe.request) && RecipeValues.missing(from: request, in: recipe.command).isEmpty
    }

    /// True when two requests are the same after `normalizedRequest`.
    static func sameRequest(_ request: String, _ recipeRequest: String) -> Bool {
        let normalized = normalizedRequest(request)
        return !normalized.isEmpty && normalized == normalizedRequest(recipeRequest)
    }

    /// Lowercased, trimmed, runs of whitespace collapsed to one space, and
    /// trailing punctuation removed: "  Find   big files?" becomes "find big files".
    static func normalizedRequest(_ text: String) -> String {
        var words = text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        while let last = words.last, last.isPunctuation || last.isWhitespace {
            words.removeLast()
        }
        return words
    }

    /// The result for a recipe's command, or nil when lint finds an error in it.
    /// Lint sees the request's `context`, as it does for a model's command.
    /// Attempts and retries are zero; the fallback fills them in.
    func recipeResult(_ recipe: Recipe, reason: String, context: ShellContext) async -> AgentResult? {
        progress(.validating)
        let issues = await validator.validate(recipe.command, context: context)
        guard !issues.contains(where: { $0.severity == .error }) else { return nil }
        progress(.assessing)
        let risk = classifier.assess(recipe.command)
        let proposal = Proposal(
            command: recipe.command, explanation: Self.recipeExplanation(recipe, reason: reason),
            source: .recipe(reason: reason), examplesUsed: [recipe]
        )
        return AgentResult(proposal: proposal, risk: risk, issues: issues, attempts: 0, escalated: false)
    }

    /// What the user reads under a recipe's command.
    static func recipeExplanation(_ recipe: Recipe, reason: String) -> String {
        var text = reason == fallbackReason
            ? "The model's command had errors, so this is the closest saved command, for \"\(recipe.request)\". Check that it does what you asked."
            : "The saved command for \"\(recipe.request)\"."
        if let notes = recipe.notes, !notes.isEmpty { text += " " + notes }
        return text
    }
}
