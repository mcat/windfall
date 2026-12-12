import Foundation
import WindfallKit

/// The lint rule of `HarnessFeatures.stdinLint` (Evals/experiments/stdin-input.md).
/// With piped input, the command should read that input on its standard
/// input. It is an error when the first simple command, the one the pipe
/// feeds, names a file from the listing as an operand or redirects one into
/// its standard input with `<` or `<>`, also when the redirection is on the
/// loop or group the line starts with (`done < file`, `} < file`). The fix
/// hint says the input arrives on standard input, and the error feeds the
/// usual retry.
///
/// A name in the listing matches as written, after `./`, `$PWD/`, `${PWD}/`
/// or the folder's own path, in any case (APFS ignores case), and through an
/// unquoted glob that matches a listed file.
///
/// None of these is an error:
/// - a command that also reads standard input by name: `-`, `/dev/stdin` or
///   `/dev/fd/0` as an operand or as the value of an option that names a
///   file it reads (`grep -f -`, `tar -T -`), or a process substitution that
///   reads it (`diff <(cat) file`);
/// - the first operand of a command that takes a pattern or program there
///   (grep, awk, sed, jq) unless an option gives it, and the script of an
///   interpreter (python, perl, sh and others);
/// - option values, for the options of common filters that take one (`cut -d -`,
///   `sort -t , -k 2`, `jq --arg name value`); a `-` there is not standard input;
/// - a first command that never reads standard input (`[`, `test`, `touch`,
///   `cp`, `mv`, `cd`, `echo` and others), or whose operands are not its
///   input: tee writes them, patch changes them, tr takes character sets,
///   read takes variable names and sqlite3 a database and SQL;
/// - a command run by xargs, which turns the input into arguments;
/// - files read by the first command when a later command of the line,
///   outside its pipeline, reads standard input, as in `{ cat header; cat; }`;
/// - folders in the listing (entries ending in "/") and its "(N more)" marker;
/// - files named in any other command of the line.
///
/// The caller decides when the rule applies: `CommandLinter` runs it only
/// with the switch on and `ShellContext.hasPipedInput` true.
///
/// `PipedInputRepairer` (`HarnessFeatures.stdinRepair`) uses `inputOperands(_:)`
/// and `inputRedirections(_:)` without the listing, as a bound: it leaves out
/// only operands found there, and only the redirections `readsFile` accepts.
/// It reads the command with its own option tables (PipedInputReaders.swift),
/// which the rule does not use, so the lint does not move with them.
enum PipedInputRule {
    // MARK: tables

    /// What a utility's first operand is when no option gives it.
    enum Program: Sendable {
        /// Every operand may be input.
        case none
        /// A pattern or program written out (grep, awk, sed, jq).
        case text
        /// A script file, or `-` for a script on standard input (python, sh).
        case file
    }

    /// How a utility's arguments split into options, option values and operands.
    struct Syntax: Sendable {
        /// Short options that take a value, attached or as the next word.
        var valueLetters: Set<Character> = []
        /// Long options that take values, and how many words follow when no `=` is given.
        var valueLongs: [String: Int] = [:]
        /// Options whose value names a file the command reads, so `-` there is standard input.
        var fileOptions: Set<String> = []
        var program: Program = .none
        /// Options that give the pattern or program, so the first operand is input.
        var programOptions: Set<String> = []
        /// Options after which operands are arguments, not files (jq `--args`).
        var restAreArguments: Set<String> = []
    }

    static let grep = Syntax(
        valueLetters: Set("efABCmdD"),
        valueLongs: ["--regexp": 1, "--file": 1, "--after-context": 1, "--before-context": 1, "--max-count": 1,
                     "--include": 1, "--exclude": 1, "--include-dir": 1, "--exclude-dir": 1],
        fileOptions: ["-f", "--file"], program: .text, programOptions: ["-e", "-f", "--regexp", "--file"]
    )
    static let awk = Syntax(
        valueLetters: Set("fFv"), valueLongs: ["--file": 1, "--field-separator": 1, "--assign": 1],
        fileOptions: ["-f", "--file"], program: .text, programOptions: ["-f", "--file"]
    )
    static let sed = Syntax(
        valueLetters: Set("ef"), valueLongs: ["--expression": 1, "--file": 1],
        fileOptions: ["-f", "--file"], program: .text, programOptions: ["-e", "-f", "--expression", "--file"]
    )

