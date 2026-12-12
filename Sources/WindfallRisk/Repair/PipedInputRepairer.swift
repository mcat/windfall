import Foundation
import WindfallKit

/// The repair of `HarnessFeatures.stdinRepair` (Evals/experiments/stdin-mechanism.md).
/// With piped input, the first simple command of the line is the one the pipe
/// feeds. This leaves out of it the operands that name files it reads in
/// place of standard input, and the redirections that feed it a file (`<`,
/// `0<`, `<>`, `PipedInputRule.readsFile`), so the command reads the piped
/// input. Every operand it leaves out is also one `PipedInputRule` counts as
/// a possible input file (`PipedInputRule.inputOperands`).
///
/// The first command's arguments are read with the repair's own option table
/// (PipedInputReaders.swift), so an option's value is never taken for a file.
/// The repair is made only when all of these hold:
/// - the first command is a utility in that table, every option it gives is
///   in the table, and none makes it walk folders, edit files in place or
///   read something else (`grep -r`, `sed -i`, `gzip` without `-c`,
///   `base64 -i FILE`, `md5 -s`);
/// - for a utility that stops reading options at its first operand (cat,
///   head, sed, awk), no word after that operand starts with `-` or `+`;
/// - it does not take its program or patterns from standard input (`awk -f -`,
///   `jq -f /dev/stdin`), names no other file next to standard input
///   (`cat - notes`), and has no more files than it reads (`uniq in out`);
/// - nothing it leaves out is a device, a path outside the folder (`/etc/x`,
///   `~/x`, `../x`, `$HOME/x`) or a name with an expansion in it, and the
///   repaired line names none of them again, by last path part, in any
///   letter case or through a glob (`sort -o F f`, `> $PWD/f`, `mv t f`,
///   `dd of=f`, `tee f`); no file the line writes has an expansion or a glob
///   in its name (`> "$out"`);
/// - here-documents, here-strings and `<&` stay, so a command with one of
///   them on its standard input is not repaired;
/// - no other command of the line may read the piped input: neither the first
///   command of a later pipeline, unless it never reads standard input or
///   reads its own files, nor a command or process substitution anywhere;
///   rm, cp, mv and ln with `-i` read an answer there;
/// - no command after the first runs its input as code or turns it into
///   arguments (sh, python, eval, xargs, m4, ed, sqlite3, at) or raises
///   privileges (sudo), and no awk program or sed script in the line, the
///   first command's included, runs commands, writes files, or is in a file
///   (`awk -f`, `sed -f`);
/// - the line parses with its quotes and brackets balanced, and the edited
///   text parses to the same commands, operators, assignments, substitutions
///   and other redirections, with only those words gone.
///
/// Otherwise the result is nil and the command stays as it was. The agent
/// uses the repaired command only when it has no lint error.
public struct PipedInputRepairer: PipedInputRepairing {
    public init() {}

    public func repair(_ command: String) -> PipedInputRepair? {
        Self.repair(command)
    }

    /// A stretch of the text to cut.
    struct Cut {
        var range: Range<Int>
        /// True for a word or a redirection, whose blanks go with it; false for a here-document's body.
        var isWord: Bool
    }

