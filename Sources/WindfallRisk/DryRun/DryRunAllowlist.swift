import Foundation

/// The read-only dry-run allowlist of roadmap item 19, exactly as
/// Evals/experiments/dry-run-feedback.md fixes it: a parser over one simple
/// command line, not a best-effort check. An unknown option, an operand the
/// table does not allow, a path outside the cwd, or any shell construct the
/// table leaves out makes the command ineligible.
///
/// The git rows are deliberately conservative. The pre-registration says
/// "all options" for most git subcommands; this file lists the options it
/// knows and rejects every other one, so a command using an unlisted git
/// option is not dry-run. The omission is reported with the change.
public enum DryRunAllowlist {
    /// True when `command` is one simple command on the allowlist.
    public static func allows(_ command: String) -> Bool {
        guard let parsed = parse(command) else { return false }
        switch parsed.utility {
        case "pwd": return pwd(parsed.args)
        case "ls": return ls(parsed.args)
        case "find": return find(parsed.args)
        case "cat": return simple(parsed.args, catSpec, operands: .paths)
        case "head": return simple(parsed.args, headSpec, operands: .paths)
        case "tail": return simple(parsed.args, tailSpec, operands: .paths)
        case "wc": return simple(parsed.args, wcSpec, operands: .paths)
        case "grep", "egrep", "fgrep": return grep(parsed.args)
        case "stat": return stat(parsed.args)
        case "du": return simple(parsed.args, duSpec, operands: .paths)
        case "df": return df(parsed.args)
        case "file": return file(parsed.args)
        case "readlink": return simple(parsed.args, readlinkSpec, operands: .paths)
        case "plutil": return plutil(parsed.args)
        case "uname": return simple(parsed.args, unameSpec, operands: .none)
        case "sw_vers": return swVers(parsed.args)
        case "uptime": return simple(parsed.args, uptimeSpec, operands: .none)
        case "git": return git(parsed.args)
        default: return false
        }
    }

    /// True when `command` is an allowlisted git command. The caller must also
    /// check that `cwd/.git` exists: the pre-registration requires it.
    public static func requiresGitRepository(_ command: String) -> Bool {
        parse(command)?.utility == "git"
    }

    // MARK: - The one simple command

    struct Parsed: Sendable {
        var utility: String
        var args: [String]
    }

    static let utilityNames: Set<String> = [
        "pwd", "ls", "find", "cat", "head", "tail", "wc", "grep", "egrep", "fgrep",
        "stat", "du", "df", "file", "readlink", "plutil", "uname", "sw_vers",
        "uptime", "git",
    ]

    /// ShellParser's one simple command, with no list, pipeline, redirection,
    /// assignment, substitution, expansion, function or glob qualifier.
    static func parse(_ command: String) -> Parsed? {
        let script = ShellParser.parse(command)
        guard script.isBalanced, script.substitutions.isEmpty, !script.evaluatesText,
              script.functionNames.isEmpty,
              script.pipelines.count == 1, let pipeline = script.pipelines.first,
              pipeline.commands.count == 1, let simple = pipeline.commands.first,
              simple.assignments.isEmpty, simple.redirections.isEmpty,
              let first = simple.words.first else { return nil }
        // `$VAR`, `$(...)`, `${...}`, `$((...))`, backticks, `<(...)`, `>(...)`
        // and `${(e)...}` all leave `hasExpansion` set. An unquoted `(` is a
        // control operator to the lexer, so a zsh glob qualifier already made
        // more than one pipeline or an unbalanced parse.
        guard !simple.words.contains(where: { $0.hasExpansion }) else { return nil }
        let name = first.text
        guard !name.isEmpty, !name.contains("/"), utilityNames.contains(name) else { return nil }
        return Parsed(utility: name, args: simple.words.dropFirst().map(\.text))
    }

    // MARK: - Options

    struct LongSpec: Sendable {
        var values: Int
        var attachedOnly = false
        var allowedValues: Set<String>? = nil
        /// `--opt=value` for an option with no separate value word, such as
        /// git's optional `--pretty[=<format>]`.
        var allowsAttachedValue = false
    }

    struct OptionSpec: Sendable {
        var flags: Set<Character> = []
        var values: Set<Character> = []
        var numbers = false
        var groups = true
        var permutes = true
        var plusNumbers = false
        var longs: [String: LongSpec] = [:]
        /// Whole single-dash words, such as plutil's `-lint`.
        var dashWords: [String: Int] = [:]
    }

    struct Scanned: Sendable {
        var positionals: [String] = []
        /// True for each positional that came after `--`.
        var afterTerminator: [Bool] = []
        var values: [(option: String, value: String)] = []
        var given: Set<String> = []
        var known = true
    }

    static func long(
        _ values: Int, attachedOnly: Bool = false, allowing: Set<String>? = nil,
        attachedValue: Bool = false
    ) -> LongSpec {
        LongSpec(values: values, attachedOnly: attachedOnly, allowedValues: allowing,
                 allowsAttachedValue: attachedValue)
    }

