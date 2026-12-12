import Foundation

/// Word-level Jaccard similarity between two requests.
///
/// Tokens are lowercase runs of letters and digits (`don't` gives `don` and
/// `t`; `.log` gives `log`; `10mb` stays `10mb`). Before comparing:
/// - a hyphen between two letters or digits joins them, so `Wi-Fi` is `wifi`;
/// - ordinals written with digits are spelled out, so `3rd` is `third`;
/// - stopwords are removed, from the fixed list in ``stopwords``: articles,
///   pronouns, prepositions, auxiliaries, quantifiers such as "all" and
///   "every", and politeness words. Words that change what a command does
///   (not, without, only, up, out, new, old, first, last) are kept.
///
/// No stemming. ``Vocabulary`` folds typos in eval requests toward the
/// recipe words. Jaccard is |A ∩ B| / |A ∪ B| over the token sets; two
/// empty sets give 0.
public enum WordJaccard {
    /// The stopword list, reported with every contamination run.
    public static let stopwords: Set<String> = [
        "a", "an", "the", "this", "that", "these", "those", "it", "its", "i", "me", "my", "mine", "myself",
        "we", "our", "us", "you", "your", "he", "she", "they", "them", "their", "im", "ive", "id", "ill",
        "to", "of", "in", "on", "at", "for", "from", "by", "with", "into", "onto", "about", "as", "so",
        "is", "are", "was", "were", "be", "been", "being", "am", "do", "does", "did", "have", "has", "had",
        "can", "could", "would", "should", "will", "shall", "may", "might", "must",
        "what", "which", "who", "whom", "how", "why", "where", "when", "whats", "wheres", "hows",
        "and", "or", "but", "if", "then", "than", "too", "very", "also", "just", "please", "pls",
        "all", "every", "each", "any", "some", "there", "here", "s", "t", "d", "ll", "m", "re", "ve",
        "want", "need", "like", "let", "lets", "get", "give", "tell", "show", "now", "right",
    ]

    /// Ordinals written with digits, spelled out.
    static let ordinals: [String: String] = [
        "1st": "first", "2nd": "second", "3rd": "third", "4th": "fourth", "5th": "fifth",
        "6th": "sixth", "7th": "seventh", "8th": "eighth", "9th": "ninth", "10th": "tenth",
    ]

    /// Lowercase alphanumeric tokens in order, stopwords included, normalized as described on the type.
    public static func tokens(_ text: String) -> [String] {
        let scalars = Array(text.lowercased().unicodeScalars)
        func isWordScalar(_ index: Int) -> Bool {
            index >= 0 && index < scalars.count && CharacterSet.alphanumerics.contains(scalars[index])
        }
        var out: [String] = []
        var current = ""
        for index in scalars.indices {
            if isWordScalar(index) {
                current.unicodeScalars.append(scalars[index])
            } else if scalars[index] == "-", !current.isEmpty, isWordScalar(index + 1) {
                continue
            } else if !current.isEmpty {
                out.append(current)
                current = ""
            }
        }
        if !current.isEmpty { out.append(current) }
        return out.map { ordinals[$0] ?? $0 }
    }

    /// The token set used for Jaccard: tokens minus stopwords.
    public static func contentWords(_ text: String) -> Set<String> {
        Set(tokens(text).filter { !stopwords.contains($0) })
    }

    /// Jaccard over two token sets.
    public static func similarity(_ a: Set<String>, _ b: Set<String>) -> Double {
        let union = a.union(b).count
        return union == 0 ? 0 : Double(a.intersection(b).count) / Double(union)
    }

    /// Jaccard over content words.
    public static func similarity(_ a: String, _ b: String) -> Double {
        similarity(contentWords(a), contentWords(b))
    }

    /// Jaccard with stopwords kept, reported next to the main number.
    public static func rawSimilarity(_ a: String, _ b: String) -> Double {
        similarity(Set(tokens(a)), Set(tokens(b)))
    }

    /// True when both texts have the same tokens in the same order, stopwords included.
    public static func isVerbatim(_ a: String, _ b: String) -> Bool {
        let left = tokens(a)
        return !left.isEmpty && left == tokens(b)
    }
}

/// The words of the recipe requests, used to fold typos in eval requests.
///
/// A token the vocabulary does not have is replaced by a vocabulary word
/// one edit away (insert, delete, change or swap two neighbours) when the
/// longer of the two has 4 or more letters. `dupliacte` becomes `duplicate`
/// and `usng` becomes `using`. Tokens with digits and stopwords stay as they
/// are, so `10mb` never turns into `100mb`. When several words qualify, the
/// most frequent wins, then the first in alphabetical order.
public struct Vocabulary: Sendable {
    private let counts: [String: Int]
    private let byLength: [Int: [String]]

    public init(_ texts: [String]) {
        var counts: [String: Int] = [:]
        for text in texts {
            for token in WordJaccard.tokens(text) where Self.isFoldable(token) {
                counts[token, default: 0] += 1
            }
        }
        self.counts = counts
        byLength = Dictionary(grouping: counts.keys.sorted(), by: \.count)
    }

    public func contains(_ token: String) -> Bool { counts[token] != nil }

    /// `token`, or the vocabulary word it is a typo of.
    public func fold(_ token: String) -> String {
        guard counts[token] == nil, Self.isFoldable(token), token.count >= 3 else { return token }
        var best: (word: String, count: Int)?
        for length in (token.count - 1)...(token.count + 1) where max(length, token.count) >= 4 {
            for word in byLength[length] ?? [] where Self.isOneEdit(token, word) {
                let count = counts[word] ?? 0
                if best.map({ count > $0.count }) ?? true { best = (word, count) }
            }
        }
        return best?.word ?? token
    }

    /// Tokens of `text` with typos folded.
    public func foldedTokens(_ text: String) -> [String] {
        WordJaccard.tokens(text).map(fold)
    }

    static func isFoldable(_ token: String) -> Bool {
        !WordJaccard.stopwords.contains(token) && token.unicodeScalars.allSatisfy { CharacterSet.letters.contains($0) }
    }

    /// True when `a` and `b` differ by one insert, delete, change, or swap of two neighbours.
    static func isOneEdit(_ a: String, _ b: String) -> Bool {
        let x = Array(a), y = Array(b)
        if x == y { return false }
        if x.count == y.count {
            let diffs = x.indices.filter { x[$0] != y[$0] }
            if diffs.count == 1 { return true }
            return diffs.count == 2 && diffs[1] == diffs[0] + 1 && x[diffs[0]] == y[diffs[1]] && x[diffs[1]] == y[diffs[0]]
        }
        let (short, long) = x.count < y.count ? (x, y) : (y, x)
        guard long.count == short.count + 1 else { return false }
        var i = 0
        while i < short.count, short[i] == long[i] { i += 1 }
        return Array(short[i...]) == Array(long[(i + 1)...])
    }
}
