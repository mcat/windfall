import Foundation

/// A synonym table an eval config can substitute for the compiled `Synonyms`:
/// multi-word phrase rewrites and concept groups.
///
/// A nil table keeps `Synonyms` exactly, so normal use and a config without
/// `synonymFile` never build one of these. `SynonymTable.standard` is the
/// compiled table in value form, for tests and for an optimizer that starts
/// from today's table.
public struct SynonymTable: Sendable, Hashable {
    /// `[phrase, replacement]` pairs. Equal-length phrases keep this order.
    public var phrases: [[String]]
    /// Concept groups. Words are stemmed when the table is built.
    public var groups: [[String]]

    private var expansions: [String: [String]] = [:]
    private var splitExpansions: [String: [String]] = [:]
    private var phraseIndex: [String: [PhraseEntry]] = [:]

    private struct PhraseEntry: Sendable, Hashable {
        var words: [String]
        var replacement: [String]
    }

    public init(phrases: [[String]] = [], groups: [[String]] = []) {
        self.phrases = phrases
        self.groups = groups
        self.expansions = Self.makeExpansions(groups)
        self.splitExpansions = Self.makeSplitExpansions(groups)
        self.phraseIndex = Self.makePhraseIndex(phrases)
    }

    /// The compiled `Synonyms` table as a value.
    public static let standard = SynonymTable(
        phrases: Synonyms.phrases.map { [$0.0, $0.1] },
        groups: Synonyms.groups
    )

    /// Related stems for a stemmed term, excluding the term itself.
    public func related(to stem: String, splitGroups: Bool = false) -> [String] {
        (splitGroups ? splitExpansions : expansions)[stem] ?? []
    }

    /// Replaces known multi-word phrases in a word list with concept words.
    public func rewritePhrases(_ words: [String]) -> [String] {
        var out: [String] = []
        out.reserveCapacity(words.count)
        var i = 0
        outer: while i < words.count {
            if let candidates = phraseIndex[words[i]] {
                for c in candidates where i + c.words.count <= words.count
                    && words[i..<(i + c.words.count)].elementsEqual(c.words) {
                    out.append(contentsOf: c.replacement)
                    i += c.words.count
                    continue outer
                }
            }
            out.append(words[i])
            i += 1
        }
        return out
    }

    private static func makeExpansions(_ groups: [[String]]) -> [String: [String]] {
        var map: [String: Set<String>] = [:]
        for group in groups {
            let stems = Set(group.flatMap { Tokenizer.words($0) }.map(Stemmer.stem))
            for s in stems {
                map[s, default: []].formUnion(stems.subtracting([s]))
            }
        }
        return map.mapValues { $0.sorted() }
    }

    /// The `splitSynonymGroups` table for these groups: the kill group split
    /// three ways, ambiguous words kept only in their chosen group, and
    /// numbers removed. The senses and kill groups are the compiled ones.
    private static func makeSplitExpansions(_ groups: [[String]]) -> [String: [String]] {
        var raw: [[String]] = []
        for group in groups {
            if group.first == "kill" { raw += Synonyms.killGroups } else { raw.append(group) }
        }
        let senseStems = Synonyms.senseStems
        let splitGroupStems = raw.map { group -> Set<String> in
            let stems = Set(group.flatMap { Tokenizer.words($0) }.map(Stemmer.stem))
            return stems.filter { s in
                if s.allSatisfy(\.isNumber) { return false }
                guard let anchor = senseStems[s] else { return true }
                return !anchor.isEmpty && stems.contains(anchor)
            }
        }
        var map: [String: Set<String>] = [:]
        for stems in splitGroupStems {
            for s in stems {
                map[s, default: []].formUnion(stems.subtracting([s]))
            }
        }
        return map.mapValues { $0.sorted() }
    }

    private static func makePhraseIndex(_ phrases: [[String]]) -> [String: [PhraseEntry]] {
        var index: [String: [PhraseEntry]] = [:]
        for pair in phrases where pair.count == 2 {
            let words = Tokenizer.words(pair[0])
            guard let first = words.first else { continue }
            index[first, default: []].append(PhraseEntry(words: words, replacement: Tokenizer.words(pair[1])))
        }
        // Longest phrase first so "how much space" wins over shorter ones.
        return index.mapValues { $0.sorted { $0.words.count > $1.words.count } }
    }
}

extension SynonymTable: Codable {
    private enum CodingKeys: String, CodingKey {
        case phrases, groups
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let phrases = try c.decodeIfPresent([[String]].self, forKey: .phrases) ?? []
        let groups = try c.decodeIfPresent([[String]].self, forKey: .groups) ?? []
        for pair in phrases {
            guard pair.count == 2, !pair[0].trimmingCharacters(in: .whitespaces).isEmpty else {
                throw DecodingError.dataCorrupted(.init(
                    codingPath: c.codingPath,
                    debugDescription: "phrases entries are [phrase, replacement] with a non-empty phrase"
                ))
            }
        }
        for group in groups {
            guard !group.isEmpty, group.allSatisfy({ !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
                throw DecodingError.dataCorrupted(.init(
                    codingPath: c.codingPath,
                    debugDescription: "groups entries are non-empty arrays of non-empty words"
                ))
            }
        }
        self.init(phrases: phrases, groups: groups)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(phrases, forKey: .phrases)
        try c.encode(groups, forKey: .groups)
    }
}