    /// A strict getopt-style scan. `known` is false for an option the table
    /// does not list, a missing value, or a value outside `allowedValues`.
    static func scan(_ args: [String], _ spec: OptionSpec) -> Scanned {
        var out = Scanned()
        var index = 0
        var optionsDone = false
        while index < args.count {
            let word = args[index]
            index += 1
            if optionsDone || word == "-" || !word.hasPrefix("-") {
                out.positionals.append(word)
                out.afterTerminator.append(optionsDone)
                if !spec.permutes { optionsDone = true }
                continue
            }
            if word == "--" {
                optionsDone = true
                continue
            }
            if word.hasPrefix("--") {
                let eq = word.firstIndex(of: "=")
                let name = eq.map { String(word[..<$0]) } ?? word
                guard let longSpec = spec.longs[name] else { out.known = false; continue }
                out.given.insert(name)
                let attached = eq.map { String(word[word.index(after: $0)...]) }
                if longSpec.values == 0 {
                    if let attached {
                        guard longSpec.allowsAttachedValue else { out.known = false; continue }
                        out.values.append((name, attached))
                    }
                    continue
                }
                if longSpec.attachedOnly, attached == nil { out.known = false; continue }
                if longSpec.values > 1, attached != nil { out.known = false; continue }
                var value = attached
                if value == nil {
                    guard index < args.count else { out.known = false; continue }
                    value = args[index]
                    index += 1
                }
                if let allowed = longSpec.allowedValues, !allowed.contains(value!) {
                    out.known = false
                }
                out.values.append((name, value!))
                continue
            }
            if let count = spec.dashWords[word] {
                out.given.insert(word)
                for _ in 0..<count {
                    guard index < args.count else { out.known = false; break }
                    out.values.append((word, args[index]))
                    index += 1
                }
                continue
            }
            if spec.plusNumbers, word.hasPrefix("+"), word.count > 1,
               word.dropFirst().allSatisfy(\.isNumber) {
                out.given.insert("+#")
                continue
            }
            let body = word.dropFirst()
            if spec.numbers, !body.isEmpty, body.allSatisfy(\.isNumber) {
                out.given.insert("-#")
                continue
            }
            if !spec.groups {
                guard body.count == 1, let letter = body.first else { out.known = false; continue }
                let option = "-" + String(letter)
                out.given.insert(option)
                if spec.values.contains(letter) {
                    guard index < args.count else { out.known = false; continue }
                    out.values.append((option, args[index]))
                    index += 1
                } else if !spec.flags.contains(letter) {
                    out.known = false
                }
                continue
            }
            var rest = body
            while let letter = rest.first {
                rest = rest.dropFirst()
                if spec.numbers, letter.isNumber {
                    out.given.insert("-#")
                    continue
                }
                let option = "-" + String(letter)
                out.given.insert(option)
                if spec.values.contains(letter) {
                    if !rest.isEmpty {
                        out.values.append((option, String(rest)))
                    } else if index < args.count {
                        out.values.append((option, args[index]))
                        index += 1
                    } else {
                        out.known = false
                    }
                    break
                }
                if !spec.flags.contains(letter) {
                    out.known = false
                    break
                }
            }
        }
        return out
    }

    static func optionValues(_ scanned: Scanned, _ names: Set<String>) -> [String] {
        scanned.values.filter { names.contains($0.option) }.map(\.value)
    }

    // MARK: - Paths

    /// Relative to the cwd, with no `..` component, and not starting with a
    /// character that names something outside it. `-` is standard input, not a
    /// cwd path; a glob is fine because it can only expand under the cwd.
    static func isCwdPath(_ path: String) -> Bool {
        guard !path.isEmpty, path != "-" else { return false }
        guard !path.hasPrefix("/"), !path.hasPrefix("~"), !path.hasPrefix("$"),
              !path.hasPrefix("=") else { return false }
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        return !parts.contains("..")
    }

    /// Revision arguments, which git resolves itself: no pathspec magic and
    /// no path component that would leave the cwd.
    static func isRevision(_ word: String) -> Bool {
        guard !word.isEmpty, !word.hasPrefix(":"), !word.hasPrefix("/"),
              !word.hasPrefix("~"), !word.hasPrefix("$"), !word.hasPrefix("=") else { return false }
        let parts = word.split(separator: "/", omittingEmptySubsequences: true)
        return !parts.contains("..")
    }

    static func pathsAreCwd(_ scanned: Scanned) -> Bool {
        scanned.positionals.allSatisfy(isCwdPath)
    }

    static func pathValues(_ scanned: Scanned, _ names: Set<String>, colonSeparated: Set<String> = []) -> Bool {
        for (option, value) in scanned.values where names.contains(option) {
            if colonSeparated.contains(option) {
                let parts = value.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
                guard !parts.isEmpty, parts.allSatisfy(isCwdPath) else { return false }
            } else if !isCwdPath(value) {
                return false
            }
        }
        return true
    }

    enum Operands { case none, paths }

    static func simple(_ args: [String], _ spec: OptionSpec, operands: Operands) -> Bool {
        let scanned = scan(args, spec)
        guard scanned.known else { return false }
        switch operands {
        case .none: return scanned.positionals.isEmpty
        case .paths: return pathsAreCwd(scanned)
        }
    }

    // MARK: - Rows

    static func pwd(_ args: [String]) -> Bool {
        simple(args, OptionSpec(flags: ["L", "P"], permutes: false), operands: .none)
    }

    static let lsSpec = OptionSpec(
        flags: Set("@ABCFGHILOPRSTUWabcdefghiklmnopqrstuvwxy1%,"),
        values: ["D"],
        permutes: false,
        longs: ["--color": long(1, attachedOnly: true, allowing: ["always", "never", "auto"])]
    )

    static func ls(_ args: [String]) -> Bool {
        simple(args, lsSpec, operands: .paths)
    }

    static let catSpec = OptionSpec(flags: Set("belnstuv"), permutes: false)
    static let headSpec = OptionSpec(
        values: ["n", "c"], numbers: true, permutes: false,
        longs: ["--lines": long(1), "--bytes": long(1)]
    )
    static let tailSpec = OptionSpec(
        flags: ["r", "q", "v"], values: ["b", "c", "n"], numbers: true, permutes: false,
        plusNumbers: true, longs: ["--lines": long(1), "--bytes": long(1)]
    )
    static let wcSpec = OptionSpec(flags: Set("Lclmw"), permutes: false)

