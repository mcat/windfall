import Foundation

// The utilities `PipedInputRepairer` repairs, with an exact option table for
// each, as the macOS 27 man pages give them. They are the repair's own and
// are not used by `PipedInputRule`, so the lint of `stdinLint` does not move.
//
// A command is repaired only when every option it gives is in its table: an
// option the table does not list may take a value, and that value would be
// taken for a file. A utility with no table is never repaired.

extension PipedInputRepairer {
    /// How the repair reads one utility's arguments.
    struct Syntax: Sendable {
        /// Single-letter options that take no value.
        var flags: Set<Character> = []
        /// Single-letter options that take a value, attached or as the next word.
        var values: Set<Character> = []
        /// Numbers as options, as in `head -5` or `fmt -72`.
        var numbers = false
        /// Letters may be grouped in one word (`-nr`). Off for utilities that
        /// read each option word whole (xxd, strings), where a longer word
        /// such as `-cols` is not a group of letters.
        var groups = true
        /// Long options, with how many words follow as values when no `=` is given.
        var longs: [String: Int] = [:]
        /// Single-dash words longer than one letter that take no value (`xxd -ps`).
        var words: Set<String> = []
        /// The first operand is a pattern or program (grep, sed, awk, jq) unless one of `programOptions` gives it.
        var program = false
        var programOptions: Set<String> = []
        /// Options whose value is a program or pattern file. Standard input
        /// there leaves no input to read (`awk -f -`), so the repair is not made.
        var programFiles: Set<String> = []
        /// Flags that make the first operand a program file (jq's `-f`, which
        /// takes no value). Standard input there stops the repair too.
        var programFileFlags: Set<String> = []
        /// Options whose value is the file the command reads (`base64 -i`).
        /// Unless that is standard input, the command reads no other input.
        var inputOptions: Set<String> = []
        /// Options whose value is a file the command writes (`sort -o`).
        var outputOptions: Set<String> = []
        /// Options after which operands are arguments, not files (jq `--args`).
        var restAreArguments: Set<String> = []
        /// Options that make the command walk folders, edit files in place or
        /// read something else, so it reads no standard input: no repair.
        var declining: Set<String> = []
        /// Option values with the same effect, such as `grep -d recurse`.
        var decliningValues: [String: Set<String>] = [:]
        /// When not empty, the repair is made only with one of these options
        /// (gzip writes to standard output only with `-c`).
        var requires: Set<String> = []
        /// At most this many file operands. More means one of them is an output file (uniq, xxd).
        var maxFiles = Int.max
        /// Which operands are not files.
        var operands: Operands = .files
        /// Options may follow operands, as with getopt_long (sort, grep, jq).
        /// False for the utilities that stop reading options at the first
        /// operand (cat, head, sed, awk and most others on macOS): there a
        /// later word that starts with `-` is an operand, so the repair is not made.
        var permutes = true
    }

    /// Operands that are not files, by utility.
    enum Operands: Sendable {
        /// Every operand is a file.
        case files
        /// awk: `var=value` operands are assignments.
        case awk
        /// tail, less, more, pr: an operand starting with `+` is an option (`tail +2`, `less +G`).
        case plusOptions
        /// fmt: up to two leading numbers are the goal and maximum widths.
        case fmt
        /// od: an operand starting with `+` or a digit may be an offset; no repair.
        case od
        /// sort: an operand starting with `+` is an old key; no repair.
        case sort
        /// read: the operands are variable names.
        case names
    }

    /// Commands that read standard input whatever their arguments are, and
    /// whose operands are not files they read: tr's character sets, tee's
    /// output files, pbcopy's options.
    static let alwaysReaders: Set<String> = ["tr", "tee", "pbcopy"]

    /// Commands that never read standard input: `PipedInputRule.nonReaders`
    /// and a few more. A later command of the line with one of these names
    /// leaves the piped input to the first.
    static let nonReaders: Set<String> = PipedInputRule.nonReaders.union([
        "ls", "pwd", "date", "whoami", "hostname", "uname", "basename", "dirname", "id", "uptime", "sw_vers",
        "df", "du", "ps", "which", "stat", "sleep", "seq", "jot", "print", "exit", "return", "unset", "wait",
    ])

