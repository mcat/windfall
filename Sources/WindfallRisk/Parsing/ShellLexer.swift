// Tokenizer for the subset of zsh syntax that matters for risk checks.
// It is not a full shell parser. It splits words and operators, removes
// quotes, and collects the bodies of command substitutions so callers can
// check them too.

/// One shell word after quote removal.
struct ShellWord: Sendable, Hashable {
    /// The word with quotes removed. Substitutions stay in their raw form, e.g. `$(ls)`.
    var text: String
    /// True when any part of the word was quoted or escaped.
    var isQuoted: Bool = false
    /// True when the word contains a parameter expansion or substitution.
    var hasExpansion: Bool = false
    /// True when the word contains an unquoted glob (`*`, `?` or `[`).
    var hasGlob: Bool = false
    /// How many characters of `text` came before the first quote or escape.
    var unquotedPrefixLength: Int?

    mutating func markQuoted() {
        if unquotedPrefixLength == nil { unquotedPrefixLength = text.count }
        isQuoted = true
    }

    /// True for `NAME=value` where the name itself is not quoted, e.g. `PAGER='less -R'`.
    var isAssignment: Bool {
        guard ShellParser.isAssignment(text), let eq = text.firstIndex(of: "=") else { return false }
        guard let prefix = unquotedPrefixLength else { return true }
        return text.distance(from: text.startIndex, to: eq) < prefix
    }
}

/// A lexical token.
enum ShellToken: Sendable, Hashable {
    case word(ShellWord)
    /// Control operators: `|`, `|&`, `||`, `&&`, `;`, `&`, newline, `(`, `)`.
    case op(String)
    /// Redirection operators with any fd prefix, e.g. `>`, `2>`, `>>`, `&>`, `<<`, `>&`.
    case redirect(String)
}

/// Output of ``ShellLexer/lex(_:)``.
struct LexResult: Sendable {
    var tokens: [ShellToken]
    /// Bodies of `$(...)`, backticks and `<(...)`, in order of appearance.
    var substitutions: [String]
    /// False when a quote, substitution or bracket was left open.
    var isBalanced: Bool
    /// Bodies of `<<` and `<<-` here-documents, in the order of their operators.
    var heredocBodies: [String] = []
    /// True when a `${(e)...}` flag evaluates text as shell code.
    var evaluatesText = false
    /// Where each token is in the text, in code points (`ShellLexer.codePoints`),
    /// one range per entry of `tokens`. A line break's range also covers the
    /// here-document bodies read after it.
    var tokenSpans: [Range<Int>] = []
    /// Where each here-document's body and closing delimiter line are, one
    /// range per entry of `heredocBodies`.
    var heredocSpans: [Range<Int>] = []
}

struct ShellLexer {
    private let chars: [Character]
    private let comments: Bool
    private var i = 0
    private var tokens: [ShellToken] = []
    private var substitutions: [String] = []
    private var balanced = true
    private var pendingHeredocs: [(delimiter: String, stripTabs: Bool, quoted: Bool)] = []
    private var heredocBodies: [String] = []
    private var tokenSpans: [Range<Int>] = []
    private var heredocSpans: [Range<Int>] = []
    private var evaluatesText = false
    private var expectingHeredocDelimiter: Bool?

    private init(_ text: String, comments: Bool = true) {
        chars = Self.codePoints(text)
        self.comments = comments
    }

    /// `text` as one Character per Unicode scalar. zsh reads code points, while
    /// a Swift Character is a grapheme cluster: a quote followed by U+200D or a
    /// combining mark, or a CR LF pair, would be one Character that equals
    /// neither `'` nor `\n`, so the lexer would miss the quote or the line
    /// break that zsh sees, and with it the command after it.
    static func codePoints(_ text: String) -> [Character] {
        text.unicodeScalars.map(Character.init)
    }

    /// Splits `text` into tokens. With `comments` false, `#` is a word character,
    /// as in interactive zsh where `INTERACTIVE_COMMENTS` is off by default.
    static func lex(_ text: String, comments: Bool = true) -> LexResult {
        var lexer = ShellLexer(text, comments: comments)
        lexer.run()
        return LexResult(tokens: lexer.tokens, substitutions: lexer.substitutions, isBalanced: lexer.balanced,
                         heredocBodies: lexer.heredocBodies, evaluatesText: lexer.evaluatesText,
                         tokenSpans: lexer.tokenSpans, heredocSpans: lexer.heredocSpans)
    }

    private func peek(_ offset: Int = 1) -> Character? {
        let j = i + offset
        return j < chars.count ? chars[j] : nil
    }

