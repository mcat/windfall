// A small reader for sed scripts. It finds the commands that write files
// (`w`, `W` and the `w` flag of `s`) or run programs (`e` and the `e` flag),
// skipping regex addresses, replacement text, comments and appended text.

enum SedScript {
    struct Effects: OptionSet, Sendable {
        let rawValue: Int
        static let writesFile = Effects(rawValue: 1)
        static let runsCommand = Effects(rawValue: 2)
        /// Text BSD sed and GNU sed can read differently, such as `\]` or `\/` inside `[...]`.
        static let unclear = Effects(rawValue: 4)
    }

    struct Analysis: Sendable, Equatable {
        var effects: Effects = []
        /// Literal shell commands passed to `e <command>` (GNU sed).
        var literalCommands: [String] = []
        /// True when `e` or `s///e` runs the pattern space as a shell command.
        var runsPatternSpace = false
    }

    /// What `script` does besides printing.
    static func effects(of script: String) -> Effects {
        analyze(script).effects
    }

    /// Full analysis of `script`, including literal `e <command>` strings.
    static func analyze(_ script: String) -> Analysis {
        // Code points, as sed reads them: `w` followed by a combining mark is still `w`.
        var reader = Reader(chars: ShellLexer.codePoints(script))
        return reader.run()
    }

    private struct Reader {
        let chars: [Character]
        var i = 0
        var analysis = Analysis()

        init(chars: [Character]) {
            self.chars = chars
        }

        mutating func run() -> Analysis {
            while i < chars.count {
                skip { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == ";" || $0 == "}" }
                guard i < chars.count else { break }
                skipAddress()
                skip { $0 == " " || $0 == "\t" || $0 == "!" }
                guard i < chars.count else { break }
                let command = chars[i]
                i += 1
                switch command {
                case "{":
                    continue
                case "#":
                    // In sed, `#` comments run to `\n` only: `;` does not end one, and a
                    // trailing `\` does not join the next line onto the comment.
                    while i < chars.count, chars[i] != "\n" { i += 1 }
                case "s":
                    substitute()
                case "y":
                    if i < chars.count {
                        let delimiter = chars[i]
                        i += 1
                        _ = plainPart(until: delimiter) && plainPart(until: delimiter)
                    }
                case "w", "W":
                    analysis.effects.insert(.writesFile)
                    skipLine()
                case "e":
                    analysis.effects.insert(.runsCommand)
                    readExecCommand()
                case "a", "i", "c", "r", "R", "b", "t", "T", ":", "q", "Q", "l", "L", "v":
                    skipLine()
                default:
                    break
                }
            }
            return analysis
        }

        private mutating func skip(while predicate: (Character) -> Bool) {
            while i < chars.count, predicate(chars[i]) { i += 1 }
        }

        /// Text up to an unescaped newline or `;`.
        private mutating func skipLine() {
            while i < chars.count, chars[i] != "\n", chars[i] != ";" {
                if chars[i] == "\\", i + 1 < chars.count { i += 1 }
                i += 1
            }
        }

        /// GNU sed's `e`: with no argument before `\n`, `;` or `}` it runs the pattern space;
        /// otherwise the rest of the command up to `\n` or `;` is the shell command it runs.
        private mutating func readExecCommand() {
            skip { $0 == " " || $0 == "\t" }
            let start = i
            while i < chars.count, chars[i] != "\n", chars[i] != ";" {
                if chars[i] == "\\", i + 1 < chars.count {
                    i += 2
                    continue
                }
                if chars[i] == "}", start == i { break }
                i += 1
            }
            let text = String(chars[start..<i]).trimmingCharacters(in: .whitespaces)
            if text.isEmpty {
                analysis.runsPatternSpace = true
            } else {
                analysis.literalCommands.append(text)
            }
        }

        /// Line numbers, `$`, `/regex/`, `\cregexc`, ranges and steps.
        private mutating func skipAddress() {
            var parts = 0
            while i < chars.count, parts < 2 {
                let c = chars[i]
                if c.isNumber || c == "$" || c == "~" || c == "+" {
                    skip { $0.isNumber || $0 == "$" || $0 == "~" || $0 == "+" }
                } else if c == "/" {
                    delimitedRegex()
                    skip { $0 == "I" || $0 == "M" }
                } else if c == "\\", i + 1 < chars.count {
                    i += 1
                    delimitedRegex()
                    skip { $0 == "I" || $0 == "M" }
                } else {
                    return
                }
                parts += 1
                skip { $0 == " " || $0 == "\t" }
                if i < chars.count, chars[i] == "," {
                    i += 1
                    skip { $0 == " " || $0 == "\t" }
                } else {
                    return
                }
            }
        }

        /// Reads a regex address starting at its delimiter.
        private mutating func delimitedRegex() {
            guard i < chars.count else { return }
            let delimiter = chars[i]
            i += 1
            _ = regexPart(until: delimiter)
        }

        /// Advances past the next unescaped `delimiter` in a regex, skipping delimiters inside
        /// `[...]` bracket expressions (`[/]`, `[]/]`, `[[:alpha:]/]`), as sed does. Stops at
        /// an unescaped newline when the delimiter is not `\n`, since sed does not carry an
        /// unclosed regex onto the next line.
        private mutating func regexPart(until delimiter: Character) -> Bool {
            var bracketStart: Int?
            while i < chars.count {
                let pos = i
                let c = chars[i]
                if c == "\n", delimiter != "\n" { return false }
                if let open = bracketStart {
                    // POSIX BRE treats `\` inside `[...]` as literal, while GNU sed `-E` can
                    // read `\]` or `\/` as escaped; mark that ambiguity so it cannot hide code.
                    if c == "\\", pos + 1 < chars.count, chars[pos + 1] == "]" || chars[pos + 1] == delimiter {
                        analysis.effects.insert(.unclear)
                    }
                    let first = open + 1 == pos || (open + 2 == pos && chars[open + 1] == "^")
                    if c == "]", !first {
                        bracketStart = nil
                        i += 1
                        continue
                    }
                    if c == "[", let end = classEnd(from: pos) {
                        i = end
                        continue
                    }
                    i += 1
                    continue
                }
                i += 1
                if c == "\\" {
                    if i < chars.count { i += 1 }
                    continue
                }
                if c == delimiter { return true }
                if c == "[" { bracketStart = pos }
            }
            return false
        }

        /// The index after `[:alpha:]`, `[.x.]` or `[=x=]` opening at `start` inside `[...]`.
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

        /// Advances past the next unescaped `delimiter` in replacement or `y` text, where `[`
        /// does not open a bracket expression. Stops at an unescaped newline unless `delimiter` is `\n`.
        private mutating func plainPart(until delimiter: Character) -> Bool {
            while i < chars.count {
                let c = chars[i]
                if c == "\n", delimiter != "\n" { return false }
                i += 1
                if c == "\\" {
                    if i < chars.count { i += 1 }
                    continue
                }
                if c == delimiter { return true }
            }
            return false
        }

        /// `s/regex/replacement/flags`: checks the flags for `w` and `e`.
        private mutating func substitute() {
            guard i < chars.count else { return }
            let delimiter = chars[i]
            i += 1
            guard regexPart(until: delimiter), plainPart(until: delimiter) else { return }
            while i < chars.count {
                let c = chars[i]
                if c == "w" {
                    analysis.effects.insert(.writesFile)
                    skipLine()
                    return
                }
                if c == "e" {
                    analysis.effects.insert(.runsCommand)
                    analysis.runsPatternSpace = true
                }
                if c == ";" || c == "\n" || c == "}" { return }
                i += 1
            }
        }
    }
}
