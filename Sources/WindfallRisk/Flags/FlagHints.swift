import Foundation

// Fix hints for an unknown option: the documented options closest to it, by
// spelling and by the words of their descriptions. A hint says what the man
// page lists, never what the utility takes: a page can list fewer options than
// its binary accepts, and a hint worded as the whole truth sends the retry to
// an option that does something else (afplay's page lists only -h).

enum FlagHints {
    /// Longest description kept per option in a hint.
    static let summaryLength = 60
    /// Options listed by name when nothing fits and the table is this small.
    static let listLimit = 16

    /// The hint for an option `table` does not list.
    static func hint(for unknown: UnknownFlag, table: FlagTable) -> String {
        let close = closest(to: unknown.flag, in: table, limit: 3)
        if !close.isEmpty {
            let parts = close.map { describe($0.flag, $0.spec) }
            return "options \(table.utility) does have that may fit: " + parts.joined(separator: "; ")
        }
        let all = table.allFlags
        if all.count <= listLimit {
            return "the \(table.utility) man page lists these options: " + all.map(\.flag).joined(separator: " ")
        }
        let letters = table.shorts.keys.sorted().map { "-" + String($0) }
        if unknown.flag.hasPrefix("--"), table.longs.count <= 3, !letters.isEmpty, letters.count <= 60 {
            let longs = table.longs.keys.sorted()
            let lead = longs.isEmpty ? "the \(table.utility) man page lists no long options"
                : "the \(table.utility) man page lists no long options except " + longs.joined(separator: " ")
            return lead + "; its single-letter options are " + letters.joined(separator: " ")
        }
        if unknown.flag.count == 2, !letters.isEmpty, letters.count <= 60 {
            return "the \(table.utility) man page lists these single-letter options: " + letters.joined(separator: " ")
        }
        return "use only options listed in man \(table.utility)"
    }

    /// `-d depth (display an entry for all files and directories depth...)`.
    static func describe(_ flag: String, _ spec: FlagSpec) -> String {
        var text = flag
        if let name = spec.valueName, spec.value != .none, !name.isEmpty {
            text += (flag.hasPrefix("--") ? "=" : " ") + name
        }
        if let summary = spec.summary { text += " (\(clip(summary, summaryLength)))" }
        return text
    }

    /// Up to `limit` options, best first, that are close in spelling or whose
    /// description shares a word with the unknown option.
    static func closest(to flag: String, in table: FlagTable, limit: Int) -> [(flag: String, spec: FlagSpec)] {
        let target = flag.drop { $0 == "-" }.lowercased()
        let targetWords = words(target).filter { $0.count >= 3 }
        var scored: [(flag: String, spec: FlagSpec, score: Double)] = []
        for (candidate, spec) in table.allFlags {
            let name = String(candidate.drop { $0 == "-" })
            var score = 0.0
            if name.count == 1 || target.count == 1 {
                if name.lowercased() == target, name != String(flag.drop { $0 == "-" }) { score = 0.8 }
            } else {
                let lowered = name.lowercased()
                score = 1 - Double(distance(lowered, target)) / Double(max(lowered.count, target.count))
                if lowered.count >= 3, target.contains(lowered) || lowered.contains(target) { score = max(score, 0.75) }
            }
            if !targetWords.isEmpty {
                let text = Set(words(((spec.valueName ?? "") + " " + (spec.summary ?? "") + " " + name).lowercased()))
                let hits = targetWords.filter { word in text.contains { shareStem($0, word) } }.count
                if hits > 0 { score = max(score, 0.5 + 0.4 * Double(hits) / Double(targetWords.count)) }
            }
            if score >= 0.5 { scored.append((candidate, spec, score)) }
        }
        scored.sort { $0.score != $1.score ? $0.score > $1.score : $0.flag < $1.flag }
        return scored.prefix(limit).map { ($0.flag, $0.spec) }
    }

    /// The first sentence of a description, or nil when it is empty.
    static func firstSentence(_ text: String) -> String? {
        let squeezed = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !squeezed.isEmpty else { return nil }
        if let end = squeezed.range(of: ". ") { return String(squeezed[..<end.lowerBound]) }
        return squeezed.hasSuffix(".") ? String(squeezed.dropLast()) : squeezed
    }

    /// Shortens text to at most `length` characters at a word boundary.
    static func clip(_ text: String, _ length: Int) -> String {
        guard text.count > length else { return text }
        let cut = text.prefix(length)
        let trimmed = cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
        return trimmed + "..."
    }

    /// Lowercase words of letters and digits.
    static func words(_ text: String) -> [String] {
        text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// True when two words share their first four letters, or are equal when shorter.
    static func shareStem(_ a: String, _ b: String) -> Bool {
        if a.count < 4 || b.count < 4 { return a == b }
        return a.prefix(4) == b.prefix(4)
    }

    /// Levenshtein distance.
    static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        for i in 1...a.count {
            var current = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            previous = current
        }
        return previous[b.count]
    }
}