    private mutating func run() {
        while i < chars.count {
            let start = i
            defer {
                // Each pass adds at most one token; it spans what the pass read.
                while tokenSpans.count < tokens.count { tokenSpans.append(start..<i) }
            }
            let c = chars[i]
            switch c {
            case "\n":
                tokens.append(.op("\n"))
                i += 1
                consumeHeredocBodies()
            case " ", "\t", "\r":
                i += 1
            case "\\" where peek() == "\n":
                i += 2
            case "#" where comments:
                while i < chars.count, chars[i] != "\n" { i += 1 }
            case "|":
                if peek() == "|" { emitOp("||", 2) } else if peek() == "&" { emitOp("|&", 2) } else { emitOp("|", 1) }
            case "&":
                if peek() == "&" { emitOp("&&", 2) }
                else if peek() == ">" { lexRedirect(prefix: "&", start: i + 1) }
                else if peek() == "|" || peek() == "!" { emitOp(";", 2) }
                else { emitOp("&", 1) }
            case ";":
                if peek() == ";" || peek() == "&" || peek() == "|" { emitOp(";", 2) } else { emitOp(";", 1) }
            case "(":
                if peek() == "(" { lexArithmeticCommand() } else { emitOp("(", 1) }
            case ")":
                emitOp(")", 1)
            case "<", ">":
                if peek() == "(" { lexProcessSubstitution() } else { lexRedirect(prefix: "", start: i) }
            default:
                if c.isASCII, c.isNumber, let fdEnd = fdPrefixEnd() {
                    let prefix = String(chars[i..<fdEnd])
                    lexRedirect(prefix: prefix, start: fdEnd)
                } else {
                    let word = scanWord()
                    if let stripTabs = expectingHeredocDelimiter {
                        pendingHeredocs.append((word.text, stripTabs, word.isQuoted))
                        expectingHeredocDelimiter = nil
                    }
                    tokens.append(.word(word))
                }
            }
        }
    }

    private mutating func emitOp(_ op: String, _ length: Int) {
        tokens.append(.op(op))
        i += length
    }

    /// If the digits at `i` are directly followed by `<` or `>`, returns the index after the digits.
    private func fdPrefixEnd() -> Int? {
        var j = i
        while j < chars.count, chars[j].isASCII, chars[j].isNumber { j += 1 }
        guard j < chars.count, chars[j] == "<" || chars[j] == ">" else { return nil }
        guard j + 1 >= chars.count || chars[j + 1] != "(" else { return nil }
        return j
    }

    private mutating func lexRedirect(prefix: String, start: Int) {
        i = start
        let c = chars[i]
        var op = prefix + String(c)
        i += 1
        if c == "<" {
            if peek(0) == "<" {
                op += "<"; i += 1
                if peek(0) == "<" {
                    op += "<"; i += 1
                } else if peek(0) == "-" {
                    op += "-"; i += 1
                    expectingHeredocDelimiter = true
                } else {
                    expectingHeredocDelimiter = false
                }
            } else if peek(0) == "&" || peek(0) == ">" {
                op += String(chars[i]); i += 1
            }
        } else {
            if peek(0) == ">" {
                op += ">"; i += 1
                if peek(0) == "&" || peek(0) == "|" || peek(0) == "!" { op += String(chars[i]); i += 1 }
            } else if peek(0) == "&" || peek(0) == "|" || peek(0) == "!" {
                op += String(chars[i]); i += 1
            }
        }
        tokens.append(.redirect(op))
    }

    private mutating func lexArithmeticCommand() {
        let start = i
        if let end = ShellScan.matchParen(chars, from: i) {
            collectExpansions(from: start + 2, to: end, singleQuotesHide: true)
            i = end + 1
        } else {
            balanced = false
            i = chars.count
        }
        tokens.append(.word(ShellWord(text: String(chars[start..<i]), hasExpansion: true)))
    }

    private mutating func lexProcessSubstitution() {
        let start = i
        if let end = ShellScan.matchParen(chars, from: i + 1) {
            substitutions.append(String(chars[(i + 2)..<end]))
            i = end + 1
        } else {
            balanced = false
            substitutions.append(String(chars[min(i + 2, chars.count)...]))
            i = chars.count
        }
        tokens.append(.word(ShellWord(text: String(chars[start..<i]), hasExpansion: true)))
    }

