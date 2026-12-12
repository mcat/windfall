import Foundation

/// Query-term coverage for confidence-based escalation (roadmap item 20).
///
/// This is a signal, not part of the BM25 index. It uses the same word
/// boundaries as `Tokenizer` (lowercase, letter runs split from digit runs,
/// split on anything else) and the same stopword list, but does no phrase
/// rewriting and no stemming. Keeping it in WindfallKit lets the agent
/// compute it without depending on the retrieval module.
public enum QueryTermCoverage {
    /// Words that carry no retrieval signal in a terminal request. Kept in
    /// step with `Tokenizer.stopwords` in WindfallRecall.
    public static let stopwords: Set<String> = [
        "a", "an", "the", "to", "of", "in", "on", "at", "for", "from", "by", "with", "into", "onto",
        "about", "as", "is", "are", "was", "were", "be", "been", "being", "am", "it", "its", "this",
        "that", "these", "those", "me", "my", "mine", "we", "our", "us", "you", "your", "he", "she",
        "they", "them", "their", "what", "which", "who", "whom", "how", "why", "where", "when",
        "there", "here", "please", "can", "could", "would", "should", "will", "shall", "do", "does",
        "did", "done", "just", "some", "any", "all", "each", "every", "so", "then", "than", "too",
        "very", "also", "and", "or", "but", "if", "want", "need", "like", "get", "got", "make",
        "one", "thing", "things", "let", "lets", "i", "im", "ive", "using", "use", "via", "out",
        "everything", "something", "anything", "currently", "now", "right", "way", "give", "tell",
        "whats", "s", "t", "don", "dont", "much", "many", "only", "go", "have", "has", "had",
    ]

    /// Raw words with `Tokenizer.words` boundaries: lowercase, letter runs
    /// split from digit runs, everything else a separator.
    public static func words(_ text: String) -> [String] {
        var out: [String] = []
        var buffer = String.UnicodeScalarView()
        var bufferIsDigit = false

        func flush() {
            if !buffer.isEmpty {
                out.append(String(buffer))
                buffer.removeAll(keepingCapacity: true)
            }
        }

        for scalar in text.lowercased().unicodeScalars {
            let isDigit = scalar.value >= 48 && scalar.value <= 57
            let isLetter = !isDigit && scalar.properties.isAlphabetic
            if isDigit || isLetter {
                if !buffer.isEmpty && bufferIsDigit != isDigit { flush() }
                bufferIsDigit = isDigit
                buffer.append(scalar)
            } else {
                flush()
            }
        }
        flush()
        return out
    }

    /// Content terms: no one-character non-digits and no stopwords.
    public static func terms(_ text: String) -> [String] {
        words(text).filter { word in
            if word.unicodeScalars.count == 1, let first = word.unicodeScalars.first,
               !(first.value >= 48 && first.value <= 57) {
                return false
            }
            return !stopwords.contains(word)
        }
    }

    /// The fraction of the request's distinct content terms that occur in the
    /// recipe's request, tags or command. A request with no content terms is
    /// fully covered; the caller decides what no recipe means.
    public static func coverage(request: String, recipe: Recipe) -> Double {
        let query = Set(terms(request))
        guard !query.isEmpty else { return 1 }
        var covered = Set(terms(recipe.request))
        for tag in recipe.tags { covered.formUnion(terms(tag)) }
        covered.formUnion(terms(recipe.command))
        return Double(query.intersection(covered).count) / Double(query.count)
    }
}