    /// Commands that run their standard input as code, or turn it into
    /// arguments. When one comes after the first command, the piped input
    /// would reach it, so the repair is not made. Names starting with python
    /// or perl count too. Besides shells and interpreters: m4 (`syscmd`),
    /// ed and the vi family (`!`), sqlite3 (`.shell`), mysql and psql
    /// (`\!`), lldb and gdb (`shell`), at and batch, which run it later,
    /// crontab, which installs it, and ssh, which runs it on another machine.
    static let codeRunners: Set<String> = [
        "sh", "bash", "zsh", "dash", "ksh", "csh", "tcsh", "fish", "ruby", "node", "nodejs", "deno", "bun", "php",
        "osascript", "swift", "lua", "tclsh", "wish", "expect", "Rscript", "source", ".", "eval", "xargs", "parallel",
        "m4", "ed", "red", "ex", "vi", "vim", "nvim", "view", "sqlite3", "mysql", "psql", "lldb", "gdb",
        "at", "batch", "crontab", "ssh",
    ]

    static func isCodeRunner(_ name: String) -> Bool {
        codeRunners.contains(name) || name.hasPrefix("python") || name.hasPrefix("perl")
    }

    /// True for rm, cp, mv and ln with `-i`, and rm with `-I`, which read
    /// their answer on standard input although they never read it otherwise.
    static func readsAnAnswer(_ name: String, _ args: [String]) -> Bool {
        guard ["rm", "cp", "mv", "ln"].contains(name) else { return false }
        for arg in args {
            if arg == "--" { break }
            if arg.hasPrefix("--") {
                if arg.hasPrefix("--interactive") { return true }
            } else if arg.hasPrefix("-"), arg.dropFirst().contains(where: { $0 == "i" || (name == "rm" && $0 == "I") }) {
                return true
            }
        }
        return false
    }

    static let grep = Syntax(
        flags: Set("abcEFGHhIiJLlMnOopqRrSsUVvwXxZz"), values: Set("ABCdDefm"), numbers: true,
        longs: [
            "--after-context": 1, "--before-context": 1, "--context": 0, "--regexp": 1, "--file": 1, "--max-count": 1,
            "--binary-files": 1, "--color": 0, "--colour": 0, "--label": 1, "--line-buffered": 0, "--null": 0,
            "--include": 1, "--exclude": 1, "--include-dir": 1, "--exclude-dir": 1, "--count": 0, "--ignore-case": 0,
            "--invert-match": 0, "--word-regexp": 0, "--line-regexp": 0, "--files-with-matches": 0,
            "--files-without-match": 0, "--only-matching": 0, "--quiet": 0, "--silent": 0, "--no-messages": 0,
            "--extended-regexp": 0, "--fixed-strings": 0, "--basic-regexp": 0, "--line-number": 0,
            "--with-filename": 0, "--no-filename": 0, "--text": 0, "--byte-offset": 0, "--devices": 1,
            "--directories": 1, "--recursive": 0, "--dereference-recursive": 0, "--null-data": 0,
            "--version": 0, "--help": 0,
        ],
        program: true, programOptions: ["-e", "-f", "--regexp", "--file"], programFiles: ["-f", "--file"],
        declining: ["-r", "-R", "--recursive", "--dereference-recursive"],
        decliningValues: ["-d": ["recurse"], "--directories": ["recurse"]]
    )

    static let gzipLongs: [String: Int] = [
        "--stdout": 0, "--to-stdout": 0, "--decompress": 0, "--uncompress": 0, "--force": 0, "--help": 0,
        "--keep": 0, "--list": 0, "--license": 0, "--no-name": 0, "--name": 0, "--quiet": 0, "--recursive": 0,
        "--suffix": 1, "--test": 0, "--verbose": 0, "--version": 0, "--fast": 0, "--best": 0,
    ]

    static let checksumLongs: [String: Int] = [
        "--binary": 0, "--check": 0, "--help": 0, "--ignore-missing": 0, "--quiet": 0, "--status": 0,
        "--strict": 0, "--tag": 0, "--text": 0, "--version": 0, "--warn": 0, "--zero": 0,
    ]

