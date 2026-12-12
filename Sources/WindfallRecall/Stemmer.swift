// Light English stemming tuned for short terminal requests.
// Stems are internal index keys, not words: "delete", "deleted" and
// "deleting" all become "delet". Consistency matters, not readability.

/// A small suffix stripper. Not Porter: it handles plurals, -ing, -ed,
/// a final silent e, and a table of irregular comparatives.
public enum Stemmer {
    /// Irregular forms mapped to a base word before suffix rules run.
    static let irregular: [String: String] = [
        "larger": "large", "largest": "large",
        "bigger": "big", "biggest": "big",
        "smaller": "small", "smallest": "small",
        "newer": "recent", "newest": "recent", "recently": "recent",
        "older": "old", "oldest": "old",
        "faster": "fast", "fastest": "fast",
        "slower": "slow", "slowest": "slow",
        "longer": "long", "longest": "long",
        "shorter": "short", "shortest": "short",
        "higher": "high", "highest": "high",
        "lower": "low", "lowest": "low",
        "greater": "great", "greatest": "great",
        "heavier": "heavy", "heaviest": "heavy",
        "bytes": "byte", "children": "child",
        "ran": "run", "made": "make", "wrote": "write", "written": "write",
        "began": "begin", "begun": "begin", "took": "take", "taken": "take",
        "deleted": "delete", "removed": "remove", "used": "use",
    ]

    /// Words whose trailing s, -ing or -ed is part of the word.
    static let keep: Set<String> = [
        "macos", "ios", "tvos", "watchos", "news", "always", "series", "yes",
        "alias", "canvas", "status", "bus", "gis", "this", "his", "less",
        "string", "thing", "ring", "bring", "spring", "nothing", "something",
        "everything", "during", "ping", "king", "sing", "ming",
        "speed", "need", "embed", "shred", "seed", "feed", "bed", "red", "shed",
        "process", "access", "address", "progress", "https", "kubernetes",
        // Distinct from "uncommit" (undo a commit).
        "uncommitted",
    ]

    /// Returns the stem of a lowercased word.
    public static func stem(_ word: String) -> String {
        if let base = irregular[word] { return stripSilentE(base) }
        guard word.utf8.count >= 3, !keep.contains(word) else { return word }
        if word.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }) { return word }
        var w = stripPlural(word)
        if !keep.contains(w) { w = stripVerbSuffix(w) }
        return stripSilentE(w)
    }

    static func stripPlural(_ w: String) -> String {
        let n = w.utf8.count
        if n > 4, w.hasSuffix("ies") { return String(w.dropLast(3)) + "y" }
        if w.hasSuffix("sses") { return String(w.dropLast(2)) }
        if n > 4, w.hasSuffix("es") {
            let base = w.dropLast(2)
            if base.hasSuffix("s") || base.hasSuffix("x") || base.hasSuffix("z")
                || base.hasSuffix("ch") || base.hasSuffix("sh") {
                return String(base)
            }
        }
        if n >= 4, w.hasSuffix("s"), !w.hasSuffix("ss"), !w.hasSuffix("us"), !w.hasSuffix("is") {
            return String(w.dropLast())
        }
        return w
    }

    static func stripVerbSuffix(_ w: String) -> String {
        let n = w.utf8.count
        if n >= 6, w.hasSuffix("ing") { return undouble(String(w.dropLast(3))) }
        if n >= 5, w.hasSuffix("ied") { return String(w.dropLast(3)) + "y" }
        if n >= 5, w.hasSuffix("ed"), !w.hasSuffix("eed") { return undouble(String(w.dropLast(2))) }
        return w
    }

    /// "runn" -> "run", "stopp" -> "stop". Leaves l, s and z alone ("kill", "pass").
    static func undouble(_ w: String) -> String {
        let bytes = Array(w.utf8)
        guard bytes.count >= 4 else { return w }
        let last = bytes[bytes.count - 1]
        guard last == bytes[bytes.count - 2] else { return w }
        let vowels: Set<UInt8> = Set("aeiouy".utf8)
        let exempt: Set<UInt8> = Set("lsz".utf8)
        guard !vowels.contains(last), !exempt.contains(last) else { return w }
        return String(w.dropLast())
    }

    static func stripSilentE(_ w: String) -> String {
        guard w.utf8.count >= 3, w.hasSuffix("e"), !w.hasSuffix("ee") else { return w }
        return String(w.dropLast())
    }
}
