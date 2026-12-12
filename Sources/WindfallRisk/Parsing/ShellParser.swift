// Groups lexer tokens into simple commands and pipelines.

/// A redirection such as `> out.txt` or `2>&1`.
struct Redirection: Sendable, Hashable {
    var op: String
    var target: String
    /// The text fed to stdin by a here-document (`<<`, `<<-`) or here-string (`<<<`).
    var body: String?

    init(op: String, target: String, body: String? = nil) {
        self.op = op
        self.target = target
        self.body = body
    }

    /// True for `<<`, `<<-` and `<<<`.
    var isHereInput: Bool {
        let bare = op.drop(while: { $0.isNumber })
        return bare == "<<" || bare == "<<-" || bare == "<<<"
    }

    /// True for operators that replace the target's contents.
    var truncates: Bool {
        let bare = op.drop(while: { $0.isNumber })
        switch bare {
        case ">", ">|", ">!", "&>", "&>|", "&>!":
            return true
        case ">&":
            // `2>&1` and `>&-` duplicate or close a descriptor; anything else is a file.
            return !(target.allSatisfy(\.isNumber) || target == "-")
        default:
            return false
        }
    }

    /// True for operators that append to the target.
    var appends: Bool {
        let bare = op.drop(while: { $0.isNumber })
        return bare.hasPrefix(">>") || bare.hasPrefix("&>>")
    }
}

/// One command with its words, leading assignments and redirections.
struct SimpleCommand: Sendable, Hashable {
    var assignments: [String] = []
    var words: [ShellWord] = []
    var redirections: [Redirection] = []

    var argv: [String] { words.map(\.text) }
    var isEmpty: Bool { assignments.isEmpty && words.isEmpty && redirections.isEmpty }
}

/// Commands joined by `|`.
struct Pipeline: Sendable, Hashable {
    var commands: [SimpleCommand] = []
}

/// Where a simple command's words and redirections are in the parsed text, in
/// code points (`ShellLexer.codePoints`). Kept apart from `SimpleCommand`, so
/// commands compare as before; a repair uses it to edit the text
/// (`PipedInputRepairer`).
struct CommandLayout: Sendable, Hashable {
    /// One range per entry of `SimpleCommand.words`.
    var words: [Range<Int>] = []
    /// One entry per entry of `SimpleCommand.redirections`.
    var redirections: [RedirectionLayout] = []
}

/// Where a redirection is in the parsed text.
struct RedirectionLayout: Sendable, Hashable {
    /// The operator, with its descriptor number.
    var op: Range<Int>
    /// Nil when the operator has no target.
    var target: Range<Int>?
    /// A here-document's body and closing delimiter line, which come after the line break.
    var body: Range<Int>?
}

/// A parsed command line. Substitution bodies are kept as text for recursive parsing.
struct ParsedScript: Sendable {
    var pipelines: [Pipeline]
    var substitutions: [String]
    /// Names defined with `name() { ... }` or `function name`.
    var functionNames: Set<String>
    var isBalanced: Bool
    /// True when a `${(e)...}` flag evaluates text as shell code.
    var evaluatesText: Bool = false
    /// One layout per command of `pipelines`, in the same order.
    var layouts: [[CommandLayout]] = []
}

enum ShellParser {
    /// Parses one level. Substitution bodies are returned as text, not parsed.
    static func parse(_ text: String, comments: Bool = true) -> ParsedScript {
        let lexed = ShellLexer.lex(text, comments: comments)
        var builder = Builder(tokens: lexed.tokens, heredocBodies: lexed.heredocBodies,
                              spans: lexed.tokenSpans, heredocSpans: lexed.heredocSpans)
        builder.run()
        return ParsedScript(
            pipelines: builder.pipelines,
            substitutions: lexed.substitutions,
            functionNames: builder.functionNames,
            isBalanced: lexed.isBalanced,
            evaluatesText: lexed.evaluatesText,
            layouts: builder.layouts
        )
    }

    /// Parses `text` and, recursively, every substitution body inside it.
    static func parseDeep(_ text: String, maxDepth: Int = 6) -> [ParsedScript] {
        var out: [ParsedScript] = []
        collect(text, depth: 0, maxDepth: maxDepth, into: &out)
        return out
    }

    private static func collect(_ text: String, depth: Int, maxDepth: Int, into out: inout [ParsedScript]) {
        guard depth <= maxDepth else { return }
        let parsed = parse(text)
        out.append(parsed)
        for body in parsed.substitutions {
            collect(body, depth: depth + 1, maxDepth: maxDepth, into: &out)
        }
    }

