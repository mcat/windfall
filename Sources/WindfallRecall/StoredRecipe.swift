import WindfallKit

/// Where a recipe came from. Personal history outranks the bundled library
/// at equal relevance, and the bundled library outranks the tldr import.
public enum RecipeOrigin: String, Sendable, Hashable, Codable {
    case bundled
    case personal
    /// Imported from tldr-pages (roadmap item 18, `HarnessFeatures.tldrLibrary`).
    /// Indexed only when `BM25Retriever.Parameters.includeTldr` is on, in a
    /// lower tier: its scores are multiplied by `tldrWeight`.
    case tldr
}

/// A recipe plus its origin.
public struct StoredRecipe: Sendable, Hashable {
    public var recipe: Recipe
    public var origin: RecipeOrigin

    public init(recipe: Recipe, origin: RecipeOrigin) {
        self.recipe = recipe
        self.origin = origin
    }
}

extension Recipe {
    /// Key used to spot duplicates: lowercased request and command with
    /// whitespace collapsed.
    public var dedupeKey: String {
        Self.normalize(request) + "\u{1F}" + Self.normalize(command)
    }

    /// The command with whitespace collapsed, used to keep one example per command.
    public var commandKey: String {
        command.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    static func normalize(_ s: String) -> String {
        s.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}