    /// The utilities whose options or operands the rule must know to tell input apart.
    /// Any other utility is scanned with no option taking a value, and every operand may be input.
    static let syntaxes: [String: Syntax] = [
        "grep": grep, "egrep": grep, "fgrep": grep,
        "awk": awk, "gawk": awk, "nawk": awk, "mawk": awk,
        "sed": sed, "gsed": sed,
        "jq": Syntax(
            valueLetters: Set("fL"),
            valueLongs: ["--from-file": 1, "--arg": 2, "--argjson": 2, "--slurpfile": 2, "--rawfile": 2, "--indent": 1],
            fileOptions: ["-f", "--from-file"], program: .text, programOptions: ["-f", "--from-file"],
            restAreArguments: ["--args", "--jsonargs"]
        ),
        "sort": Syntax(valueLetters: Set("otkTS"), valueLongs: ["--output": 1, "--field-separator": 1, "--key": 1,
                                                                 "--temporary-directory": 1, "--buffer-size": 1]),
        "cut": Syntax(valueLetters: Set("dfbc"), valueLongs: ["--delimiter": 1, "--fields": 1, "--bytes": 1, "--characters": 1]),
        "paste": Syntax(valueLetters: ["d"], valueLongs: ["--delimiters": 1]),
        "join": Syntax(valueLetters: Set("t12oaevj")),
        "head": Syntax(valueLetters: Set("nc"), valueLongs: ["--lines": 1, "--bytes": 1]),
        "tail": Syntax(valueLetters: Set("ncb"), valueLongs: ["--lines": 1, "--bytes": 1]),
        "uniq": Syntax(valueLetters: Set("fs"), valueLongs: ["--skip-fields": 1, "--skip-chars": 1]),
        "column": Syntax(valueLetters: Set("sc")),
        "base64": Syntax(valueLetters: Set("ob"), valueLongs: ["--output": 1, "--break": 1]),
        "tar": Syntax(valueLetters: Set("fCTIbs"),
                      valueLongs: ["--file": 1, "--directory": 1, "--files-from": 1, "--exclude": 1, "--include": 1],
                      fileOptions: ["-T", "-I", "--files-from"]),
        "perl": Syntax(valueLetters: Set("eEIMm"), program: .file, programOptions: ["-e", "-E"]),
        "ruby": Syntax(valueLetters: Set("eIr"), program: .file, programOptions: ["-e"]),
        "node": Syntax(valueLetters: Set("epr"), valueLongs: ["--eval": 1, "--print": 1, "--require": 1],
                       program: .file, programOptions: ["-e", "-p", "--eval", "--print"]),
        "php": Syntax(valueLetters: Set("rfdc"), program: .file, programOptions: ["-r", "-f"]),
        "osascript": Syntax(valueLetters: Set("els"), program: .file, programOptions: ["-e"]),
        "swift": Syntax(program: .file),
    ]

    /// python, sh and the other interpreters whose names come in versions.
    static func syntax(for name: String) -> Syntax {
        if let syntax = syntaxes[name] { return syntax }
        if name.hasPrefix("python") {
            return Syntax(valueLetters: Set("cmWX"), program: .file, programOptions: ["-c", "-m"])
        }
        if ["sh", "bash", "zsh", "dash", "ksh"].contains(name) {
            // `sh -c 'text' name args`: the first operand is the command text, or else the script.
            return Syntax(valueLetters: ["o"], program: .file)
        }
        return Syntax()
    }

    /// Utilities whose operands are not their input: tee writes them, patch
    /// changes them with the patch it reads on standard input, tr takes two
    /// character sets, read takes variable names, and sqlite3 a database and SQL.
    static let operandsAreNotInput: Set<String> = ["tee", "patch", "tr", "read", "sqlite3"]

    /// Commands that never read standard input. As the first command they are
    /// not the command the pipe feeds, so the rule leaves them alone.
    static let nonReaders: Set<String> = [
        "[", "[[", "test", "touch", "cp", "mv", "ln", "mkdir", "rm", "rmdir", "chmod", "cd", "pushd",
        "set", "setopt", "export", "typeset", "local", "declare", "true", "false", ":", "echo", "printf",
    ]

    /// Filters that read standard input when no operand names a file, and
    /// (tr, read, tee, pbcopy) commands that always do.
    static let standardInputReaders: Set<String> = [
        "cat", "sort", "uniq", "head", "tail", "wc", "cut", "paste", "grep", "egrep", "fgrep", "sed", "awk", "gawk",
        "nawk", "jq", "nl", "rev", "fold", "fmt", "column", "base64", "shasum", "md5", "xxd", "od", "less", "more",
        "gzip", "gunzip", "zcat", "iconv", "strings",
    ]
    static let alwaysReadStandardInput: Set<String> = ["tr", "read", "tee", "pbcopy"]