    /// Skips here-document bodies after a newline, keeping their text. Substitutions in
    /// an unquoted body run, so they are collected like any other.
    private mutating func consumeHeredocBodies() {
        while !pendingHeredocs.isEmpty {
            let (delimiter, stripTabs, quoted) = pendingHeredocs.removeFirst()
            var found = false
            let bodyStart = i
            var bodyEnd = i
            while i < chars.count, !found {
                var lineEnd = i
                while lineEnd < chars.count, chars[lineEnd] != "\n" { lineEnd += 1 }
                var line = String(chars[i..<lineEnd])
                if stripTabs { line = String(line.drop(while: { $0 == "\t" })) }
                found = line == delimiter
                if !found { bodyEnd = lineEnd }
                i = min(lineEnd + 1, chars.count)
            }
            heredocBodies.append(String(chars[bodyStart..<max(bodyStart, bodyEnd)]))
            heredocSpans.append(bodyStart..<i)
            if !quoted {
                collectExpansions(from: bodyStart, to: max(bodyStart, bodyEnd), singleQuotesHide: false)
            }
        }
    }

    private mutating func collectExpansions(from start: Int, to end: Int, singleQuotesHide: Bool) {
        var found = ExpansionScan.Found()
        ExpansionScan.scan(chars, from: start, to: end, singleQuotesHide: singleQuotesHide, into: &found)
        substitutions += found.substitutions
        if found.evaluatesText { evaluatesText = true }
    }

    private static let wordBreakers: Set<Character> = [" ", "\t", "\r", "\n", "|", "&", ";", "(", ")", "<", ">"]

    private mutating func scanWord() -> ShellWord {
        var word = ShellWord(text: "")
        while i < chars.count {
            let c = chars[i]
            if Self.wordBreakers.contains(c) { break }
            switch c {
            case "\\":
                word.markQuoted()
                if let next = peek() {
                    if next != "\n" { word.text.append(next) }
                    i += 2
                } else {
                    i += 1
                }
            case "'":
                word.markQuoted()
                if let end = ShellScan.matchSingle(chars, from: i) {
                    word.text += String(chars[(i + 1)..<end])
                    i = end + 1
                } else {
                    balanced = false
                    word.text += String(chars[(i + 1)...])
                    i = chars.count
                }
            case "\"":
                word.markQuoted()
                scanDoubleQuoted(into: &word)
            case "`":
                scanBacktick(into: &word)
            case "$":
                scanDollar(into: &word)
            default:
                if "*?[".contains(c) { word.hasGlob = true }
                word.text.append(c)
                i += 1
            }
        }
        return word
    }

    private mutating func scanDoubleQuoted(into word: inout ShellWord) {
        i += 1
        while i < chars.count {
            let c = chars[i]
            switch c {
            case "\"":
                i += 1
                return
            case "\\":
                if let next = peek(), "$`\"\\\n".contains(next) {
                    if next != "\n" { word.text.append(next) }
                    i += 2
                } else {
                    word.text.append(c)
                    i += 1
                }
            case "`":
                scanBacktick(into: &word)
            case "$":
                scanDollar(into: &word)
            default:
                if "*?[".contains(c) { word.hasGlob = true }
                word.text.append(c)
                i += 1
            }
        }
        balanced = false
    }

    private mutating func scanBacktick(into word: inout ShellWord) {
        word.hasExpansion = true
        guard let end = ShellScan.matchBacktick(chars, from: i) else {
            balanced = false
            let body = String(chars[(i + 1)...])
            substitutions.append(body)
            word.text += "`" + body
            i = chars.count
            return
        }
        let raw = String(chars[(i + 1)..<end])
        substitutions.append(Self.unescapeBacktickBody(raw))
        word.text += "`" + raw + "`"
        i = end + 1
    }

    private static func unescapeBacktickBody(_ raw: String) -> String {
        var out = ""
        var it = raw.makeIterator()
        while let c = it.next() {
            if c == "\\", let next = it.next() {
                if "`$\\".contains(next) { out.append(next) } else { out.append(c); out.append(next) }
            } else {
                out.append(c)
            }
        }
        return out
    }