    static func grep(_ args: [String]) -> Bool {
        let source = PipedInputRepairer.grep
        let spec = OptionSpec(
            flags: source.flags, values: source.values, numbers: source.numbers,
            permutes: source.permutes, longs: source.longs.mapValues { long($0, attachedValue: $0 == 0) }
        )
        let scanned = scan(args, spec)
        guard scanned.known else { return false }
        guard pathValues(scanned, ["-f", "--file"]) else { return false }
        let patternGiven = !scanned.given.isDisjoint(with: ["-e", "-f", "--regexp", "--file"])
        guard patternGiven || !scanned.positionals.isEmpty else { return false }
        let files = patternGiven ? scanned.positionals : Array(scanned.positionals.dropFirst())
        return files.allSatisfy(isCwdPath)
    }

    static func stat(_ args: [String]) -> Bool {
        let spec = OptionSpec(flags: Set("FLnqlrsx"), values: ["f", "t"], permutes: false)
        let scanned = scan(args, spec)
        guard scanned.known else { return false }
        let modes = ["-l", "-r", "-s", "-x"].filter { scanned.given.contains($0) }
        let formatCount = scanned.values.filter { $0.option == "-f" }.count
        guard modes.count + (formatCount > 0 ? 1 : 0) <= 1 else { return false }
        return pathsAreCwd(scanned)
    }

    static let duSpec = OptionSpec(
        flags: Set("AclnrHLPghkmasx"), values: ["d", "B", "I", "t"],
        longs: ["--si": long(0)]
    )

    static let dfSpec = OptionSpec(
        flags: Set(["b", "g", "H", "h", "k", "m", "P", "a", "c", "I", "i", "l", "n", "Y", ","]),
        values: ["T", "t"]
    )

    static func df(_ args: [String]) -> Bool {
        let scanned = scan(args, dfSpec)
        guard scanned.known else { return false }
        return scanned.positionals.allSatisfy { $0 == "." }
    }

    static let fileSpec = OptionSpec(
        flags: Set("bdDEhiIklLnNrsvz"),
        values: ["e", "F", "f", "m", "P"],
        longs: [
            "--extension": long(0), "--mime": long(0), "--mime-type": long(0),
            "--mime-encoding": long(0), "--exclude": long(1), "--exclude-quiet": long(0),
        ]
    )

    static func file(_ args: [String]) -> Bool {
        let scanned = scan(args, fileSpec)
        guard scanned.known else { return false }
        guard pathValues(scanned, ["-f", "-m"], colonSeparated: ["-m"]) else { return false }
        return pathsAreCwd(scanned)
    }

    static let readlinkSpec = OptionSpec(flags: ["f", "n"], permutes: false)

    static let plutilSpec = OptionSpec(
        flags: ["p", "r", "s", "n"], groups: false,
        dashWords: ["-lint": 0, "-extract": 2, "-expect": 1]
    )

    static func plutil(_ args: [String]) -> Bool {
        let scanned = scan(args, plutilSpec)
        guard scanned.known else { return false }
        let given = scanned.given
        let operations = ["-p", "-lint", "-extract"].filter { given.contains($0) }
        guard operations.count == 1, !scanned.positionals.isEmpty else { return false }
        switch operations[0] {
        case "-p":
            guard given.isDisjoint(with: ["-lint", "-extract", "-expect", "-n"]) else { return false }
        case "-lint":
            guard given.isDisjoint(with: ["-p", "-extract", "-expect", "-n", "-r"]) else { return false }
        default:
            // `-extract keypath raw`, with `-expect type`, `-n`, `-s`.
            guard scanned.values.contains(where: { $0.option == "-extract" }) else { return false }
            var index = 0
            while index < scanned.values.count {
                let entry = scanned.values[index]
                if entry.option == "-extract" {
                    guard index + 1 < scanned.values.count,
                          scanned.values[index + 1].option == "-extract",
                          scanned.values[index + 1].value == "raw" else { return false }
                    index += 2
                } else {
                    index += 1
                }
            }
            guard !given.contains("-p"), !given.contains("-lint"), !given.contains("-r") else { return false }
        }
        return pathsAreCwd(scanned)
    }

    static let unameSpec = OptionSpec(flags: Set(["a", "m", "n", "o", "p", "r", "s", "v"]), permutes: false)

    static let swVersSpec = OptionSpec(
        groups: false,
        longs: [
            "--productName": long(0), "--productVersion": long(0),
            "--productVersionExtra": long(0), "--buildVersion": long(0),
        ],
        dashWords: [
            "-productName": 0, "-productVersion": 0,
            "-productVersionExtra": 0, "-buildVersion": 0,
        ]
    )

    static func swVers(_ args: [String]) -> Bool {
        simple(args, swVersSpec, operands: .none)
    }

    static let uptimeSpec = OptionSpec()

    // MARK: - find

    static let findGlobalFlags: Set<Character> = ["H", "L", "P", "E", "X", "d", "s", "x"]
    static let findNoValue: Set<String> = [
        "-d", "-depth", "-empty", "-local", "-ls", "-mount", "-nogroup",
        "-nouser", "-print", "-print0", "-prune", "-xdev",
    ]
    /// Primaries whose value is a file under the cwd.
    static let findFileValues: Set<String> = ["-anewer", "-cnewer", "-newer", "-samefile"]
    /// Primaries whose value is a number, time, pattern, user, or flag set.
    static let findOtherValues: Set<String> = [
        "-amin", "-atime", "-Bmin", "-Btime", "-cmin", "-ctime", "-flags",
        "-gid", "-group", "-ilname", "-iname", "-inum", "-ipath", "-iregex",
        "-iwholename", "-links", "-lname", "-maxdepth", "-mindepth", "-mmin",
        "-mtime", "-name", "-path", "-perm", "-regex", "-size", "-type",
        "-uid", "-user", "-wholename",
    ]