    /// Operands that name standard input itself.
    static let standardInputNames: Set<String> = ["-", "/dev/stdin", "/dev/fd/0"]

    /// Keywords that open and close the compound commands a redirection can follow.
    static let openers: Set<String> = ["while", "until", "for", "foreach", "select", "if", "case", "{"]
    static let closers: Set<String> = ["done", "fi", "esac", "}", "end"]

    // MARK: the rule

    /// The issues for `command` when `listing` is the folder listing the request
    /// was made in and `cwd` the folder as the prompt shows it.
    static func check(_ command: String, listing: [String], cwd: String? = nil) -> [ValidationIssue] {
        let files = listing.filter(isFile)
        let pipelines = ShellParser.parse(command).pipelines
        guard !files.isEmpty, let first = pipelines.first?.commands.first else { return [] }
        let names = Names(files: files, cwd: cwd)
        var issues: [ValidationIssue] = []
        let redirections = first.redirections + compoundRedirections(pipelines.flatMap(\.commands))
        for redirection in redirections where readsFile(redirection) {
            guard names.matches(redirection.target, glob: false) else { continue }
            let op = redirection.op.drop(while: \.isNumber) == "<>" ? "<>" : "<"
            issues.append(ValidationIssue(
                severity: .error,
                message: "\(op) \(redirection.target) feeds the command a file from this folder, but the input is piped in",
                fixHint: "the input arrives on standard input: leave out \(op) \(redirection.target) and read standard input"
            ))
        }
        if let operands = inputOperands(pipelines)?.map(\.text) {
            let unquoted = Set(first.words.filter { !$0.isQuoted }.map(\.text))
            for operand in operands where names.matches(operand, glob: unquoted.contains(operand)) {
                issues.append(ValidationIssue(
                    severity: .error,
                    message: "the command reads \(operand) from this folder, but the input is piped in",
                    fixHint: "the input arrives on standard input: leave out \(operand) and read standard input"
                ))
            }
        }
        var unique: [ValidationIssue] = []
        for issue in issues where !unique.contains(issue) { unique.append(issue) }
        return unique
    }

    /// The operands of the line's first simple command that may name input
    /// files, as `reads(_:)` finds them. Nil when it finds none to check, and
    /// when a later command of the line, outside the first pipeline, reads
    /// standard input, as in `{ cat header; cat; }`.
    static func inputOperands(_ pipelines: [Pipeline]) -> [Operand]? {
        guard let first = pipelines.first?.commands.first,
              case .operands(let operands) = classify(first),
              !pipelines.dropFirst().contains(where: { $0.commands.first.map { readsStandardInput($0) } ?? false })
        else { return nil }
        return operands
    }

    /// Every redirection that feeds the line's first simple command: its own,
    /// and those on the closing word of the compound command the line starts
    /// with. Each is given as (pipeline, command, redirection) indices.
    static func inputRedirections(_ pipelines: [Pipeline]) -> [(pipeline: Int, command: Int, redirection: Int)] {
        guard let first = pipelines.first?.commands.first else { return [] }
        var out = first.redirections.indices.map { (pipeline: 0, command: 0, redirection: $0) }
        let places = pipelines.indices.flatMap { p in pipelines[p].commands.indices.map { (p, $0) } }
        if let closer = compoundCloser(pipelines.flatMap(\.commands)), closer > 0 {
            let (p, c) = places[closer]
            out += pipelines[p].commands[c].redirections.indices.map { (pipeline: p, command: c, redirection: $0) }
        }
        return out
    }

    /// An operand that may name an input file.
    struct Operand: Equatable {
        var text: String
        /// Its index in `SimpleCommand.words`, nil when a wrapper built new
        /// words (`env -S`), so it is not one of them.
        var word: Int?
    }

    /// What a simple command reads.
    enum Reads: Equatable {
        /// Standard input, named by an operand, an option value or a process substitution.
        case standardInputByName
        /// The operands that may name input files, possibly none.
        case operands([String])
        /// Nothing the rule checks: the command never reads standard input,
        /// its operands are not its input, or xargs runs it.
        case notChecked
    }

    /// The words of a simple command after keywords and leading assignments,
    /// as in `while IFS= read -r line`.
    static func words(_ command: SimpleCommand) -> [String] {
        var words = CommandWords.effective(command) ?? []
        while let first = words.first, ShellParser.isAssignment(first) { words.removeFirst() }
        return words
    }