    static func repair(_ command: String) -> PipedInputRepair? {
        let script = ShellParser.parse(command)
        guard script.isBalanced, script.layouts.map(\.count) == script.pipelines.map(\.commands.count),
              let first = script.pipelines.first?.commands.first, !programActs(first),
              !othersReachTheInput(script, command), let reader = Reader(first) else { return nil }

        // The operands to leave out, each one also a possible input file to the lint rule.
        let ruleWords = Set((PipedInputRule.inputOperands(script.pipelines) ?? []).compactMap(\.word))
        let words = reader.files.map { $0.word }
        guard Set(words).isSubset(of: ruleWords) else { return nil }
        let places = PipedInputRule.inputRedirections(script.pipelines)
        let redirection = { (place: (pipeline: Int, command: Int, redirection: Int)) in
            script.pipelines[place.pipeline].commands[place.command].redirections[place.redirection]
        }
        let redirections = places.filter { PipedInputRule.readsFile(redirection($0)) }
        guard !words.isEmpty || !redirections.isEmpty else { return nil }

        // The names left out; the repaired line may not name them again (checked after the edit).
        let names = reader.files.map(\.text) + redirections.map { redirection($0).target }
        guard !names.contains(where: isOutsideTheFolder),
              !Self.outputs(script.pipelines, reader: reader).contains(where: isUnresolved) else { return nil }

        // The parse the edit must give: the same, without those words.
        var expected = script.pipelines
        let dropped = Set(words)
        expected[0].commands[0].words = first.words.enumerated().filter { !dropped.contains($0.offset) }.map(\.element)
        for place in redirections.sorted(by: { $0.redirection > $1.redirection }) {
            expected[place.pipeline].commands[place.command].redirections.remove(at: place.redirection)
        }
        // Then the command reads standard input: no file left, and nothing else on its standard input.
        guard let after = Reader(expected[0].commands[0]), after.files.isEmpty,
              !PipedInputRule.inputRedirections(expected).contains(where: { place in
                  replacesStandardInput(expected[place.pipeline].commands[place.command].redirections[place.redirection])
              }) else { return nil }

        let chars = ShellLexer.codePoints(command)
        var cuts: [Cut] = []
        for word in words {
            let layout = script.layouts[0][0]
            guard word < layout.words.count else { return nil }
            cuts.append(Cut(range: layout.words[word], isWord: true))
        }
        for place in redirections {
            let layouts = script.layouts[place.pipeline][place.command].redirections
            guard place.redirection < layouts.count else { return nil }
            let layout = layouts[place.redirection]
            cuts.append(Cut(range: layout.op.lowerBound..<(layout.target?.upperBound ?? layout.op.upperBound), isWord: true))
            if let body = layout.body { cuts.append(Cut(range: body, isWord: false)) }
        }
        cuts.sort { $0.range.lowerBound < $1.range.lowerBound }
        for (a, b) in zip(cuts, cuts.dropFirst()) where a.range.isEmpty || a.range.upperBound > b.range.lowerBound {
            return nil
        }
        guard let last = cuts.last, !last.range.isEmpty, last.range.upperBound <= chars.count else { return nil }

        let removed = cuts.filter(\.isWord).map { String(chars[$0.range]) }
        // Where each word and redirection of the line ends, so a cut's blanks never reach into the one before it.
        let ends = script.layouts.flatMap { $0 }.flatMap { layout in
            layout.words.map(\.upperBound) + layout.redirections.flatMap { [$0.op.upperBound] + ($0.target.map { [$0.upperBound] } ?? []) }
        }
        var text = chars
        // From the end, so the text before each cut is still the original's.
        for cut in cuts.reversed() {
            let floor = ends.filter { $0 <= cut.range.lowerBound }.max() ?? 0
            let range = cut.isWord ? withBlanks(cut.range, in: text, floor: floor) : cut.range
            guard range.lowerBound >= 0, range.upperBound <= text.count else { return nil }
            text.removeSubrange(range)
        }
        // A cut at the end leaves no blanks or line breaks the command did not end with,
        // and an escaped blank that ends the word before it stays.
        let isTrailing: (Character) -> Bool = { $0 == " " || $0 == "\t" || $0 == "\n" }
        let kept = chars.reversed().prefix(while: isTrailing).count
        while text.reversed().prefix(while: isTrailing).count > kept, !isEscaped(text, text.count - 1) { text.removeLast() }
        let repaired = String(text)
        guard sameExceptCuts(ShellParser.parse(repaired), original: script, expected: expected),
              !names.contains(where: { Self.mayName(repaired, $0) }) else { return nil }
        return PipedInputRepair(original: command, command: repaired, removed: removed)
    }

    // MARK: the first command

    /// The line's first command as the repair reads it: a utility in its
    /// table, with every option known, and the operands that are files it
    /// reads. Nil when the repair does not handle the command.
    struct Reader {
        /// The utility, after wrappers such as env or time.
        var name: String
        /// The operands that name files the command reads, with their index in `SimpleCommand.words`.
        var files: [(text: String, word: Int)]
        /// Files the command writes: the values of its output options, or tee's operands.
        var outputs: [String]