    static let less = Syntax(
        flags: Set("aABcCdeEfFgGiIJKLmMnNqQrRsSuUVwWX~"), values: Set("bhjkoOpPtTxyz#"), numbers: true,
        declining: ["-o", "-O", "-t"], operands: .plusOptions, permutes: false
    )

    /// The repair's table, by utility name. `permutes` is as `util FILE -x`
    /// behaves on macOS 27: sort, grep, jq, base64, shasum, md5, the
    /// `*sum` tools, gzip, gunzip, strings and `python3 -m json.tool` read
    /// `-x` as an option, the others as a file.
    static let readers: [String: Syntax] = [
        "cat": Syntax(flags: Set("belnstuv"), permutes: false),
        "sort": Syntax(
            flags: Set("bcCdfghiRMmnrsuVz"), values: Set("kSTto"),
            longs: [
                "--check": 0, "--merge": 0, "--output": 1, "--buffer-size": 1, "--temporary-directory": 1,
                "--unique": 0, "--version": 0, "--help": 0, "--ignore-leading-blanks": 0, "--dictionary-order": 0,
                "--ignore-case": 0, "--general-numeric-sort": 0, "--sort": 1, "--human-numeric-sort": 0,
                "--ignore-nonprinting": 0, "--month-sort": 0, "--numeric-sort": 0, "--random-sort": 0,
                "--reverse": 0, "--version-sort": 0, "--key": 1, "--field-separator": 1, "--zero-terminated": 0,
                "--batch-size": 1, "--compress-program": 1, "--random-source": 1, "--debug": 0, "--parallel": 1,
                "--files0-from": 1, "--radixsort": 0, "--mergesort": 0, "--qsort": 0, "--heapsort": 0, "--mmap": 0,
                "--stable": 0,
            ],
            outputOptions: ["-o", "--output"], declining: ["--files0-from"], operands: .sort
        ),
        "uniq": Syntax(
            flags: Set("cdiuD"), values: Set("fs"),
            longs: ["--count": 0, "--repeated": 0, "--all-repeated": 0, "--skip-fields": 1, "--ignore-case": 0,
                    "--skip-chars": 1, "--unique": 0],
            maxFiles: 1, permutes: false
        ),
        "head": Syntax(values: Set("nc"), numbers: true, longs: ["--lines": 1, "--bytes": 1], permutes: false),
        "tail": Syntax(flags: Set("Ffrqv"), values: Set("bcn"), numbers: true, longs: ["--lines": 1, "--bytes": 1],
                       operands: .plusOptions, permutes: false),
        "wc": Syntax(flags: Set("Lclmw"), longs: ["--libxo": 1], permutes: false),
        "cut": Syntax(flags: Set("nsw"), values: Set("bcfd"),
                      longs: ["--delimiter": 1, "--fields": 1, "--bytes": 1, "--characters": 1], permutes: false),
        "grep": grep, "egrep": grep, "fgrep": grep,
        "sed": Syntax(
            flags: Set("EHalnru"), values: Set("efiI"), program: true, programOptions: ["-e", "-f"],
            programFiles: ["-f"], declining: ["-i", "-I"], permutes: false
        ),
        "awk": Syntax(
            values: Set("Ffv"), longs: ["--version": 0], program: true, programOptions: ["-f"], programFiles: ["-f"],
            operands: .awk, permutes: false
        ),
        // In jq 1.7, -f and --from-file are flags: the first operand is then the program file.
        "jq": Syntax(
            flags: Set("nRsCMajrSecVhf"), values: ["L"],
            longs: [
                "--from-file": 0, "--arg": 2, "--argjson": 2, "--slurpfile": 2, "--rawfile": 2, "--indent": 1,
                "--args": 0, "--jsonargs": 0, "--tab": 0, "--seq": 0, "--stream": 0, "--stream-errors": 0,
                "--exit-status": 0, "--raw-output0": 0, "--unbuffered": 0, "--ascii-output": 0, "--sort-keys": 0,
                "--color-output": 0, "--monochrome-output": 0, "--join-output": 0, "--compact-output": 0,
                "--null-input": 0, "--raw-input": 0, "--slurp": 0, "--raw-output": 0, "--version": 0, "--help": 0,
            ],
            program: true, programFileFlags: ["-f", "--from-file"], restAreArguments: ["--args", "--jsonargs"]
        ),
        "nl": Syntax(flags: ["p"], values: Set("bdfhilnsvw"), permutes: false),
        "rev": Syntax(permutes: false),
        "fold": Syntax(flags: Set("bs"), values: ["w"], numbers: true, permutes: false),
        "fmt": Syntax(flags: Set("cmnps"), values: Set("dltw"), numbers: true, operands: .fmt, permutes: false),
        "column": Syntax(flags: Set("tx"), values: Set("cs"), permutes: false),
        "base64": Syntax(
            flags: Set("Ddh"), values: Set("bio"),
            longs: ["--break": 1, "--decode": 0, "--help": 0, "--input": 1, "--output": 1],
            inputOptions: ["-i", "--input"], outputOptions: ["-o", "--output"]
        ),
        "shasum": Syntax(
            flags: Set("0bchqstUvw"), values: ["a"],
            longs: checksumLongs.merging(["--algorithm": 1, "--01": 0, "--UNIVERSAL": 0]) { $1 }
        ),
        // -p reads standard input whatever the operands are.
        "md5": Syntax(flags: Set("pqrtx"), values: Set("cs"), declining: ["-p", "-s", "-t", "-x"]),
        "md5sum": Syntax(flags: Set("bctwz"), longs: checksumLongs),
        "sha1sum": Syntax(flags: Set("bctwz"), longs: checksumLongs),
        "sha224sum": Syntax(flags: Set("bctwz"), longs: checksumLongs),
        "sha256sum": Syntax(flags: Set("bctwz"), longs: checksumLongs),
        "sha384sum": Syntax(flags: Set("bctwz"), longs: checksumLongs),
        "sha512sum": Syntax(flags: Set("bctwz"), longs: checksumLongs),
        "cksum": Syntax(values: ["o"], permutes: false),
        "xxd": Syntax(
            flags: Set("abCEeiprduhv"), values: Set("cglnosR"), groups: false, words: ["-ps", "-plain", "-postscript"],
            declining: ["-i"], maxFiles: 1, permutes: false
        ),
        "od": Syntax(flags: Set("aBbcDdeFfHhIiLlOosvXx"), values: Set("AjNt"), operands: .od, permutes: false),
        "less": less, "more": less,
        "gzip": Syntax(
            flags: Set("cdfhkLlNnqrtVv"), values: ["S"], numbers: true, longs: gzipLongs,
            declining: ["-r", "--recursive"], requires: ["-c", "--stdout", "--to-stdout"]
        ),
        "gunzip": Syntax(
            flags: Set("cfhkLNqrtVv"), values: ["S"], longs: gzipLongs,
            declining: ["-r", "--recursive"], requires: ["-c", "--stdout", "--to-stdout"]
        ),
        // /usr/bin/zcat with an operand looks for FILE.Z, so `zcat FILE.gz`
        // fails, and the repaired `zcat` reads gzip data on standard input.
        "zcat": Syntax(flags: Set("fhV"), permutes: false),
        "iconv": Syntax(
            flags: Set("csl"), values: Set("ft"), longs: ["--from-code": 1, "--to-code": 1, "--list": 0],
            declining: ["-l", "--list"], permutes: false
        ),
        "strings": Syntax(flags: Set("ao"), values: Set("nt"), numbers: true, groups: false),
        "expand": Syntax(values: ["t"], numbers: true, permutes: false),
        "unexpand": Syntax(flags: ["a"], values: ["t"], permutes: false),
        "pr": Syntax(flags: Set("adFfmprteins"), values: Set("hloLw"), numbers: true, operands: .plusOptions,
                     permutes: false),
        "read": Syntax(flags: Set("rsAeE"), values: ["d"], operands: .names, permutes: false),
    ]