    /// What `command` reads, after wrappers such as env or time.
    static func reads(_ command: SimpleCommand, depth: Int = 0) -> Reads {
        switch classify(command, depth: depth) {
        case .standardInputByName: .standardInputByName
        case .operands(let operands): .operands(operands.map(\.text))
        case .notChecked: .notChecked
        }
    }

    /// `Reads`, with each operand's place among the command's words.
    enum Classified {
        case standardInputByName
        case operands([Operand])
        case notChecked
    }

    /// What `command` reads, as `reads(_:)` says, with the operands placed.
    static func classify(_ command: SimpleCommand, depth: Int = 0) -> Classified {
        let words = words(command)
        guard !words.isEmpty else { return .notChecked }
        let invocation = CommandUnwrapper.unwrap(words)
        guard !invocation.takesArgumentsFromStdin, let name = invocation.name,
              !nonReaders.contains(name), !operandsAreNotInput.contains(name) else { return .notChecked }
        let syntax = syntax(for: name)
        var args = Array(invocation.argv.dropFirst())
        // Old-style tar keys: `tar czf out.tgz files`.
        if name == "tar", let key = args.first, !key.hasPrefix("-") { args[0] = "-" + key }
        let scan = Scan(args, syntax)
        var fileOptions = syntax.fileOptions
        if name == "tar", !scan.given.isDisjoint(with: ["-x", "-t", "--extract", "--list"]) {
            fileOptions.formUnion(["-f", "--file"]) // reading an archive: `tar -xzf -`
        }
        for (option, value) in scan.values {
            if value == "/dev/stdin" || value == "/dev/fd/0" || (value == "-" && fileOptions.contains(option))
                || substitutionReadsStandardInput(value, depth: depth) {
                return .standardInputByName
            }
        }
        // args[0] is word `start` of the command, when the invocation is the end of its words.
        let start = invocation.argv.count <= command.argv.count
            && Array(command.argv.suffix(invocation.argv.count)) == invocation.argv
            ? command.argv.count - invocation.argv.count + 1 : nil
        var operands = zip(scan.positionals, scan.positionalIndices).prefix(scan.positionalsBeforeArguments).map { text, index in
            Operand(text: text, word: start.map { $0 + index })
        }
        if syntax.program != .none, scan.given.isDisjoint(with: syntax.programOptions), !scan.positionals.isEmpty {
            if syntax.program == .file, standardInputNames.contains(scan.positionals[0]) { return .standardInputByName }
            operands = Array(operands.dropFirst())
        }
        if operands.contains(where: { standardInputNames.contains($0.text) || substitutionReadsStandardInput($0.text, depth: depth) }) {
            return .standardInputByName
        }
        return .operands(operands)
    }

    /// True when `command` reads the line's standard input: a filter with no
    /// file operand, or one that always reads it, with no input redirection.
    static func readsStandardInput(_ command: SimpleCommand, depth: Int = 0) -> Bool {
        guard !command.redirections.contains(where: replacesStandardInput),
              let name = CommandUnwrapper.unwrap(words(command)).name else { return false }
        if alwaysReadStandardInput.contains(name) { return true }
        guard standardInputReaders.contains(name) else { return false }
        switch reads(command, depth: depth) {
        case .standardInputByName: return true
        case .operands(let operands): return operands.isEmpty
        case .notChecked: return false
        }
    }

    /// True for a process substitution `<(...)` whose command reads standard input, such as `<(cat)` or `<(sort)`.
    static func substitutionReadsStandardInput(_ word: String, depth: Int) -> Bool {
        guard depth < 4, word.hasPrefix("<("), word.hasSuffix(")") else { return false }
        let body = String(word.dropFirst(2).dropLast())
        guard let command = ShellParser.parse(body).pipelines.first?.commands.first else { return false }
        return readsStandardInput(command, depth: depth + 1)
    }

    /// Input redirections on the compound command the line starts with, such as
    /// `while ...; done < file` or `{ ...; } < file`. They feed its first simple command.
    static func compoundRedirections(_ commands: [SimpleCommand]) -> [Redirection] {
        compoundCloser(commands).map { commands[$0].redirections } ?? []
    }