        init?(_ command: SimpleCommand) {
            let words = PipedInputRule.words(command)
            guard !words.isEmpty else { return nil }
            let invocation = CommandUnwrapper.unwrap(words)
            guard !invocation.takesArgumentsFromStdin, !invocation.privileged, let name = invocation.name,
                  invocation.argv.count <= command.argv.count,
                  Array(command.argv.suffix(invocation.argv.count)) == invocation.argv else { return nil }
            // args[0] is word `start` of the command.
            let start = command.argv.count - invocation.argv.count + 1
            let args = Array(invocation.argv.dropFirst())
            self.name = name
            if PipedInputRepairer.alwaysReaders.contains(name) {
                files = []
                outputs = name == "tee" ? args.filter { !$0.hasPrefix("-") } : []
                return
            }
            guard let syntax = PipedInputRepairer.syntax(name, args) else { return nil }
            let scan = Scan(args, syntax)
            guard scan.known, scan.given.isDisjoint(with: syntax.declining),
                  syntax.requires.isEmpty || !scan.given.isDisjoint(with: syntax.requires) else { return nil }
            if name.hasPrefix("python"), scan.values.filter({ $0.option == "-m" }).count != 1 { return nil }
            let standardInput = PipedInputRule.standardInputNames
            for (option, value) in scan.values {
                if syntax.decliningValues[option]?.contains(value) == true { return nil }
                if syntax.inputOptions.contains(option) {
                    // The command reads that file, not standard input, unless it names standard input.
                    guard standardInput.contains(value) else { return nil }
                } else if value == "/dev/stdin" || value == "/dev/fd/0"
                            || (value == "-" && syntax.programFiles.contains(option)) {
                    // Standard input as the program, or read by an option as well as by the command.
                    return nil
                }
            }
            // A word like an option after the first operand of a utility that does not permute is an operand.
            if !syntax.permutes, scan.positionals.dropFirst().contains(where: { word in
                word.text.count > 1 && (word.text.hasPrefix("-") || word.text.hasPrefix("+"))
            }) { return nil }
            var positionals = Array(scan.positionals.prefix(scan.positionalsBeforeArguments))
            if syntax.program, scan.given.isDisjoint(with: syntax.programOptions) {
                guard !positionals.isEmpty else { return nil }
                let program = positionals.removeFirst()
                // jq -f: the program file is the first operand.
                if !scan.given.isDisjoint(with: syntax.programFileFlags), standardInput.contains(program.text) { return nil }
            }
            var kept = Set<Int>()
            switch syntax.operands {
            case .files:
                break
            case .awk:
                kept = Set(positionals.indices.filter { Self.isAssignment(positionals[$0].text) })
            case .plusOptions:
                kept = Set(positionals.indices.filter { positionals[$0].text.hasPrefix("+") })
            case .fmt:
                kept = Set(positionals.indices.prefix(while: { $0 < 2 && Self.isNumber(positionals[$0].text) }))
            case .od:
                if positionals.contains(where: { $0.text.hasPrefix("+") || $0.text.first?.isNumber == true }) { return nil }
            case .sort:
                if positionals.contains(where: { $0.text.hasPrefix("+") }) { return nil }
            case .names:
                kept = Set(positionals.indices)
            }
            let operands = positionals.indices.filter { !kept.contains($0) }.map { positionals[$0] }
            let named = operands.filter { standardInput.contains($0.text) }
            let files = operands.filter { !standardInput.contains($0.text) }
            // A command that reads standard input by name and other files too is left alone, as the lint rule leaves it.
            guard named.isEmpty || files.isEmpty, files.count <= syntax.maxFiles else { return nil }
            self.files = files.map { ($0.text, start + $0.index) }
            outputs = scan.values.filter { syntax.outputOptions.contains($0.option) }.map { $0.value }
        }

        /// awk's `var=value` operand.
        static func isAssignment(_ word: String) -> Bool {
            guard let eq = word.firstIndex(of: "="), let head = word.first, head == "_" || head.isLetter, head.isASCII else { return false }
            return word[..<eq].allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
        }

        static func isNumber(_ word: String) -> Bool {
            !word.isEmpty && word.allSatisfy(\.isNumber)
        }
    }

    // MARK: the rest of the line

    /// True when a command other than the first may read the piped input, or
    /// a command after the first would run it as code or take it as arguments.
    static func othersReachTheInput(_ script: ParsedScript, _ command: String) -> Bool {
        for pipeline in script.pipelines.dropFirst() {
            if let first = pipeline.commands.first, mayReadStandardInput(first) { return true }
        }
        for later in script.pipelines.flatMap(\.commands).dropFirst() where runsInput(later) { return true }
        // Command and process substitutions inherit the line's standard input.
        for nested in ShellParser.parseDeep(command).dropFirst() {
            for pipeline in nested.pipelines {
                if let first = pipeline.commands.first, mayReadStandardInput(first) || runsInput(first) { return true }
            }
            for later in nested.pipelines.flatMap(\.commands).dropFirst() where runsInput(later) { return true }
        }
        return false
    }