    /// True for `NAME=value`, `NAME+=value` and `NAME[i]=value`.
    static func isAssignment(_ word: String) -> Bool {
        guard let eq = word.firstIndex(of: "=") else { return false }
        var name = word[..<eq]
        if name.hasSuffix("+") { name = name.dropLast() }
        if let bracket = name.firstIndex(of: "["), name.hasSuffix("]") { name = name[..<bracket] }
        guard let first = name.first, first.isLetter || first == "_" else { return false }
        return name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    private struct Builder {
        let tokens: [ShellToken]
        var pipelines: [Pipeline] = []
        var functionNames: Set<String> = []
        private var current = Pipeline()
        private var command = SimpleCommand()
        private var pendingRedirect: String?
        private var inDoubleBracket = false
        private var heredocBodies: [String]
        // Where each part came from, kept next to the commands (`CommandLayout`).
        let spans: [Range<Int>]
        private var heredocSpans: [Range<Int>]
        var layouts: [[CommandLayout]] = []
        private var currentLayouts: [CommandLayout] = []
        private var layout = CommandLayout()
        private var pendingRedirectToken = 0

        init(tokens: [ShellToken], heredocBodies: [String], spans: [Range<Int>] = [], heredocSpans: [Range<Int>] = []) {
            self.tokens = tokens
            self.heredocBodies = heredocBodies
            self.spans = spans
            self.heredocSpans = heredocSpans
        }

        /// The text range of token `index`.
        private func span(_ index: Int) -> Range<Int> {
            index < spans.count ? spans[index] : 0..<0
        }

        mutating func run() {
            var index = 0
            while index < tokens.count {
                switch tokens[index] {
                case .word(let word):
                    addWord(word, token: index)
                case .redirect(let op):
                    if inDoubleBracket {
                        command.words.append(ShellWord(text: op))
                        layout.words.append(span(index))
                    } else {
                        if let missing = pendingRedirect {
                            // Two operators in a row: the first one has no target.
                            command.redirections.append(Redirection(op: missing, target: ""))
                            layout.redirections.append(RedirectionLayout(op: span(pendingRedirectToken)))
                        }
                        pendingRedirect = op
                        pendingRedirectToken = index
                    }
                case .op("|"), .op("|&"):
                    finishCommand()
                case .op("("):
                    if command.words.count == 1, command.assignments.isEmpty,
                       index + 1 < tokens.count, tokens[index + 1] == .op(")") {
                        functionNames.insert(command.words[0].text)
                        command = SimpleCommand()
                        layout = CommandLayout()
                        index += 1
                    } else {
                        finishPipeline()
                    }
                default:
                    finishPipeline()
                }
                index += 1
            }
            finishPipeline()
        }

        private mutating func addWord(_ word: ShellWord, token: Int) {
            if let op = pendingRedirect {
                var redirection = Redirection(op: op, target: word.text)
                var placed = RedirectionLayout(op: span(pendingRedirectToken), target: span(token))
                let bare = op.drop(while: { $0.isNumber })
                if bare == "<<" || bare == "<<-" {
                    redirection.body = heredocBodies.isEmpty ? "" : heredocBodies.removeFirst()
                    if !heredocSpans.isEmpty { placed.body = heredocSpans.removeFirst() }
                } else if bare == "<<<" {
                    redirection.body = word.text
                }
                command.redirections.append(redirection)
                layout.redirections.append(placed)
                pendingRedirect = nil
                return
            }
            // zsh ends a command at an unquoted `{` or `}` word, as in `{ ls } always { rm x }`
            // or `if [[ -d x ]] { rm -r x }`. The brace then starts the next segment.
            if !word.isQuoted, !inDoubleBracket, !command.words.isEmpty, word.text == "{" || word.text == "}" {
                finishPipeline()
            }
            if command.words.isEmpty, word.isAssignment {
                command.assignments.append(word.text)
                return
            }
            command.words.append(word)
            layout.words.append(span(token))
            if word.text == "[[" { inDoubleBracket = true }
            if word.text == "]]" { inDoubleBracket = false }
            if command.words.count == 2, command.words[0].text == "function" {
                functionNames.insert(word.text)
            }
        }

        private mutating func finishCommand() {
            if pendingRedirect != nil {
                command.redirections.append(Redirection(op: pendingRedirect!, target: ""))
                layout.redirections.append(RedirectionLayout(op: span(pendingRedirectToken)))
                pendingRedirect = nil
            }
            if !command.isEmpty {
                current.commands.append(command)
                currentLayouts.append(layout)
            }
            command = SimpleCommand()
            layout = CommandLayout()
            inDoubleBracket = false
        }

        private mutating func finishPipeline() {
            finishCommand()
            if !current.commands.isEmpty {
                pipelines.append(current)
                layouts.append(currentLayouts)
            }
            current = Pipeline()
            currentLayouts = []
        }
    }
}
