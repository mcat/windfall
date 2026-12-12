// A small reader for awk programs. It finds what a program does besides reading
// and printing: `system`, pipes to and from commands (`|`, gawk's `|&`, and
// `| getline`), output redirection in `print` and `printf` (`>` and `>>`), and
// gawk's `@` directives and indirect calls. Strings, regex literals and comments
// are skipped, so `/a|b/`, `"x > y"` and `$1 > 5` outside a print are not effects.
//
// Reading a regex as division is no safer than the reverse, since a `"` or `#` in it
// would hide the code after it. So `/` is read as awk's grammar has it: division after an
// operand, a regex after an operator or where a statement starts, the header of `if`,
// `while` and `for` included. Where awks differ the program is reported as `unclear`.

enum AwkProgram {
    struct Effects: OptionSet, Sendable {
        let rawValue: Int
        /// Runs a command given as one string literal: `system("date")`, `print | "sort"`.
        static let runsCommand = Effects(rawValue: 1)
        /// Runs a command that is not one string literal: `print | $0`, `system(c)`, `"ls " d | getline`.
        static let runsComputedCommand = Effects(rawValue: 2)
        /// Writes to a file named by one string literal: `print > "out.txt"`.
        static let writesFile = Effects(rawValue: 4)
        /// Writes to a file whose name is not one string literal: `print > $1`, `print > ($1 ".txt")`.
        static let writesComputedFile = Effects(rawValue: 8)
        /// gawk's `@include`, `@load` or an indirect call such as `@f("x")`.
        static let usesDirective = Effects(rawValue: 16)
        /// Text awks read differently: a regex with a `/` inside brackets, a `/` after
        /// `case` (a variable in macOS awk), or a backslash and a lone carriage return.
        static let unclear = Effects(rawValue: 32)

        static let runs: Effects = [.runsCommand, .runsComputedCommand]
    }

    struct Analysis: Sendable, Equatable {
        var effects: Effects = []
        /// Literal command strings passed to `system(...)`, `| ...` or `... | getline`.
        var literalCommands: [String] = []
    }

    /// What `program` does besides reading input and printing to stdout.
    static func effects(of program: String) -> Effects {
        analyze(program).effects
    }

    /// Full analysis of `program`, including extracted literal command strings.
    static func analyze(_ program: String) -> Analysis {
        // Code points, as awk reads bytes: a quote joined with a mark is still a quote.
        var reader = Reader(chars: ShellLexer.codePoints(program))
        return reader.run()
    }

    private enum Token {
        /// Start of the program or of a statement: after a newline, `;`, `{` or `}`.
        case boundary
        /// An operator or `(`, `[`, `,`: an operand comes next.
        case op
        /// A name, number, field, `)`, `]` or regex: an operator comes next.
        case operand
        case string
        /// `print`, `printf`, `return` and the like, which an expression follows.
        case keyword
    }

    private struct Reader {
        let chars: [Character]
        var i = 0
        var effects: Effects = []
        var literalCommands: [String] = []
        var last: Token = .boundary
        var beforeLast: Token = .boundary
        /// Start index of the current expression when it might be a literal before `| getline`.
        var exprStart: Int? = 0
        /// Parenthesis and bracket depth.
        var depth = 0
        /// For each open parenthesis or bracket, whether it holds the header of `if`, `while` or `for`.
        var headers: [Bool] = []
        /// True right after the word `if`, `while` or `for`.
        var headerWord = false
        /// The depth at `print` or `printf` while its statement lasts.
        var printDepth: Int?

        static let expressionKeywords: Set<String> = ["print", "printf", "return", "exit", "do", "else"]

        init(chars: [Character]) {
            self.chars = chars
        }

