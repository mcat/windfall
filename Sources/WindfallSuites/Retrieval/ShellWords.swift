// A small zsh word splitter for command templates. It is not the risk
// classifier's parser and makes no safety decisions: it only needs to find
// simple commands, their words after quote removal, and the bodies of
// command and process substitutions.

/// One simple command: its words after quote removal, without redirections.
struct ShellSimpleCommand: Sendable, Equatable {
    var words: [String] = []
    /// Bodies of `$(...)`, backticks, `<(...)` and `>(...)` in any word, in order.
    var substitutions: [String] = []
}

/// Simple commands and the operators between them.
struct ShellCommandList: Sendable, Equatable {
    var commands: [ShellSimpleCommand] = []
    /// `joiners[i]` sits before `commands[i]`: "" for the first, then "|" or ";".
    var joiners: [String] = []
}

enum ShellWords {
    /// Splits `text` into simple commands. `|` and `|&` join with "|"; `;`,
    /// `&&`, `||`, `&`, newlines and parentheses all join with ";".
    /// Redirections and their targets are dropped; here-document bodies are skipped.
    static func split(_ text: String) -> ShellCommandList {
        var scanner = Scanner(Array(text))
        scanner.run()
        return scanner.list
    }

    private struct Scanner {
        let chars: [Character]
        var i = 0
        var list = ShellCommandList()
        var current = ShellSimpleCommand()
        var word: String?
        var skipNextWord = false
        var pendingJoiner: String?
        var heredocs: [(delimiter: String, stripTabs: Bool)] = []

        init(_ chars: [Character]) {
            self.chars = chars
        }

        func at(_ index: Int) -> Character? {
            index >= 0 && index < chars.count ? chars[index] : nil
        }

        func peek(_ offset: Int = 1) -> Character? { at(i + offset) }

        mutating func append(_ text: String) {
            word = (word ?? "") + text
        }

        mutating func endWord() {
            guard let finished = word else { return }
            word = nil
            if skipNextWord {
                skipNextWord = false
            } else {
                current.words.append(finished)
            }
        }

        mutating func finishCommand() {
            endWord()
            if !current.words.isEmpty {
                list.joiners.append(list.commands.isEmpty ? "" : (pendingJoiner ?? ";"))
                list.commands.append(current)
                pendingJoiner = nil
            }
            current = ShellSimpleCommand()
        }

        /// A pipe wins over any other operator seen since the last command.
        mutating func sawOperator(_ joiner: String) {
            finishCommand()
            if pendingJoiner != "|" { pendingJoiner = joiner }
        }

        mutating func run() {
            while i < chars.count {
                let c = chars[i]
                switch c {
                case " ", "\t":
                    endWord()
                    i += 1
                case "\n":
                    sawOperator(";")
                    i += 1
                    skipHeredocBodies()
                case "#" where word == nil:
                    while i < chars.count, chars[i] != "\n" { i += 1 }
                case "\\":
                    if let next = peek(), next != "\n" { append(String(next)) }
                    i += 2
                case "'":
                    i += 1
                    var text = ""
                    while let ch = at(i), ch != "'" {
                        text.append(ch)
                        i += 1
                    }
                    i += 1
                    append(text)
                case "\"":
                    i += 1
                    readDoubleQuoted()
                case "$":
                    readDollar()
                case "`":
                    i += 1
                    let body = readBackticks()
                    current.substitutions.append(body)
                    append("`" + body + "`")
                case "<" where peek() == "(" && word == nil, ">" where peek() == "(" && word == nil:
                    i += 1
                    let body = readBalanced(open: "(", close: ")")
                    current.substitutions.append(body)
                    append("\(c)(" + body + ")")
                case "<", ">":
                    readRedirection()
                case "&" where peek() == ">":
                    readRedirection()
                case "|":
                    if peek() == "|" {
                        i += 2
                        sawOperator(";")
                    } else {
                        i += peek() == "&" ? 2 : 1
                        sawOperator("|")
                    }
                case "&", ";":
                    let next = peek()
                    let double = (c == "&" && next == "&") || (c == ";" && (next == ";" || next == "|" || next == "&"))
                    i += double ? 2 : 1
                    sawOperator(";")
                case "(" where word != nil:
                    // A glob qualifier or pattern group such as `*(.)` stays part of the word.
                    append("(" + readBalanced(open: "(", close: ")") + ")")
                case "(", ")":
                    i += 1
                    sawOperator(";")
                case "{" where word == nil && (peek() == " " || peek() == "\n" || peek() == nil):
                    i += 1
                    sawOperator(";")
                case "}" where word == nil:
                    i += 1
                    sawOperator(";")
                default:
                    append(String(c))
                    i += 1
                }
            }
            finishCommand()
        }