    /// `python3 -m json.tool`, which reads standard input with no file. Its
    /// second operand is the output file.
    static let jsonTool = Syntax(
        values: ["m"],
        longs: ["--sort-keys": 0, "--no-ensure-ascii": 0, "--json-lines": 0, "--indent": 1, "--tab": 0,
                "--no-indent": 0, "--compact": 0],
        maxFiles: 1
    )

    /// The repair's syntax for `name` with arguments `args`, or nil when it has none.
    static func syntax(_ name: String, _ args: [String]) -> Syntax? {
        if let syntax = readers[name] { return syntax }
        let version = name.dropFirst("python".count)
        if name.hasPrefix("python"), version.allSatisfy({ $0.isNumber || $0 == "." }),
           args.count >= 2, args[0] == "-m", args[1] == "json.tool" {
            return jsonTool
        }
        return nil
    }

    /// A strict getopt-style scan: like `PipedInputRule.Scan`, and it also
    /// says whether every option is in the table. For a utility that does
    /// not permute, every word after the first operand is an operand.
    struct Scan {
        /// Non-option words with their index in the scanned words, including those after `--`.
        var positionals: [(text: String, index: Int)] = []
        /// How many positionals came before an option of `Syntax.restAreArguments`.
        var positionalsBeforeArguments = Int.max
        /// Each option value, with its option as written: `-f` or `--file`.
        var values: [(option: String, value: String)] = []
        /// Every option given: `-x` for each letter, `--name` for long options, `-#` for a number.
        var given: Set<String> = []
        /// False when an option is not in the table, or a value is missing.
        var known = true

