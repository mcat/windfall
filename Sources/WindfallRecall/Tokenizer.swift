// Turns request text, tags and commands into index terms.

/// Splits text into lowercase stemmed terms.
///
/// Rules: lowercase, split on anything that is not a letter or digit,
/// split letter/digit runs apart ("100mb" gives "100" and "mb"), drop
/// single letters, drop stopwords, then stem.
public enum Tokenizer {
    /// Words that carry no retrieval signal in a terminal request.
    static let stopwords: Set<String> = [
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

    /// Raw words before stopword removal and stemming.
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

    /// Stemmed terms with stopwords and single letters removed.
    /// `synonyms` replaces the compiled phrase table when a config supplies one.
    public static func terms(_ text: String, synonyms: SynonymTable? = nil) -> [String] {
        let raw = words(text)
        let rewritten = synonyms?.rewritePhrases(raw) ?? Synonyms.rewritePhrases(raw)
        var out: [String] = []
        for word in rewritten {
            if word.unicodeScalars.count == 1, !(word.unicodeScalars.first!.value >= 48 && word.unicodeScalars.first!.value <= 57) {
                continue
            }
            if stopwords.contains(word) { continue }
            out.append(Stemmer.stem(word))
        }
        return out
    }

    /// Terms for command text: same rules, but no phrase rewriting.
    public static func commandTerms(_ command: String) -> [String] {
        words(command).compactMap { word in
            if word.unicodeScalars.count == 1 { return nil }
            if stopwords.contains(word) { return nil }
            return Stemmer.stem(word)
        }
    }
}