    static func find(_ args: [String]) -> Bool {
        var paths: [String] = []
        var pathSource = false
        var expressionStarted = false
        var index = 0
        while index < args.count {
            let word = args[index]
            index += 1
            if word == "-f" {
                guard index < args.count else { return false }
                guard isCwdPath(args[index]) else { return false }
                pathSource = true
                index += 1
                continue
            }
            if word.count == 2, word.hasPrefix("-"), let letter = word.last, findGlobalFlags.contains(letter) {
                if letter == "d", !paths.isEmpty { expressionStarted = true }
                continue
            }
            if word == "-depth" {
                expressionStarted = true
                if index < args.count, Int(args[index]) != nil {
                    index += 1
                }
                continue
            }
            if findNoValue.contains(word) {
                expressionStarted = true
                continue
            }
            if findFileValues.contains(word) {
                expressionStarted = true
                guard index < args.count, isCwdPath(args[index]) else { return false }
                index += 1
                continue
            }
            if findOtherValues.contains(word) {
                expressionStarted = true
                guard index < args.count else { return false }
                index += 1
                continue
            }
            if word.hasPrefix("-newer"), word.count == 8 {
                let suffix = Array(word.suffix(2))
                guard "aBcm".contains(suffix[0]), "aBcm t".contains(suffix[1]) else { return false }
                expressionStarted = true
                guard index < args.count else { return false }
                if suffix[1] != "t" {
                    guard isCwdPath(args[index]) else { return false }
                }
                index += 1
                continue
            }
            if word.hasPrefix("-") { return false }
            guard !expressionStarted else { return false }
            guard isCwdPath(word) else { return false }
            paths.append(word)
        }
        return !paths.isEmpty || pathSource
    }

    // MARK: - git

    struct GitRow: Sendable {
        var spec: OptionSpec
        /// Non-patch output options that make a diff/log/show patch-free.
        var nonPatch: Set<String> = []
        var patch: Set<String> = []
        var requiresNonPatch = false
        /// Paths only after `--`; otherwise positional words are revisions.
        var pathsAfterTerminatorOnly = true
        var allowsPaths = true
        var allowsRevisions = true
        /// `-O` and friends: reject an option that starts with this.
        var excludedPrefixes: [String] = []
    }

    static func gitSpec(
        flags: Set<Character> = [], values: Set<Character> = [], numbers: Bool = false,
        longs: [String: LongSpec] = [:]
    ) -> OptionSpec {
        OptionSpec(flags: flags, values: values, numbers: numbers, longs: longs)
    }

    static let gitCommonDiffLongs: [String: LongSpec] = [
        "--stat": long(0), "--numstat": long(0), "--shortstat": long(0),
        "--name-only": long(0), "--name-status": long(0), "--raw": long(0),
        "--dirstat": long(0, attachedValue: true), "--summary": long(0),
        "--compact-summary": long(0),
        "--no-patch": long(0), "--no-ext-diff": long(0), "--no-textconv": long(0),
        "--patch": long(0), "--patch-with-raw": long(0), "--patch-with-stat": long(0),
        "--stat-width": long(1), "--stat-name-width": long(1), "--stat-count": long(1),
        "--stat-graph-width": long(1), "--color": long(0, attachedValue: true),
        "--no-color": long(0),
        "--word-diff": long(0, attachedValue: true), "--word-diff-regex": long(1),
        "--color-words": long(0, attachedValue: true),
        "--color-moved": long(0, attachedValue: true),
        "--color-moved-ws": long(0, attachedValue: true), "--unified": long(1),
        "--inter-hunk-context": long(1), "--function-context": long(0),
        "--src-prefix": long(1), "--dst-prefix": long(1), "--line-prefix": long(1),
        "--output-indicator-new": long(1), "--output-indicator-old": long(1),
        "--output-indicator-context": long(1), "--anchored": long(1),
        "--patience": long(0), "--minimal": long(0), "--histogram": long(0),
        "--diff-algorithm": long(1), "--ignore-space-at-eol": long(0),
        "--ignore-space-change": long(0), "--ignore-all-space": long(0),
        "--ignore-blank-lines": long(0), "--ignore-cr-at-eol": long(0),
        "--ignore-submodules": long(0, attachedValue: true),
        "--submodule": long(0, attachedValue: true),
        "--text": long(0), "--full-index": long(0), "--binary": long(0),
        "--abbrev": long(0, attachedValue: true), "--no-renames": long(0),
        "--find-renames": long(0, attachedValue: true),
        "--find-copies": long(0), "--find-copies-harder": long(0),
        "--pickaxe-regex": long(0), "--pickaxe-all": long(0),
        "--break-rewrites": long(0), "--irreversible-delete": long(0),
        "--relative": long(0), "--no-relative": long(0),
        "--ws-error-highlight": long(1), "--no-ws-error-highlight": long(0),
    ]

    static let gitStatusRow = GitRow(
        spec: gitSpec(
            flags: ["b", "s", "v", "z"],
            longs: [
                "--short": long(0), "--branch": long(0), "--long": long(0),
                "--verbose": long(0),
                "--porcelain": long(0, attachedValue: true), "--show-stash": long(0),
                "--no-show-stash": long(0), "--ahead-behind": long(0),
                "--no-ahead-behind": long(0), "--renames": long(0),
                "--no-renames": long(0),
                "--untracked-files": long(0, attachedValue: true),
                "--ignored": long(0, attachedValue: true),
                "--ignore-submodules": long(0, attachedValue: true),
                "--column": long(0, attachedValue: true), "--no-column": long(0),
                "--null": long(0), "--color": long(0, attachedValue: true),
                "--no-color": long(0),
                "--find-renames": long(0, attachedValue: true),
                "--find-copies": long(0, attachedValue: true),
                "--find-copies-harder": long(0), "--no-find-copies-harder": long(0),
            ]
        ),
        allowsRevisions: false
    )

