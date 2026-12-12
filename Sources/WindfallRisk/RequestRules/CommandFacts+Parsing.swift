import Foundation

// Readers for option values with units, used by `CommandFacts`.

extension CommandFacts {
    /// Seconds per unit letter in a find time value, as in `-mtime -1h30m`.
    static let findTimeUnits: [Character: Double] = ["s": 1, "m": 60, "h": 3_600, "d": 86_400, "w": 604_800]

    /// A find `-mtime`-style value: days without a unit, or a sum of
    /// number-and-letter parts. The unit is the smallest part's.
    static func findTime(_ arg: String) -> (seconds: Double, unit: Double)? {
        var text = Substring(arg)
        if let first = text.first, first == "+" || first == "-" { text = text.dropFirst() }
        if let days = Double(text), !text.isEmpty { return (days * 86_400, 86_400) }
        var total = 0.0
        var smallest = Double.infinity
        var digits = ""
        for character in text {
            if character.isNumber {
                digits.append(character)
            } else if let seconds = findTimeUnits[character], let n = Double(digits) {
                total += n * seconds
                smallest = min(smallest, seconds)
                digits = ""
            } else {
                return nil
            }
        }
        guard digits.isEmpty, smallest.isFinite else { return nil }
        return (total, smallest)
    }

    /// A number with an optional leading + or -.
    static func plainNumber(_ arg: String) -> Double? {
        var text = Substring(arg)
        if let first = text.first, first == "+" || first == "-" { text = text.dropFirst() }
        return Double(text)
    }

    /// Bytes per size letter, as find -size, du -t, split -b and zip -s read them.
    static let sizeLetters: [Character: Double] = [
        "c": 1, "b": 1, "k": 1_024, "K": 1_024, "m": 1_048_576, "M": 1_048_576,
        "g": 1_073_741_824, "G": 1_073_741_824, "t": 1_099_511_627_776, "T": 1_099_511_627_776,
    ]

    /// A size such as `+100M` or `2k`, in bytes, and the size of one unit.
    /// `bare` is the unit when there is no letter: 512-byte blocks for find
    /// -size, bytes for du -t and split -b, megabytes for zip -s.
    static func suffixedSize(_ arg: String, bare: Double) -> (bytes: Double, unit: Double)? {
        var text = Substring(arg)
        if let first = text.first, first == "+" || first == "-" { text = text.dropFirst() }
        var unit = bare
        if let last = text.last, last.isLetter {
            guard let bytes = sizeLetters[last] else { return nil }
            unit = bytes
            text = text.dropLast()
        }
        guard let n = Double(text) else { return nil }
        return (n * unit, unit)
    }

    /// A sleep operand in seconds: a number, or a number with s, m, h or d.
    static func sleepTime(_ arg: String) -> Double? {
        if let n = Double(arg) { return n }
        guard let last = arg.last, let n = Double(arg.dropLast()) else { return nil }
        let seconds: [Character: Double] = ["s": 1, "m": 60, "h": 3_600, "d": 86_400]
        return seconds[last].map { n * $0 }
    }

    /// A line count option: `-n 10`, `-n10`, `-10`, `--lines=10`, `-n +2`, or
    /// `longName=10` / `longName 10` (git's --max-count). Nil for any other word.
    static func lineCount(
        _ word: String, next: String?, longName: String = "--lines"
    ) -> (value: Double, text: String, usesNext: Bool)? {
        func number(_ text: Substring) -> Double? {
            Double(text.first == "+" ? text.dropFirst() : text)
        }
        if word == "-n" || word == longName {
            guard let next, let n = number(Substring(next)) else { return nil }
            return (n, "\(word) \(next)", true)
        }
        if word.hasPrefix(longName + "="), let n = number(word.dropFirst(longName.count + 1)) {
            return (n, word, false)
        }
        if word.hasPrefix("-n"), let n = number(word.dropFirst(2)) { return (n, word, false) }
        if word.hasPrefix("-"), word.count > 1, word.dropFirst().allSatisfy(\.isNumber), let n = Double(word.dropFirst()) {
            return (n, word, false)
        }
        return nil
    }

    /// Every number in a word, with the letters glued after it, leaving out
    /// command substitutions (their commands are read on their own).
    static func looseNumbers(in word: String) -> [Loose] {
        var text = word
        while let range = text.range(of: #"\$\([^()]*\)|`[^`]*`"#, options: .regularExpression) {
            text.replaceSubrange(range, with: " ")
        }
        guard let regex = try? NSRegularExpression(pattern: #"(?<![A-Za-z0-9_.])(\d+(?:\.\d+)?)([A-Za-z]*)"#) else { return [] }
        let ns = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: ns).compactMap { match in
            guard let numberRange = Range(match.range(at: 1), in: text), let value = Double(text[numberRange]) else { return nil }
            let suffix = Range(match.range(at: 2), in: text).map { String(text[$0]) } ?? ""
            return Loose(value: value, suffix: suffix)
        }
    }
}