    /// The index in `commands` of the one that closes the compound command
    /// they start with (`done`, `}`), or nil when they start with none.
    static func compoundCloser(_ commands: [SimpleCommand]) -> Int? {
        guard let opening = commands.first?.argv.first, openers.contains(opening) else { return nil }
        var depth = 0
        for (index, command) in commands.enumerated() {
            for word in command.argv {
                if openers.contains(word) {
                    depth += 1
                } else if closers.contains(word) {
                    depth -= 1
                    if depth == 0 { return index }
                } else if !CommandWords.leadingKeywords.contains(word) {
                    break
                }
            }
        }
        return nil
    }

    /// `<`, `0<` and `<>`: a file on standard input.
    static func readsFile(_ redirection: Redirection) -> Bool {
        ["<", "0<", "<>", "0<>"].contains(redirection.op)
    }

    /// Any redirection of standard input, here-documents and here-strings included.
    static func replacesStandardInput(_ redirection: Redirection) -> Bool {
        let digits = redirection.op.prefix(while: \.isNumber)
        return (digits.isEmpty || digits == "0") && redirection.op.dropFirst(digits.count).hasPrefix("<")
    }

    /// True for a listing entry that is a file: not a folder and not the "(N more)" marker.
    static func isFile(_ entry: String) -> Bool {
        !entry.isEmpty && !entry.hasSuffix("/") && !(entry.hasPrefix("(") && entry.hasSuffix(" more)"))
    }

    /// Matches words against the listed files.
    struct Names {
        let files: [String]
        let lowercased: Set<String>
        let prefixes: [String]

        init(files: [String], cwd: String?) {
            self.files = files
            lowercased = Set(files.map { $0.lowercased() })
            var prefixes = ["./", "$PWD/", "${PWD}/"]
            if let cwd, !cwd.isEmpty, cwd != "/" { prefixes.append(cwd.hasSuffix("/") ? cwd : cwd + "/") }
            self.prefixes = prefixes
        }

        /// True when `word` names a listed file, after a folder prefix, in any
        /// case, or, for an unquoted `glob`, when it matches one.
        func matches(_ word: String, glob: Bool) -> Bool {
            var name = word
            var stripped = true
            while stripped {
                stripped = false
                for prefix in prefixes where name.hasPrefix(prefix) && name.count > prefix.count {
                    name = String(name.dropFirst(prefix.count))
                    stripped = true
                }
            }
            guard !name.contains("/") else { return false }
            if lowercased.contains(name.lowercased()) { return true }
            guard glob, name.contains(where: { "*?[".contains($0) }) else { return false }
            return files.contains { fnmatch(name, $0, FNM_PERIOD) == 0 }
        }
    }

    /// A getopt-style scan that knows which options take values, and how many.
    struct Scan {
        /// Non-option words, including those after `--`.
        var positionals: [String] = []
        /// The index in the scanned words of each positional.
        var positionalIndices: [Int] = []
        /// How many positionals came before an option of `Syntax.restAreArguments`.
        var positionalsBeforeArguments = Int.max
        /// Each option value, with its option as written: `-f` or `--file`.
        var values: [(option: String, value: String)] = []
        /// Every option given: `-x` for each letter of a cluster, `--name` for long options.
        var given: Set<String> = []

        init(_ args: [String], _ syntax: Syntax) {
            var index = 0
            var optionsDone = false
            while index < args.count {
                let word = args[index]
                index += 1
                if optionsDone || word == "-" || !word.hasPrefix("-") {
                    positionals.append(word)
                    positionalIndices.append(index - 1)
                    continue
                }
                if word == "--" {
                    optionsDone = true
                    continue
                }
                if word.hasPrefix("--") {
                    if let eq = word.firstIndex(of: "=") {
                        let name = String(word[..<eq])
                        given.insert(name)
                        values.append((name, String(word[word.index(after: eq)...])))
                    } else {
                        given.insert(word)
                        for _ in 0..<(syntax.valueLongs[word] ?? 0) where index < args.count {
                            values.append((word, args[index]))
                            index += 1
                        }
                        if syntax.restAreArguments.contains(word), positionalsBeforeArguments == .max {
                            positionalsBeforeArguments = positionals.count
                        }
                    }
                    continue
                }
                var rest = word.dropFirst()
                while let letter = rest.first {
                    rest = rest.dropFirst()
                    let option = "-" + String(letter)
                    given.insert(option)
                    guard syntax.valueLetters.contains(letter) else { continue }
                    if !rest.isEmpty {
                        values.append((option, String(rest)))
                    } else if index < args.count {
                        values.append((option, args[index]))
                        index += 1
                    }
                    break
                }
            }
        }
    }
}