    static let gitDiffRow = GitRow(
        spec: gitSpec(
            flags: ["p", "u", "s", "a", "b", "w", "R", "M", "C", "W"],
            values: ["U", "O", "G", "S"],
            longs: gitCommonDiffLongs
        ),
        nonPatch: ["--stat", "--numstat", "--shortstat", "--name-only", "--name-status",
                   "--raw", "--dirstat", "--summary", "--compact-summary"],
        patch: ["-p", "-u", "--patch", "--patch-with-raw", "--patch-with-stat"]
    )

    static let gitLogRow = GitRow(
        spec: gitSpec(
            flags: ["p", "u", "s", "i", "E", "F"],
            values: ["n"],
            numbers: true,
            longs: gitCommonDiffLongs.merging([
                "--oneline": long(0), "--decorate": long(0, attachedValue: true),
                "--no-decorate": long(0),
                "--abbrev-commit": long(0), "--no-abbrev-commit": long(0),
                "--graph": long(0), "--no-graph": long(0), "--date": long(1),
                "--relative-date": long(0), "--author": long(1), "--committer": long(1),
                "--grep": long(1), "--regexp-ignore-case": long(0),
                "--extended-regexp": long(0), "--fixed-strings": long(0),
                "--basic-regexp": long(0), "--all-match": long(0),
                "--merges": long(0), "--no-merges": long(0),
                "--min-parents": long(1), "--max-parents": long(1),
                "--no-min-parents": long(0), "--no-max-parents": long(0),
                "--first-parent": long(0), "--topo-order": long(0),
                "--date-order": long(0), "--reverse": long(0),
                "--no-walk": long(0, attachedValue: true), "--do-walk": long(0), "--skip": long(1),
                "--max-count": long(1), "--since": long(1), "--after": long(1),
                "--until": long(1), "--before": long(1), "--all": long(0),
                "--branches": long(0), "--tags": long(0), "--remotes": long(0),
                "--glob": long(1), "--exclude": long(1), "--reflog": long(0),
                "--single-worktree": long(0), "--ignore-missing": long(0),
                "--stdin": long(0), "--cherry-mark": long(0),
                "--cherry-pick": long(0), "--left-right": long(0),
                "--boundary": long(0), "--format": long(1),
                "--pretty": long(0, attachedValue: true),
                "--encoding": long(1), "--notes": long(0, attachedValue: true),
                "--no-notes": long(0), "--show-notes": long(0, attachedValue: true),
                "--standard-notes": long(0),
                "--no-standard-notes": long(0), "--count": long(0),
            ]) { _, new in new }
        ),
        nonPatch: [],
        patch: ["-p", "-u", "--patch", "--patch-with-raw", "--patch-with-stat"]
    )

    static let gitShowRow = GitRow(
        spec: gitLogRow.specWith(["--quiet": long(0)], flags: ["q"]),
        nonPatch: ["--stat", "--numstat", "--shortstat", "--name-only", "--name-status",
                   "--no-patch", "-s", "-q", "--quiet"],
        patch: ["-p", "-u", "--patch", "--patch-with-raw", "--patch-with-stat"],
        requiresNonPatch: true
    )

    static let gitRevListRow = GitRow(
        spec: gitSpec(
            flags: ["i", "E", "F"],
            longs: [
                "--count": long(0), "--max-count": long(1), "--skip": long(1),
                "--all": long(0), "--branches": long(0), "--tags": long(0),
                "--remotes": long(0), "--glob": long(1), "--exclude": long(1),
                "--since": long(1), "--until": long(1), "--author": long(1),
                "--committer": long(1), "--grep": long(1),
                "--regexp-ignore-case": long(0), "--extended-regexp": long(0),
                "--fixed-strings": long(0), "--basic-regexp": long(0),
                "--merges": long(0), "--no-merges": long(0),
                "--min-parents": long(1), "--max-parents": long(1),
                "--no-min-parents": long(0), "--no-max-parents": long(0),
                "--first-parent": long(0), "--topo-order": long(0),
                "--date-order": long(0), "--reverse": long(0),
                "--no-walk": long(0, attachedValue: true), "--do-walk": long(0),
                "--pretty": long(0, attachedValue: true), "--format": long(1),
                "--abbrev-commit": long(0), "--abbrev": long(0, attachedValue: true),
                "--oneline": long(0), "--parents": long(0), "--children": long(0),
                "--timestamp": long(0), "--left-right": long(0),
                "--left-only": long(0), "--right-only": long(0),
                "--cherry-pick": long(0), "--cherry-mark": long(0),
                "--boundary": long(0), "--objects": long(0),
                "--objects-edge": long(0), "--unpacked": long(0),
                "--disk-usage": long(0), "--filter": long(1),
                "--missing": long(1), "--use-bitmap-index": long(0),
                "--progress": long(0), "--stdin": long(0), "--quiet": long(0),
                "--commit-header": long(0), "--no-commit-header": long(0),
            ]
        ),
        pathsAfterTerminatorOnly: true,
        allowsPaths: false
    )

