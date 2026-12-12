// Finds options written in plain text, as git's pages write them:
// `--repo=<repository>`, `-o <option>`, `--exec-path[=<path>]`, `-u[<mode>]`.
// A hand-written scanner, because a regular expression over every line of
// git's longest pages took most of the time to build their tables.

enum OptionTokens {
    /// One option and its value as written, such as `=<repository>` or ` <option>`.
    struct Token: Sendable, Hashable {
        var name: String
        var value: String?
    }

    /// Every option in `line`. An option starts with one or two dashes and a
    /// letter or digit, and does not follow a letter, digit, `_`, `-`, `]` or
    /// `>`, which keeps hyphenated words such as `re-run` out.
    static func scan(_ line: String) -> [Token] {
        let chars = Array(line.unicodeScalars)
        var tokens: [Token] = []
        var index = 0
        while index < chars.count {
            guard chars[index] == "-" else {
                index += 1
                continue
            }
            if index > 0 {
                let previous = chars[index - 1]
                if isWord(previous) || previous == "-" || previous == "]" || previous == ">" {
                    index += 1
                    continue
                }
            }
            var start = index + 1
            if start < chars.count, chars[start] == "-" { start += 1 }
            guard start < chars.count, isNameStart(chars[start]) else {
                index += 1
                continue
            }
            var end = start + 1
            while end < chars.count, isNameStart(chars[end]) || chars[end] == "-" { end += 1 }
            let valueEnd = valueEnd(chars, from: end)
            let value = valueEnd > end ? text(chars[end..<valueEnd]) : nil
            tokens.append(Token(name: text(chars[index..<end]), value: value))
            index = valueEnd
        }
        return tokens
    }

    /// Where a value written right after an option ends, or `start` when there is none.
    /// The forms are tried in order: `[=x]`, `[<x>]`, `=x`, `<x>` and ` <x>`.
    private static func valueEnd(_ chars: [Unicode.Scalar], from start: Int) -> Int {
        func at(_ offset: Int) -> Unicode.Scalar? { start + offset < chars.count ? chars[start + offset] : nil }
        func firstIndex(of scalar: Unicode.Scalar, from: Int) -> Int? {
            var index = from
            while index < chars.count {
                if chars[index] == scalar { return index }
                index += 1
            }
            return nil
        }
        if at(0) == "[", at(1) == "=", let close = firstIndex(of: "]", from: start + 2) { return close + 1 }
        if at(0) == "[", at(1) == "<", let close = firstIndex(of: ">", from: start + 2), close + 1 < chars.count,
           chars[close + 1] == "]" { return close + 2 }
        if at(0) == "=" {
            var end = start + 1
            while end < chars.count, !chars[end].properties.isWhitespace, chars[end] != "," { end += 1 }
            return end
        }
        if at(0) == "<", let close = firstIndex(of: ">", from: start + 1), close >= start + 2 { return close + 1 }
        if at(0) == " ", at(1) == "<", let close = firstIndex(of: ">", from: start + 2), close >= start + 3 { return close + 1 }
        return start
    }

    private static func isNameStart(_ scalar: Unicode.Scalar) -> Bool {
        ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) || ("0"..."9").contains(scalar)
    }

    private static func isWord(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "_" || scalar.properties.isAlphabetic || scalar.properties.numericType != nil
    }

    private static func text(_ chars: ArraySlice<Unicode.Scalar>) -> String {
        String(String.UnicodeScalarView(chars))
    }
}