    /// True unless `command` surely leaves standard input alone: it has its
    /// own input redirected, never reads standard input, or reads the files
    /// its operands name. A command the repair's table does not know counts
    /// as a reader.
    static func mayReadStandardInput(_ command: SimpleCommand) -> Bool {
        if command.redirections.contains(where: { replacesStandardInput($0) }) { return false }
        // Loop headers and definitions run nothing, except `select`, which reads a choice.
        guard CommandWords.effective(command) != nil else { return command.argv.contains("select") }
        let words = PipedInputRule.words(command)
        guard !words.isEmpty else { return false }
        let invocation = CommandUnwrapper.unwrap(words)
        if invocation.privileged || invocation.takesArgumentsFromStdin { return true }
        guard let name = invocation.name else { return !invocation.wrappers.isEmpty }
        if nonReaders.contains(name) { return readsAnAnswer(name, Array(invocation.argv.dropFirst())) }
        if let reader = Reader(command), !reader.files.isEmpty { return false }
        return true
    }

    /// True for a command that runs its standard input as code, turns it into
    /// arguments, or raises privileges, and for an awk or sed that `programActs`.
    static func runsInput(_ command: SimpleCommand) -> Bool {
        let words = PipedInputRule.words(command)
        guard !words.isEmpty else { return false }
        let invocation = CommandUnwrapper.unwrap(words)
        if invocation.privileged || invocation.takesArgumentsFromStdin { return true }
        guard let name = invocation.name else { return !invocation.wrappers.isEmpty }
        return isCodeRunner(name) || programActs(command)
    }