        mutating func readBackticks() -> String {
            var body = ""
            while let ch = at(i), ch != "`" {
                if ch == "\\", let next = peek() {
                    body.append(next)
                    i += 2
                    continue
                }
                body.append(ch)
                i += 1
            }
            i += 1
            return body
        }

        mutating func readDoubleQuoted() {
            var text = ""
            while let c = at(i), c != "\"" {
                if c == "\\", let next = peek(), "\"\\$`\n".contains(next) {
                    text.append(next)
                    i += 2
                } else if c == "$", peek() == "(", peek(2) != "(" {
                    i += 1
                    let body = readBalanced(open: "(", close: ")")
                    current.substitutions.append(body)
                    text += "$(" + body + ")"
                } else if c == "`" {
                    i += 1
                    let body = readBackticks()
                    current.substitutions.append(body)
                    text += "`" + body + "`"
                } else {
                    text.append(c)
                    i += 1
                }
            }
            i += 1
            append(text)
        }

        mutating func readDollar() {
            switch peek() {
            case "'":
                i += 2
                var text = ""
                while let ch = at(i), ch != "'" {
                    if ch == "\\", let next = peek() {
                        text.append(next)
                        i += 2
                        continue
                    }
                    text.append(ch)
                    i += 1
                }
                i += 1
                append(text)
            case "(" where peek(2) == "(":
                i += 1
                append("$(" + readBalanced(open: "(", close: ")") + ")")
            case "(":
                i += 1
                let body = readBalanced(open: "(", close: ")")
                current.substitutions.append(body)
                append("$(" + body + ")")
            case "{":
                i += 1
                append("${" + readBalanced(open: "{", close: "}") + "}")
            default:
                append("$")
                i += 1
            }
        }

        /// Reads from the opening bracket at `i` to its match, honoring quotes. Returns the inside.
        mutating func readBalanced(open: Character, close: Character) -> String {
            i += 1
            var depth = 1
            var body = ""
            var quote: Character?
            while let c = at(i) {
                if c == "\\", quote != "'", let next = peek() {
                    body.append(c)
                    body.append(next)
                    i += 2
                    continue
                }
                if let q = quote {
                    if c == q { quote = nil }
                } else if c == "'" || c == "\"" {
                    quote = c
                } else if c == open {
                    depth += 1
                } else if c == close {
                    depth -= 1
                    if depth == 0 {
                        i += 1
                        return body
                    }
                }
                body.append(c)
                i += 1
            }
            return body
        }

        mutating func readRedirection() {
            // A word made only of digits right before the operator is the fd number.
            if let pending = word, !pending.isEmpty, pending.allSatisfy(\.isNumber) {
                word = nil
            } else {
                endWord()
            }
            var op = String(chars[i])
            i += 1
            switch op {
            case "&":
                op = "&>"
                i += 1
                if at(i) == ">" { i += 1 }
            case ">":
                if at(i) == ">" { op = ">>"; i += 1 }
                if at(i) == "|" || at(i) == "!" { i += 1 }
                if at(i) == "&" { op += "&"; i += 1 }
            default:
                if at(i) == "<" {
                    op = "<<"
                    i += 1
                    if at(i) == "<" { op = "<<<"; i += 1 } else if at(i) == "-" { op = "<<-"; i += 1 }
                } else if at(i) == ">" || at(i) == "&" {
                    op += String(chars[i])
                    i += 1
                }
            }
            if op.hasSuffix("&"), let next = at(i), next.isNumber || next == "-" {
                while let ch = at(i), ch.isNumber || ch == "-" { i += 1 }
                return
            }
            while at(i) == " " || at(i) == "\t" { i += 1 }
            if op == "<<" || op == "<<-" {
                var delimiter = ""
                while let ch = at(i), !" \t\n;|&<>".contains(ch) {
                    if ch != "'" && ch != "\"" && ch != "\\" { delimiter.append(ch) }
                    i += 1
                }
                heredocs.append((delimiter, op == "<<-"))
                return
            }
            skipNextWord = true
        }

        /// After a newline, skips the bodies of here-documents opened on the line before.
        mutating func skipHeredocBodies() {
            while !heredocs.isEmpty {
                let (delimiter, stripTabs) = heredocs.removeFirst()
                while i < chars.count {
                    var line = ""
                    while let ch = at(i), ch != "\n" {
                        line.append(ch)
                        i += 1
                    }
                    i += 1
                    let candidate = stripTabs ? String(line.drop(while: { $0 == "\t" })) : line
                    if candidate == delimiter { break }
                }
            }
        }
    }
}
