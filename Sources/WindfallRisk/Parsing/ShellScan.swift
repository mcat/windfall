// Bracket and quote matching helpers shared by the lexer.
// Each returns the index of the closing character, or nil when it is missing.

enum ShellScan {
    /// `open` points at `'`.
    static func matchSingle(_ chars: [Character], from open: Int) -> Int? {
        var j = open + 1
        while j < chars.count {
            if chars[j] == "'" { return j }
            j += 1
        }
        return nil
    }

    /// `open` points at `"`.
    static func matchDouble(_ chars: [Character], from open: Int) -> Int? {
        var j = open + 1
        while j < chars.count {
            switch chars[j] {
            case "\\":
                j += 2
            case "\"":
                return j
            case "`":
                guard let end = matchBacktick(chars, from: j) else { return nil }
                j = end + 1
            case "$" where j + 1 < chars.count && chars[j + 1] == "(":
                guard let end = matchParen(chars, from: j + 1) else { return nil }
                j = end + 1
            default:
                j += 1
            }
        }
        return nil
    }

    /// `open` points at a backtick.
    static func matchBacktick(_ chars: [Character], from open: Int) -> Int? {
        var j = open + 1
        while j < chars.count {
            if chars[j] == "\\" { j += 2; continue }
            if chars[j] == "`" { return j }
            j += 1
        }
        return nil
    }

    /// `open` points at `(`. Nested parens and quotes are skipped.
    static func matchParen(_ chars: [Character], from open: Int) -> Int? {
        matchNested(chars, from: open, opening: "(", closing: ")")
    }

    /// `open` points at `{`.
    static func matchBrace(_ chars: [Character], from open: Int) -> Int? {
        matchNested(chars, from: open, opening: "{", closing: "}")
    }

    private static func matchNested(_ chars: [Character], from open: Int, opening: Character, closing: Character) -> Int? {
        var depth = 1
        var j = open + 1
        while j < chars.count {
            let c = chars[j]
            switch c {
            case "\\":
                j += 2
                continue
            case "'":
                guard let end = matchSingle(chars, from: j) else { return nil }
                j = end
            case "\"":
                guard let end = matchDouble(chars, from: j) else { return nil }
                j = end
            case "`":
                guard let end = matchBacktick(chars, from: j) else { return nil }
                j = end
            case opening:
                depth += 1
            case closing:
                depth -= 1
                if depth == 0 { return j }
            default:
                break
            }
            j += 1
        }
        return nil
    }
}