    /// True for an awk program or sed script that runs commands or writes
    /// files, is built by the shell or a glob, or is in a file windfall does
    /// not read (`awk -f`, `sed -f`). Uses `AwkOptions`, `RiskRules.SedOptions`,
    /// `AwkProgram.effects` and `SedScript.effects`, and catches any awk
    /// `print` or `printf` to a file or a pipe, whatever its target.
    static func programActs(_ command: SimpleCommand) -> Bool {
        let invocation = CommandUnwrapper.unwrap(PipedInputRule.words(command))
        guard let name = invocation.name else { return false }
        let args = Array(invocation.argv.dropFirst())
        var ctx = RiskContext()
        ctx.expandedWords = Set(command.words.lazy.filter { $0.hasExpansion || $0.hasGlob }.map(\.text))
        switch name {
        case "awk", "gawk", "nawk", "mawk":
            let scan = AwkOptions(args)
            if !scan.effects.isEmpty { return true }
            let programs = scan.otherPrograms + (scan.programFromOptions ? [] : Array(scan.positionals.prefix(1)))
            return programs.contains { program in
                ctx.isExpanded(program) || RiskRules.awkProgramRunsCommands(program)
                    || !AwkProgram.effects(of: program).isEmpty
                    || program.range(of: #"printf?[^;}]*[>|]"#, options: .regularExpression) != nil
            }
        case "sed", "gsed":
            let scan = RiskRules.SedOptions(args)
            if scan.inPlace || scan.programFile { return true }
            return scan.scripts.contains { ctx.isExpanded($0) || !SedScript.effects(of: $0).isEmpty }
        default:
            return false
        }
    }

    /// A redirection that gives a command other input than the line's: any of
    /// `PipedInputRule.replacesStandardInput` except `<&0`, which keeps it.
    static func replacesStandardInput(_ redirection: Redirection) -> Bool {
        guard PipedInputRule.replacesStandardInput(redirection) else { return false }
        return !(redirection.op.drop(while: \.isNumber) == "<&" && redirection.target == "0")
    }

    /// Files the line writes: the first command's output options, the targets
    /// of output redirections, and tee's operands. A later command that
    /// writes the same file under another name is found by `mayName`.
    static func outputs(_ pipelines: [Pipeline], reader: Reader) -> [String] {
        var names = reader.outputs
        for command in pipelines.flatMap(\.commands) {
            names += command.redirections.filter { $0.truncates || $0.appends }.map(\.target)
            let invocation = CommandUnwrapper.unwrap(PipedInputRule.words(command))
            if invocation.name == "tee" { names += invocation.argv.dropFirst().filter { !$0.hasPrefix("-") } }
        }
        return names
    }

    /// `name` without a leading `$PWD/` or `${PWD}/`.
    static func withoutPWD(_ name: String) -> String {
        var name = name
        for prefix in ["$PWD/", "${PWD}/"] where name.hasPrefix(prefix) { name.removeFirst(prefix.count) }
        return name
    }

    /// True for a device, a path outside the folder, or a name with an
    /// expansion in it (other than a leading `$PWD/`): `/dev/null`,
    /// `/etc/hosts`, `~/notes`, `../notes`, `$HOME/notes`, `notes$n.txt`.
    static func isOutsideTheFolder(_ word: String) -> Bool {
        let name = withoutPWD(word)
        if name.hasPrefix("/") || name.hasPrefix("~") || name.contains("$") || name.contains("`") { return true }
        return name.split(separator: "/", omittingEmptySubsequences: false).contains("..")
    }

    /// True for an output whose name the repair cannot know: an expansion
    /// other than a leading `$PWD/`, or a glob.
    static func isUnresolved(_ output: String) -> Bool {
        withoutPWD(output).contains { "$`*?[{".contains($0) }
    }

    /// Characters that separate the parts of a command's text that may name a file.
    static let nameBreakers: Set<Character> = [
        " ", "\t", "\n", "\r", "'", "\"", "`", "=", "<", ">", "|", ";", "&", "(", ")", "{", "}", ",", ":", "$", "/", "\\",
    ]

    /// True when `text` may name the file `name` names, by its last path part
    /// and in any letter case (APFS ignores case): a part of `text` is that
    /// name, ends with it after an option (`-onotes.txt`), or is a glob that
    /// matches it; or `name` is a glob that matches a part. A name that holds
    /// a blank or another separator is looked for anywhere in the text.
    static func mayName(_ text: String, _ name: String) -> Bool {
        let base = (name.split(separator: "/").last.map(String.init) ?? name).lowercased()
        guard !base.isEmpty else { return false }
        let lowered = text.lowercased()
        if base.contains(where: nameBreakers.contains) { return lowered.contains(base) }
        let isGlob: (String) -> Bool = { $0.contains { "*?[".contains($0) } }
        for part in lowered.split(whereSeparator: nameBreakers.contains).map(String.init) {
            if part == base || (part.hasPrefix("-") && part.hasSuffix(base)) { return true }
            if isGlob(part), fnmatch(part, base, 0) == 0 { return true }
            if isGlob(base), fnmatch("*" + base, part, 0) == 0 { return true }
        }
        return false
    }

    // MARK: the edit

    /// Characters that end a shell word.
    static let breakers: Set<Character> = [" ", "\t", "\r", "\n", "|", "&", ";", "(", ")", "<", ">"]

    /// True when the character at `index` follows an odd number of backslashes.
    static func isEscaped(_ text: [Character], _ index: Int) -> Bool {
        var count = 0
        var at = index - 1
        while at >= 0, text[at] == "\\" {
            count += 1
            at -= 1
        }
        return count % 2 == 1
    }

    /// `range` with the blanks that go with it: those before it, down to
    /// `floor` (the end of the word before it, which may end in an escaped
    /// blank), or else those after it, unless they are all that keeps the
    /// words on each side apart.
    static func withBlanks(_ range: Range<Int>, in text: [Character], floor: Int) -> Range<Int> {
        let isBlank: (Character) -> Bool = { $0 == " " || $0 == "\t" }
        var lower = range.lowerBound
        while lower > max(floor, 0), isBlank(text[lower - 1]) { lower -= 1 }
        if lower < range.lowerBound { return lower..<range.upperBound }
        var upper = range.upperBound
        while upper < text.count, isBlank(text[upper]) { upper += 1 }
        let joins = lower > 0 && !breakers.contains(text[lower - 1]) && upper < text.count && !breakers.contains(text[upper])
        return joins ? range : lower..<upper
    }

    /// True when `parsed` is `original` with the commands of `expected`: the
    /// same substitutions, functions and balance, and command for command the
    /// same assignments, words and redirections.
    static func sameExceptCuts(_ parsed: ParsedScript, original: ParsedScript, expected: [Pipeline]) -> Bool {
        guard parsed.isBalanced, parsed.evaluatesText == original.evaluatesText,
              parsed.substitutions == original.substitutions, parsed.functionNames == original.functionNames,
              parsed.pipelines.count == expected.count else { return false }
        for (new, old) in zip(parsed.pipelines, expected) {
            guard new.commands.count == old.commands.count else { return false }
            for (x, y) in zip(new.commands, old.commands) {
                guard x.assignments == y.assignments, x.argv == y.argv, x.redirections == y.redirections else { return false }
            }
        }
        return true
    }
}