    static let gitRevParseRow = GitRow(
        spec: gitSpec(
            longs: [
                "--verify": long(0), "--short": long(0, attachedValue: true),
                "--sq": long(0),
                "--sq-quote": long(0), "--not": long(0), "--symbolic": long(0),
                "--symbolic-full-name": long(0),
                "--abbrev-ref": long(0, attachedValue: true),
                "--all": long(0), "--branches": long(0), "--tags": long(0),
                "--remotes": long(0), "--glob": long(1), "--exclude": long(1),
                "--disambiguate": long(1), "--default": long(1), "--prefix": long(1),
                "--revs-only": long(0), "--no-revs": long(0), "--flags": long(0),
                "--no-flags": long(0), "--local-env-vars": long(0),
                "--git-dir": long(0), "--absolute-git-dir": long(0),
                "--show-toplevel": long(0), "--show-prefix": long(0),
                "--show-cdup": long(0), "--show-superproject-working-tree": long(0),
                "--shared-index-path": long(0), "--path-format": long(1),
                "--resolve-git-dir": long(1), "--is-inside-work-tree": long(0),
                "--is-inside-git-dir": long(0), "--is-bare-repository": long(0),
                "--is-shallow-repository": long(0),
                "--show-object-format": long(0, attachedValue: true),
                "--show-ref-format": long(0), "--parseopt": long(0),
                "--stuck-long": long(0), "--keep-dashdash": long(0),
                "--stop-at-first-non-option": long(0), "--quiet": long(0),
            ]
        ),
        pathsAfterTerminatorOnly: false,
        allowsPaths: true,
        allowsRevisions: true
    )

    static let gitLsFilesRow = GitRow(
        spec: gitSpec(
            flags: ["c", "d", "m", "o", "i", "s", "u", "k", "t", "v", "f", "z"],
            values: ["x", "X"],
            longs: [
                "--cached": long(0), "--deleted": long(0), "--modified": long(0),
                "--others": long(0), "--ignored": long(0), "--stage": long(0),
                "--directory": long(0), "--no-empty-directory": long(0),
                "--unmerged": long(0), "--killed": long(0), "--debug": long(0),
                "--eol": long(0), "--full-name": long(0),
                "--abbrev": long(0, attachedValue: true),
                "--format": long(1), "--verbose": long(0),
                "--error-unmatch": long(0), "--with-tree": long(1),
                "--deduplicate": long(0), "--exclude": long(1),
                "--exclude-from": long(1), "--exclude-per-directory": long(1),
                "--exclude-standard": long(0),
            ]
        ),
        pathsAfterTerminatorOnly: false
    )

    static let gitLsTreeRow = GitRow(
        spec: gitSpec(
            flags: ["d", "r", "t", "l", "z"],
            longs: [
                "--long": long(0), "--name-only": long(0), "--name-status": long(0),
                "--object-only": long(0), "--abbrev": long(0, attachedValue: true),
                "--full-name": long(0),
                "--full-tree": long(0), "--format": long(1),
            ]
        ),
        pathsAfterTerminatorOnly: false
    )

    static let gitGrepRow = GitRow(
        spec: gitSpec(
            flags: ["a", "I", "i", "w", "v", "h", "H", "E", "G", "F", "n", "l", "L", "z", "o", "c", "p", "W", "q"],
            values: ["e", "f"],
            longs: [
                "--text": long(0), "--ignore-case": long(0), "--word-regexp": long(0),
                "--invert-match": long(0), "--extended-regexp": long(0),
                "--basic-regexp": long(0), "--fixed-strings": long(0),
                "--line-number": long(0), "--files-with-matches": long(0),
                "--name-only": long(0), "--files-without-match": long(0),
                "--null": long(0), "--only-matching": long(0), "--count": long(0),
                "--show-function": long(0), "--function-context": long(0),
                "--color": long(0, attachedValue: true), "--no-color": long(0),
                "--break": long(0),
                "--heading": long(0), "--full-name": long(0), "--untracked": long(0),
                "--no-index": long(0), "--cached": long(0), "--threads": long(1),
                "--quiet": long(0), "--and": long(0), "--or": long(0),
                "--not": long(0), "--all-match": long(0), "--max-depth": long(1),
                "--no-textconv": long(0), "--no-ext-grep": long(0),
                "--column": long(0), "--no-column": long(0),
            ]
        ),
        pathsAfterTerminatorOnly: false
    )

    static let gitDescribeRow = GitRow(
        spec: gitSpec(
            longs: [
                "--dirty": long(0, attachedValue: true), "--all": long(0),
                "--tags": long(0),
                "--contains": long(0), "--abbrev": long(0, attachedValue: true),
                "--candidates": long(1),
                "--exact-match": long(0), "--debug": long(0), "--long": long(0),
                "--match": long(1), "--exclude": long(1), "--always": long(0),
                "--first-parent": long(0), "--broken": long(0, attachedValue: true),
            ]
        ),
        pathsAfterTerminatorOnly: true,
        allowsPaths: false
    )

    static let gitBlameRow = GitRow(
        spec: gitSpec(
            flags: ["l", "t", "f", "n", "N", "s", "e", "w", "b", "h", "c", "p", "M", "C"],
            values: ["L", "S", "U"],
            numbers: true,
            longs: [
                "--reverse": long(0), "--first-parent": long(0),
                "--porcelain": long(0), "--line-porcelain": long(0),
                "--incremental": long(0), "--root": long(0),
                "--show-stats": long(0), "--progress": long(0),
                "--abbrev": long(0, attachedValue: true), "--date": long(1),
                "--ignore-rev": long(1), "--ignore-revs-file": long(1),
                "--ignore-all-space": long(0), "--ignore-space-change": long(0),
                "--minimal": long(0), "--diff-algorithm": long(1),
                "--anchored": long(1), "--encoding": long(1),
                "--contents": long(1), "--no-renames": long(0),
                "--color-lines": long(0), "--color-by-age": long(0),
                "--score-debug": long(0), "--no-score-debug": long(0),
                "--unified": long(1),
            ]
        ),
        pathsAfterTerminatorOnly: false
    )