        init(_ args: [String], _ syntax: Syntax) {
            var index = 0
            var optionsDone = false
            while index < args.count {
                let word = args[index]
                index += 1
                if optionsDone || word == "-" || !word.hasPrefix("-") {
                    positionals.append((word, index - 1))
                    if !syntax.permutes { optionsDone = true }
                    continue
                }
                if word == "--" {
                    optionsDone = true
                    continue
                }
                if word.hasPrefix("--") {
                    let eq = word.firstIndex(of: "=")
                    let name = eq.map { String(word[..<$0]) } ?? word
                    given.insert(name)
                    guard let count = syntax.longs[name] else {
                        known = false
                        continue
                    }
                    if let eq {
                        values.append((name, String(word[word.index(after: eq)...])))
                    } else {
                        for _ in 0..<count {
                            guard index < args.count else {
                                known = false
                                break
                            }
                            values.append((name, args[index]))
                            index += 1
                        }
                    }
                    if syntax.restAreArguments.contains(name), positionalsBeforeArguments == .max {
                        positionalsBeforeArguments = positionals.count
                    }
                    continue
                }
                if syntax.words.contains(word) {
                    given.insert(word)
                    continue
                }
                let body = word.dropFirst()
                if syntax.numbers, body.allSatisfy(\.isNumber) {
                    given.insert("-#")
                    continue
                }
                if !syntax.groups {
                    scanWhole(body, args, &index, syntax)
                    continue
                }
                var rest = body
                while let letter = rest.first {
                    rest = rest.dropFirst()
                    if syntax.numbers, letter.isNumber {
                        given.insert("-#")
                        continue
                    }
                    let option = "-" + String(letter)
                    given.insert(option)
                    if syntax.values.contains(letter) {
                        if !rest.isEmpty {
                            values.append((option, String(rest)))
                        } else if index < args.count {
                            values.append((option, args[index]))
                            index += 1
                        } else {
                            known = false
                        }
                        break
                    }
                    if !syntax.flags.contains(letter) {
                        known = false
                        break
                    }
                }
            }
        }

        /// One option word of a utility that reads each word whole: `-p`,
        /// `-c 16`, or `-c16` with a value that starts with a digit or sign.
        private mutating func scanWhole(_ body: Substring, _ args: [String], _ index: inout Int, _ syntax: Syntax) {
            guard let letter = body.first else { return }
            let option = "-" + String(letter)
            given.insert(option)
            let rest = body.dropFirst()
            if syntax.values.contains(letter) {
                if rest.isEmpty, index < args.count {
                    values.append((option, args[index]))
                    index += 1
                } else if let first = rest.first, first.isNumber || first == "+" || first == "-" {
                    values.append((option, String(rest)))
                } else {
                    known = false
                }
            } else if !(syntax.flags.contains(letter) && rest.isEmpty) {
                known = false
            }
        }
    }
}
