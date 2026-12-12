import Foundation

// A man page's own example commands, used to check the table parsed from the
// same page. A page whose examples use an option its table lacks is
// incomplete, or its examples are wrong, and either way the table is not used.
// An mdoc page also needs at least one example that runs its utility with an
// option before its table is used: a page with no such example cannot vouch
// for its table, and short pages without examples (afplay, afconvert,
// qlmanage, mdls, nettop) list fewer options than their binaries accept.

enum ManPageExamples {
    /// `.Dl` lines and lines of literal blocks that start with the utility's name.
    static func mdoc(_ text: String, utility: String) -> [String] {
        var out: [String] = []
        var literal = false
        for line in RoffText.logicalLines(text) {
            if line.hasPrefix(".Bd") {
                literal = line.contains("-literal") || line.contains("-unfilled")
                continue
            }
            if line.hasPrefix(".Ed") {
                literal = false
                continue
            }
            var plain: String
            if line.hasPrefix(".Dl") || line.hasPrefix(".D1") {
                plain = render(RoffText.words(line.dropFirst()).dropFirst(), utility: utility)
            } else if literal {
                plain = line.hasPrefix(".") ? render(RoffText.words(line.dropFirst())[...], utility: utility)
                    : RoffText.decode(line)
            } else {
                continue
            }
            plain = plain.trimmingCharacters(in: .whitespaces)
            for prompt in ["$ ", "% ", "# "] where plain.hasPrefix(prompt) { plain = String(plain.dropFirst(prompt.count)) }
            if plain.hasPrefix(utility + " ") { out.append(plain) }
        }
        return out
    }

    /// Lines of a git page's EXAMPLES section that start with `git ` or `$ git `.
    static func git(_ text: String) -> [String] {
        var out: [String] = []
        var inExamples = false
        for line in RoffText.logicalLines(text) {
            if line.hasPrefix(".SH") {
                inExamples = line.contains("EXAMPLE")
                continue
            }
            guard inExamples, !line.hasPrefix("."), !line.hasPrefix("'") else { continue }
            if let example = gitExample(RoffText.decode(line)) { out.append(example) }
        }
        return out
    }

    /// The command in one decoded text line of a git EXAMPLES section, if it shows one.
    static func gitExample(_ decoded: String) -> String? {
        var plain = decoded.trimmingCharacters(in: .whitespaces)
        if plain.hasPrefix("$ ") { plain = String(plain.dropFirst(2)) }
        return plain.hasPrefix("git ") && !plain.hasSuffix(":") ? plain : nil
    }

    /// What a page's examples say about the table parsed from it.
    struct Evidence: Sendable, Hashable {
        /// Example commands that run the utility (or the git subcommand).
        var runs = 0
        /// Those of them that pass at least one option word.
        var runsWithOptions = 0
        /// Some example uses an option the table lacks.
        var contradicts = false
    }

    /// Checks every example that runs `utility` against `table`. For a git
    /// subcommand, `subcommand` names it and only its examples count.
    static func evidence(_ table: FlagTable, examples: [String], utility: String, subcommand: String? = nil) -> Evidence {
        var evidence = Evidence()
        for example in examples {
            for script in ShellParser.parseDeep(example) {
                for pipeline in script.pipelines {
                    for command in pipeline.commands {
                        guard let words = CommandWords.effective(command) else { continue }
                        let argv = CommandUnwrapper.unwrap(words).argv
                        guard let first = argv.first, CommandWords.baseName(first) == utility else { continue }
                        var args = Array(argv.dropFirst())
                        if let subcommand {
                            guard args.first == subcommand else { continue }
                            args.removeFirst()
                        }
                        evidence.runs += 1
                        if args.contains(where: { $0.hasPrefix("-") && $0 != "-" && $0 != "--" }) {
                            evidence.runsWithOptions += 1
                        }
                        if !FlagScanner.scan(args, table: table).unknown.isEmpty { evidence.contradicts = true }
                    }
                }
            }
        }
        return evidence
    }

    /// True when no example runs `utility` with an option `table` lacks. For a
    /// git subcommand, `subcommand` names it and only its examples count.
    static func agree(_ table: FlagTable, examples: [String], utility: String, subcommand: String? = nil) -> Bool {
        !evidence(table, examples: examples, utility: utility, subcommand: subcommand).contradicts
    }

    /// True when an mdoc page's examples vouch for its table: at least one runs
    /// `utility` with an option, and none uses an option the table lacks. A page
    /// with no such example gives no evidence that its table is complete, so
    /// the table is not used.
    static func vouch(_ table: FlagTable, examples: [String], utility: String) -> Bool {
        let found = evidence(table, examples: examples, utility: utility)
        return found.runsWithOptions > 0 && !found.contradicts
    }

    /// An mdoc macro line as the command text it prints: `Nm` alone is the
    /// utility, `Fl` adds a dash (`Fl Fl x` two), and punctuation gets none.
    static func render(_ words: ArraySlice<String>, utility: String) -> String {
        var out = ""
        var dashes = 0
        var flWithoutArgs = false
        var join = false
        for word in words {
            if MdocFlagParser.callable.contains(word) {
                if word == "Fl" {
                    dashes = flWithoutArgs ? 2 : 1
                    flWithoutArgs = true
                } else {
                    if word == "Ns" { join = true } else { dashes = 0 }
                    flWithoutArgs = false
                }
                continue
            }
            flWithoutArgs = false
            let text = RoffText.decode(word)
            let isDelimiter = MdocFlagParser.delimiters.contains(word)
            if !(out.isEmpty || join || isDelimiter) { out += " " }
            out += (dashes > 0 && !isDelimiter ? String(repeating: "-", count: dashes) : "") + text
            join = false
        }
        if words.first == "Nm", out.isEmpty { return utility }
        if words.first == "Nm", !out.hasPrefix(utility) { return utility + " " + out }
        return out
    }
}