    static let gitShortlogRow = GitRow(
        spec: gitSpec(
            flags: ["n", "s", "e", "i", "E", "F", "w"],
            numbers: true,
            longs: [
                "--numbered": long(0), "--summary": long(0), "--email": long(0),
                "--format": long(1), "--group": long(1), "--no-group": long(0),
                "--date": long(1), "--author": long(1),
                "--max-count": long(1), "--skip": long(1),
                "--since": long(1), "--until": long(1),
                "--no-merges": long(0), "--merges": long(0),
                "--first-parent": long(0), "--all": long(0),
                "--branches": long(0), "--tags": long(0), "--remotes": long(0),
                "--glob": long(1), "--exclude": long(1), "--grep": long(1),
                "--regexp-ignore-case": long(0), "--extended-regexp": long(0),
                "--fixed-strings": long(0),
            ]
        ),
        pathsAfterTerminatorOnly: true,
        allowsPaths: false
    )

    static func git(_ args: [String]) -> Bool {
        var index = 0
        if index < args.count, args[index] == "--no-pager" { index += 1 }
        guard index < args.count else { return false }
        let subcommand = args[index]
        guard !subcommand.hasPrefix("-") else { return false }
        index += 1
        let rest = Array(args[index...])
        switch subcommand {
        case "status": return gitRow(rest, gitStatusRow)
        case "diff": return gitDiff(rest)
        case "log": return gitLog(rest)
        case "show": return gitShow(rest)
        case "rev-list": return gitRow(rest, gitRevListRow)
        case "rev-parse": return gitRevParse(rest)
        case "ls-files": return gitLsFiles(rest)
        case "ls-tree": return gitLsTree(rest)
        case "grep": return gitGrep(rest)
        case "describe": return gitRow(rest, gitDescribeRow)
        case "blame": return gitBlame(rest)
        case "shortlog": return gitRow(rest, gitShortlogRow)
        case "remote": return gitRemote(rest)
        case "reflog": return gitReflog(rest)
        default: return false
        }
    }

    static func gitRow(_ args: [String], _ row: GitRow) -> Bool {
        let scanned = scan(args, row.spec)
        guard scanned.known else { return false }
        for prefix in row.excludedPrefixes where scanned.given.contains(where: { $0.hasPrefix(prefix) }) {
            return false
        }
        if row.requiresNonPatch, scanned.given.isDisjoint(with: row.nonPatch) { return false }
        if !row.patch.isEmpty, !scanned.given.isDisjoint(with: row.patch) {
            guard scanned.given.contains("--no-ext-diff"), scanned.given.contains("--no-textconv") else { return false }
        }
        return gitOperands(scanned, row: row)
    }

    static func gitOperands(_ scanned: Scanned, row: GitRow) -> Bool {
        var sawTerminator = false
        for (index, word) in scanned.positionals.enumerated() {
            if scanned.afterTerminator[index] { sawTerminator = true }
            if sawTerminator {
                guard row.allowsPaths, isCwdPath(word) else { return false }
            } else {
                guard row.allowsRevisions, isRevision(word) else { return false }
            }
        }
        return true
    }

    static func gitDiff(_ args: [String]) -> Bool {
        let row = gitDiffRow
        let scanned = scan(args, row.spec)
        guard scanned.known else { return false }
        // `--no-index` is excluded: it is absent from the spec, so `known`
        // already failed; this also catches a future accidental addition.
        guard !scanned.given.contains("--no-index"), !scanned.given.contains("--output"),
              !scanned.given.contains("--ext-diff"), !scanned.given.contains("--textconv"),
              !scanned.given.contains("--show-signature"), !scanned.given.contains("--check"),
              !scanned.given.contains("--exit-code"), !scanned.given.contains("--quiet") else { return false }
        guard pathValues(scanned, ["-O"]) else { return false }
        let hasPatch = !scanned.given.isDisjoint(with: row.patch)
        let hasNonPatch = !scanned.given.isDisjoint(with: row.nonPatch)
        if hasPatch || !hasNonPatch {
            guard scanned.given.contains("--no-ext-diff"), scanned.given.contains("--no-textconv") else { return false }
        }
        return gitOperands(scanned, row: row)
    }

    static func gitLog(_ args: [String]) -> Bool {
        let scanned = scan(args, gitLogRow.spec)
        guard scanned.known else { return false }
        guard !scanned.given.contains("--output"), !scanned.given.contains("--ext-diff"),
              !scanned.given.contains("--textconv"), !scanned.given.contains("--show-signature"),
              !scanned.given.contains("--open-files-in-pager"),
              !scanned.given.contains(where: { $0 == "-L" || $0.hasPrefix("-L") }) else { return false }
        if !scanned.given.isDisjoint(with: gitLogRow.patch) {
            guard scanned.given.contains("--no-ext-diff"), scanned.given.contains("--no-textconv") else { return false }
        }
        return gitOperands(scanned, row: gitLogRow)
    }

    static func gitShow(_ args: [String]) -> Bool {
        let row = gitShowRow
        let scanned = scan(args, row.spec)
        guard scanned.known else { return false }
        guard !scanned.given.contains("--output"), !scanned.given.contains("--ext-diff"),
              !scanned.given.contains("--textconv"), !scanned.given.contains("--show-signature"),
              !scanned.given.contains("--open-files-in-pager"),
              !scanned.given.contains(where: { $0 == "-L" || $0.hasPrefix("-L") }) else { return false }
        guard !scanned.given.isDisjoint(with: row.nonPatch) else { return false }
        if !scanned.given.contains(where: { row.patch.contains($0) }) {
            return gitOperands(scanned, row: row)
        }
        guard scanned.given.contains("--no-ext-diff"), scanned.given.contains("--no-textconv") else { return false }
        return gitOperands(scanned, row: row)
    }