        mutating func run() -> Analysis {
            while i < chars.count {
                let c = chars[i]
                switch c {
                case " ", "\t", "\r":
                    i += 1
                case "\\":
                    // A backslash before a newline, or before CR LF, joins the lines. macOS awk
                    // drops any character after `\\` and CR, so a lone CR could hide a quote.
                    if let end = continuationEnd(at: i) {
                        i = end
                    } else {
                        if next == "\r" { effects.insert(.unclear) }
                        i += 1
                    }
                case "\n":
                    // A print statement can go on after a newline that follows a comma,
                    // so the newline does not end it; reading on only finds more.
                    i += 1
                    push(.boundary)
                case "#":
                    while i < chars.count, chars[i] != "\n" { i += 1 }
                case "\"":
                    // awk refuses a string left open at the end of a line; read the next line as code.
                    if let end = Self.stringEnd(chars, from: i) {
                        i = end
                    } else {
                        while i < chars.count, chars[i] != "\n" { i += 1 }
                    }
                    push(.string)
                case "/":
                    if last == .boundary || last == .op || last == .keyword, let end = regexEnd() {
                        i = end
                        push(.operand)
                    } else {
                        i += next == "=" ? 2 : 1
                        push(.op)
                    }
                case "(", "[":
                    headers.append(c == "(" && headerWord)
                    depth += 1
                    i += 1
                    push(.op)
                case ")", "]":
                    depth = max(0, depth - 1)
                    if let start = printDepth, depth < start { printDepth = nil }
                    i += 1
                    // After the header of if, while or for comes a statement.
                    push(headers.popLast() == true ? .boundary : .operand)
                case ";":
                    if let start = printDepth, depth <= start { printDepth = nil }
                    i += 1
                    push(.boundary)
                case "{", "}":
                    if c == "}" { printDepth = nil }
                    i += 1
                    push(.boundary)
                case "|":
                    pipe()
                case ">":
                    redirect()
                case "@":
                    effects.insert(.usesDirective)
                    i += 1
                    push(.op)
                case "+", "-":
                    if next == c {
                        // `x++ / 2` divides: treat ++ and -- as the end of an operand.
                        i += 2
                        push(.operand)
                    } else {
                        i += 1
                        push(.op)
                    }
                case "$":
                    i += 1
                    push(.op)
                default:
                    if Self.isNameStart(c) {
                        name()
                    } else if c.isASCII, c.isNumber {
                        while i < chars.count, Self.isNamePart(chars[i]) || chars[i] == "." { i += 1 }
                        push(.operand)
                    } else {
                        i += 1
                        push(.op)
                    }
                }
            }
            return Analysis(effects: effects, literalCommands: literalCommands)
        }

        private var next: Character? { i + 1 < chars.count ? chars[i + 1] : nil }

        private mutating func push(_ token: Token) {
            if token == .boundary || token == .keyword {
                exprStart = i
            } else if token == .op, i == 0 || chars[i - 1] != "(" {
                exprStart = i
            }
            beforeLast = last
            last = token
            headerWord = false
        }

        private mutating func name() {
            let start = i
            while i < chars.count, Self.isNamePart(chars[i]) { i += 1 }
            let word = String(chars[start..<i])
            switch word {
            case "system":
                if let command = systemLiteralArgument() {
                    effects.insert(.runsCommand)
                    literalCommands.append(command)
                } else {
                    effects.insert(.runsComputedCommand)
                }
                push(.operand)
            case "print", "printf":
                printDepth = depth
                push(.keyword)
            case "if", "while", "for":
                push(.operand)
                headerWord = true
            case "case":
                // gawk's switch label, which a regex may follow; a variable in macOS awk.
                let after = skipBlanks(from: i, newlines: true)
                if after < chars.count, chars[after] == "/" { effects.insert(.unclear) }
                push(.operand)
            default:
                push(Self.expressionKeywords.contains(word) ? .keyword : .operand)
            }
        }

        /// `system("...")` or `system(("..."))` with one string literal inside; returns its text.
        private func systemLiteralArgument() -> String? {
            var k = skipBlanks(from: i, newlines: true)
            guard k < chars.count, chars[k] == "(" else { return nil }
            guard let (text, end) = singleLiteral(from: k + 1, newlines: true) else { return nil }
            k = skipBlanks(from: end, newlines: true)
            return k < chars.count && chars[k] == ")" ? text : nil
        }

        /// `||`, an output pipe `| cmd` or `|& cmd`, or an input pipe `cmd | getline`.
        private mutating func pipe() {
            if next == "|" {
                i += 2
                push(.op)
                return
            }
            let pipeIndex = i
            i += next == "&" ? 2 : 1
            let after = skipBlanks(from: i, newlines: true)
            if word(at: after) == "getline" {
                // The command is what stands before the pipe: one literal (maybe parenthesised), not joined.
                if let start = exprStart, let (text, end) = singleLiteral(from: start, newlines: true),
                   skipBlanks(from: end, newlines: true) == pipeIndex {
                    effects.insert(.runsCommand)
                    literalCommands.append(text)
                } else {
                    effects.insert(.runsComputedCommand)
                }
            } else if let command = targetLiteral(from: i, newlines: true) {
                effects.insert(.runsCommand)
                literalCommands.append(command)
            } else {
                effects.insert(.runsComputedCommand)
            }
            push(.op)
        }

        /// `>` and `>>` redirect output only at the top level of a print statement;
        /// elsewhere, and inside parentheses or brackets, `>` compares.
        private mutating func redirect() {
            if next == "=" {
                i += 2
                push(.op)
                return
            }
            i += next == ">" ? 2 : 1
            if let start = printDepth, depth == start {
                effects.insert(targetLiteral(from: i, newlines: false) != nil ? .writesFile : .writesComputedFile)
            }
            push(.op)
        }