    private mutating func scanDollar(into word: inout ShellWord) {
        let next = peek()
        if next == "'" {
            // ANSI-C quoting: $'...' decodes \n, \r, \xHH, \NNN, \uHHHH, \UHHHHHHHH and \cX,
            // as zsh does, so `$'\x72\x6d'` is `rm` and `$'#\nrm'` has a real line feed.
            word.markQuoted()
            var j = i + 2
            while j < chars.count, chars[j] != "'" {
                if chars[j] == "\\" {
                    let (decoded, nextIndex) = Self.decodeANSICEscape(chars, afterBackslash: j + 1)
                    word.text += decoded
                    j = nextIndex
                } else {
                    word.text.append(chars[j])
                    j += 1
                }
            }
            if j >= chars.count { balanced = false }
            i = min(j + 1, chars.count)
        } else if next == "(" {
            word.hasExpansion = true
            let isArithmetic = peek(2) == "("
            guard let end = ShellScan.matchParen(chars, from: i + 1) else {
                balanced = false
                let body = String(chars[min(i + 2, chars.count)...])
                if !isArithmetic { substitutions.append(body) }
                word.text += "$(" + body
                i = chars.count
                return
            }
            let body = String(chars[(i + 2)..<end])
            if isArithmetic {
                collectExpansions(from: i + 3, to: end, singleQuotesHide: true)
            } else {
                substitutions.append(body)
            }
            word.text += "$(" + body + ")"
            i = end + 1
        } else if next == "{" {
            word.hasExpansion = true
            guard let end = ShellScan.matchBrace(chars, from: i + 1) else {
                balanced = false
                word.text += String(chars[i...])
                i = chars.count
                return
            }
            var found = ExpansionScan.Found()
            ExpansionScan.parameter(chars, from: i + 2, to: end, singleQuotesHide: true, into: &found)
            substitutions += found.substitutions
            if found.evaluatesText { evaluatesText = true }
            word.text += String(chars[i...end])
            i = end + 1
        } else if next == "[" {
            word.hasExpansion = true
            var close = i + 2
            var depth = 1
            while close < chars.count {
                if chars[close] == "\\" { close += 2; continue }
                if chars[close] == "[" { depth += 1 }
                if chars[close] == "]" { depth -= 1; if depth == 0 { break } }
                close += 1
            }
            if close >= chars.count {
                balanced = false
                collectExpansions(from: i + 2, to: chars.count, singleQuotesHide: true)
                word.text += String(chars[i...])
                i = chars.count
            } else {
                collectExpansions(from: i + 2, to: close, singleQuotesHide: true)
                word.text += String(chars[i...close])
                i = close + 1
            }
        } else {
            // zsh takes flags before the name: $^p, $=p, $~p, $+p, doubled too.
            var name = 1
            while let flag = peek(name), "^=~+".contains(flag) { name += 1 }
            if let next = peek(name), next.isLetter || next.isNumber || "_@*#?$!-".contains(next) {
                word.hasExpansion = true
            }
            word.text.append("$")
            i += 1
        }
    }

    /// Decodes one escape sequence after `\` inside `$'...'` and returns its text and next index.
    private static func decodeANSICEscape(_ chars: [Character], afterBackslash index: Int) -> (String, Int) {
        guard index < chars.count else { return ("", index) }
        let c = chars[index]
        switch c {
        case "a": return ("\u{07}", index + 1)
        case "b": return ("\u{08}", index + 1)
        case "e", "E": return ("\u{1B}", index + 1)
        case "f": return ("\u{0C}", index + 1)
        case "n": return ("\n", index + 1)
        case "r": return ("\r", index + 1)
        case "t": return ("\t", index + 1)
        case "v": return ("\u{0B}", index + 1)
        case "\\", "'", "\"", "?": return (String(c), index + 1)
        case "c":
            guard index + 1 < chars.count else { return ("\\c", index + 1) }
            let next = chars[index + 1]
            if let ascii = next.asciiValue, let scalar = Unicode.Scalar(UInt32(ascii & 0x1F)) {
                return (String(Character(scalar)), index + 2)
            }
            return (String(next), index + 2)
        case "x":
            return decodeRadixEscape(chars, from: index + 1, maxDigits: 2, radix: 16, fallback: "\\x")
        case "u":
            return decodeRadixEscape(chars, from: index + 1, maxDigits: 4, radix: 16, fallback: "\\u")
        case "U":
            return decodeRadixEscape(chars, from: index + 1, maxDigits: 8, radix: 16, fallback: "\\U")
        case "0"..."7":
            return decodeRadixEscape(chars, from: index, maxDigits: 3, radix: 8, fallback: "\\")
        default:
            return ("\\" + String(c), index + 1)
        }
    }

    private static func decodeRadixEscape(
        _ chars: [Character], from start: Int, maxDigits: Int, radix: Int, fallback: String
    ) -> (String, Int) {
        var k = start
        var digits = ""
        while k < chars.count, digits.count < maxDigits {
            let d = chars[k]
            let valid = radix == 8 ? ("0"..."7").contains(d) : d.isHexDigit
            guard valid else { break }
            digits.append(d)
            k += 1
        }
        guard !digits.isEmpty, let value = UInt32(digits, radix: radix), let scalar = Unicode.Scalar(value) else {
            return (fallback, k)
        }
        return (String(Character(scalar)), k)
    }
}