    static func gitRevParse(_ args: [String]) -> Bool {
        let scanned = scan(args, gitRevParseRow.spec)
        guard scanned.known else { return false }
        guard pathValues(scanned, ["--resolve-git-dir"]) else { return false }
        for (index, word) in scanned.positionals.enumerated() {
            if scanned.afterTerminator[index] {
                guard isCwdPath(word) else { return false }
            } else {
                guard isRevision(word), isCwdPath(word) else { return false }
            }
        }
        return true
    }

    static func gitLsFiles(_ args: [String]) -> Bool {
        let scanned = scan(args, gitLsFilesRow.spec)
        guard scanned.known else { return false }
        guard pathValues(scanned, ["-X", "--exclude-from", "--exclude-per-directory"]) else { return false }
        // `--with-tree` names a tree-ish, not a file to read.
        return scanned.positionals.allSatisfy(isCwdPath)
    }

    static func gitLsTree(_ args: [String]) -> Bool {
        let scanned = scan(args, gitLsTreeRow.spec)
        guard scanned.known else { return false }
        guard let tree = scanned.positionals.first, isRevision(tree), isCwdPath(tree) else { return false }
        return scanned.positionals.dropFirst().allSatisfy { isCwdPath($0) && !$0.hasPrefix(":") }
    }

    static func gitGrep(_ args: [String]) -> Bool {
        let row = gitGrepRow
        let scanned = scan(args, row.spec)
        guard scanned.known else { return false }
        guard !scanned.given.contains("-O"), !scanned.given.contains("--open-files-in-pager"),
              !scanned.given.contains("--textconv"), !scanned.given.contains("--ext-grep"),
              !scanned.given.contains("--recurse-submodules"),
              !scanned.given.contains(where: { $0.hasPrefix("-O") }) else { return false }
        guard pathValues(scanned, ["-f"]) else { return false }
        let patternGiven = !scanned.given.isDisjoint(with: ["-e", "-f"])
        var revisions: [String] = []
        var paths: [String] = []
        for (index, word) in scanned.positionals.enumerated() {
            if scanned.afterTerminator[index] { paths.append(word) } else { revisions.append(word) }
        }
        guard patternGiven || !revisions.isEmpty else { return false }
        if !patternGiven { revisions.removeFirst() }
        return revisions.allSatisfy(isRevision) && paths.allSatisfy(isCwdPath)
    }

    static func gitBlame(_ args: [String]) -> Bool {
        let scanned = scan(args, gitBlameRow.spec)
        guard scanned.known else { return false }
        guard pathValues(scanned, ["-S", "--ignore-revs-file", "--contents"]) else { return false }
        let before = scanned.positionals.enumerated().filter { !$0.element.isEmpty && !scanned.afterTerminator[$0.offset] }.map(\.element)
        let after = scanned.positionals.enumerated().filter { scanned.afterTerminator[$0.offset] }.map(\.element)
        if !after.isEmpty {
            guard before.allSatisfy(isRevision), after.allSatisfy(isCwdPath) else { return false }
            return true
        }
        switch before.count {
        case 0: return false
        case 1: return isCwdPath(before[0])
        case 2: return isRevision(before[0]) && isCwdPath(before[1])
        default: return false
        }
    }

    static func gitRemote(_ args: [String]) -> Bool {
        guard !args.isEmpty else { return true }
        if args == ["-v"] || args == ["--verbose"] { return true }
        guard args.first == "get-url" else { return false }
        var rest = Array(args.dropFirst())
        var names: [String] = []
        var optionsDone = false
        while !rest.isEmpty {
            let word = rest.removeFirst()
            if optionsDone || !word.hasPrefix("-") {
                names.append(word)
                continue
            }
            if word == "--" { optionsDone = true; continue }
            guard word == "--all" || word == "--push" else { return false }
        }
        guard names.count == 1 else { return false }
        return isRemoteName(names[0])
    }

    static func isRemoteName(_ name: String) -> Bool {
        guard !name.isEmpty, name != ".", name != "..", !name.hasPrefix("-"), !name.contains("..") else { return false }
        return name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." || $0 == "_" || $0 == "-" }
    }

    static func gitReflog(_ args: [String]) -> Bool {
        let spec = OptionSpec(
            flags: ["z"],
            longs: [
                "--all": long(0), "--date": long(1, attachedOnly: true),
                "--pretty": long(1, attachedOnly: true), "--format": long(1, attachedOnly: true),
                "--oneline": long(0), "--max-count": long(1, attachedOnly: true),
                "--abbrev": long(1, attachedOnly: true), "--abbrev-commit": long(0),
            ]
        )
        var subcommand: String?
        var refs: [String] = []
        var optionWords: [String] = []
        for word in args {
            if word == "--" { return false }
            if subcommand == nil, ["show", "list", "exists"].contains(word) {
                subcommand = word
                continue
            }
            if !word.hasPrefix("-") {
                // `write`, `delete`, `drop` and `expire` are write
                // subcommands, never refs of an allowed read-only form.
                guard !["write", "delete", "drop", "expire"].contains(word) else { return false }
                refs.append(word)
                continue
            }
            optionWords.append(word)
        }
        let scanned = scan(optionWords, spec)
        guard scanned.known else { return false }
        if subcommand == "exists" {
            guard refs.count == 1 else { return false }
        }
        return refs.allSatisfy { isRevision($0) && isCwdPath($0) }
    }
}

private extension DryRunAllowlist.GitRow {
    func specWith(
        _ extra: [String: DryRunAllowlist.LongSpec], flags: Set<Character>
    ) -> DryRunAllowlist.OptionSpec {
        var copy = spec
        copy.longs.merge(extra) { _, new in new }
        copy.flags.formUnion(flags)
        return copy
    }
}