        /// Reads one string literal from `start`, optionally wrapped in balanced parentheses.
        private func singleLiteral(from start: Int, newlines: Bool) -> (text: String, end: Int)? {
            var k = skipBlanks(from: start, newlines: newlines)
            var parens = 0
            while k < chars.count, chars[k] == "(" {
                parens += 1
                k = skipBlanks(from: k + 1, newlines: newlines)
            }
            guard k < chars.count, chars[k] == "\"", let end = Self.stringEnd(chars, from: k) else { return nil }
            let text = Self.unescapeString(chars, from: k, to: end)
            k = skipBlanks(from: end, newlines: newlines)
            while parens > 0 {
                guard k < chars.count, chars[k] == ")" else { return nil }
                parens -= 1
                k = skipBlanks(from: k + 1, newlines: newlines)
            }
            return (text, k)
        }

        /// The literal target text when the text from `start` is one string literal, maybe in
        /// parentheses, and then the statement ends; nil otherwise.
        private func targetLiteral(from start: Int, newlines: Bool) -> String? {
            guard let (text, k) = singleLiteral(from: start, newlines: newlines) else { return nil }
            return k >= chars.count || [";", "}", "\n", "#"].contains(chars[k]) ? text : nil
        }

        /// The index after the regex that starts at `i`, or nil when it does not close on
        /// this line, so the `/` is read as division. awk ends a regex at the first
        /// unescaped `/`; gawk skips one inside brackets. When they differ, the program is
        /// `unclear` and the earlier end is used, so more of the text is read as code.
        private mutating func regexEnd() -> Int? {
            var k = i + 1
            var bracketStart: Int?
            while k < chars.count {
                let c = chars[k]
                if c == "\n" { return nil }
                if c == "\\" {
                    k += 2
                    continue
                }
                if let open = bracketStart {
                    // `]` right after `[` or `[^` is a literal; `[:alpha:]` is a class.
                    let first = open + 1 == k || (open + 2 == k && chars[open + 1] == "^")
                    if c == "]", !first {
                        bracketStart = nil
                    } else if c == "[", let end = classEnd(from: k) {
                        k = end
                        continue
                    }
                } else if c == "[" {
                    bracketStart = k
                }
                if c == "/" {
                    if bracketStart != nil { effects.insert(.unclear) }
                    return k + 1
                }
                k += 1
            }
            return nil
        }

        /// The index after `[:alpha:]`, `[.x.]` or `[=x=]` opening at `start` inside a
        /// bracket, or nil when there is none on this line.
        private func classEnd(from start: Int) -> Int? {
            guard start + 1 < chars.count, [":", ".", "="].contains(chars[start + 1]) else { return nil }
            let close = chars[start + 1]
            var m = start + 2
            while m + 1 < chars.count, chars[m] != "\n" {
                if chars[m] == close, chars[m + 1] == "]" { return m + 2 }
                m += 1
            }
            return nil
        }

        private func skipBlanks(from start: Int, newlines: Bool) -> Int {
            var k = start
            while k < chars.count {
                let c = chars[k]
                if c == " " || c == "\t" || c == "\r" || (newlines && c == "\n") {
                    k += 1
                } else if let end = continuationEnd(at: k) {
                    k = end
                } else {
                    break
                }
            }
            return k
        }

        /// The index after a backslash and the line break it hides, LF or CR LF, or nil.
        private func continuationEnd(at start: Int) -> Int? {
            guard chars[start] == "\\", start + 1 < chars.count else { return nil }
            if chars[start + 1] == "\n" { return start + 2 }
            let crlf = chars[start + 1] == "\r" && start + 2 < chars.count && chars[start + 2] == "\n"
            return crlf ? start + 3 : nil
        }

        private func word(at start: Int) -> String? {
            guard start < chars.count, Self.isNameStart(chars[start]) else { return nil }
            var k = start
            while k < chars.count, Self.isNamePart(chars[k]) { k += 1 }
            return String(chars[start..<k])
        }

        /// The index after the string that opens at `start`, or nil when it is not closed
        /// on this line. A backslash escapes the next character, a newline included.
        static func stringEnd(_ chars: [Character], from start: Int) -> Int? {
            var k = start + 1
            while k < chars.count {
                switch chars[k] {
                case "\\": k += 2
                case "\"": return k + 1
                case "\n": return nil
                default: k += 1
                }
            }
            return nil
        }

        /// Unescapes an awk string literal `chars[start..<end]` (`"` to `"`).
        static func unescapeString(_ chars: [Character], from start: Int, to end: Int) -> String {
            var out = ""
            var k = start + 1
            let limit = end - 1
            while k < limit {
                if chars[k] == "\\", k + 1 < limit {
                    k += 1
                    switch chars[k] {
                    case "n": out.append("\n")
                    case "t": out.append("\t")
                    case "r": out.append("\r")
                    default: out.append(chars[k])
                    }
                } else {
                    out.append(chars[k])
                }
                k += 1
            }
            return out
        }

        static func isNameStart(_ c: Character) -> Bool {
            c.isASCII && (c.isLetter || c == "_")
        }

        static func isNamePart(_ c: Character) -> Bool {
            c.isASCII && (c.isLetter || c.isNumber || c == "_")
        }
    }
}
