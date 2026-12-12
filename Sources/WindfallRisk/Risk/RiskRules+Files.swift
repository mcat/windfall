import Foundation
import WindfallKit

// Rules for commands that delete, overwrite or edit files.

extension RiskRules {
    static let broadTargets: Set<String> = ["/", "/*", "~", "~/", "~/*", "*", ".", "./", "..", "$HOME", "${HOME}", "$HOME/"]

    static func evaluateFileRule(_ name: String, _ args: [String], _ ctx: inout RiskContext, _ depth: Int) -> Bool {
        if name.hasPrefix("mkfs") || name.hasPrefix("newfs") {
            ctx.add(.destructive, "\(name) formats a filesystem and erases what was on it")
            return true
        }
        switch name {
        case "rm":
            rm(args, &ctx)
        case "unlink":
            ctx.add(.destructive, "unlink deletes \(list(args)) permanently")
        case "shred", "srm":
            ctx.add(.destructive, "\(name) overwrites and deletes files so they can't be recovered")
        case "truncate":
            ctx.add(.destructive, "truncate cuts \(list(ArgumentScanner(args, valueLetters: Set("sr")).positionals)) to a new size and drops the data past it")
        case "rmdir":
            ctx.add(.caution, "rmdir removes \(list(args)); it only works on empty directories")
        case "dd":
            let target = args.first(where: { $0.hasPrefix("of=") }).map { String($0.dropFirst(3)) }
            if let target {
                ctx.add(.destructive, "dd writes raw bytes to \(target) and replaces what is there")
            } else {
                ctx.add(.destructive, "dd copies raw bytes and can overwrite disks or files")
            }
        case "mv":
            mv(args, &ctx)
        case "cp", "ditto":
            let scan = ArgumentScanner(args)
            let dest = scan.positionals.last ?? "the destination"
            if scan.positionals.count == 2, scan.positionals[0] == "/dev/null" {
                ctx.add(.destructive, "\(name) /dev/null \(dest) empties \(dest)")
            } else {
                ctx.add(.caution, "\(name) overwrites \(dest) if it already exists")
            }
        case "rsync":
            let scan = ArgumentScanner(args, valueLetters: Set("efT"))
            let options = rsyncOptions(args)
            for program in options.programs {
                let role = program.option == "--rsync-path" ? "the rsync at the other end" : "its remote shell"
                ctx.add(.caution, "rsync \(program.option) runs \(program.value) as \(role)")
                ctx.classifyScript(program.value, depth: depth + 1)
            }
            for file in options.writes {
                ctx.add(.caution, "rsync \(file.option) writes \(file.value), even in a dry run")
            }
            if scan.has("n") || scan.has("--dry-run") {
                let xargsOptions = ctx.appendsWords && !args.contains(where: { sameText($0, "--") })
                if xargsOptions {
                    ctx.add(.caution, "rsync has no --, so words from xargs can act as options")
                } else if options.programs.isEmpty, options.writes.isEmpty {
                    ctx.readOnly("rsync -n")
                }
            } else if scan.longFlags.contains(where: { $0.hasPrefix("--delete") }) || scan.has("--remove-source-files") {
                ctx.add(.destructive, "rsync --delete removes files in the destination that are not in the source")
            } else {
                ctx.add(.caution, "rsync overwrites files in \(scan.positionals.last ?? "the destination")")
            }
        case "chmod", "chown", "chgrp":
            let scan = ArgumentScanner(args)
            if scan.has("R") {
                ctx.add(.destructive, "\(name) -R changes every file under \(scan.positionals.last ?? "the target"), which is hard to undo")
            } else {
                ctx.add(.caution, "\(name) changes ownership or permissions of \(list(Array(scan.positionals.dropFirst())))")
            }
        case "sed", "gsed":
            sed(name, args, &ctx, depth)
        case "awk", "gawk", "nawk", "mawk":
            awk(name, args, &ctx, depth)
        case "tee":
            let files = ArgumentScanner(args).positionals.filter { !RiskContext.ignoredRedirectTargets.contains($0) }
            if files.isEmpty { ctx.readOnly(name) } else { ctx.add(.caution, "tee writes to \(list(files))") }
        case "sort":
            sort(args, &ctx, depth)
        case "uniq":
            let scan = ArgumentScanner(args, valueLetters: Set("fs"))
            if scan.positionals.count >= 2 {
                ctx.add(.caution, "uniq writes its output to \(scan.positionals[1])")
            } else {
                ctx.readOnly(name)
            }
        case "find":
            find(args, &ctx, depth)
        case "head", "tail", "grep", "egrep", "fgrep":
            ctx.readOnly(name)
        case "base64":
            let scan = ArgumentScanner(args, valueLetters: Set("iob"), valueLongs: ["--input", "--output"])
            if let out = scan.shortValues["o"]?.first ?? scan.longValues["--output"]?.first, out != "-" {
                ctx.add(.caution, "base64 -o writes to \(out)")
            } else {
                ctx.readOnly(name)
            }
        case "tar":
            let programs = tarPrograms(args)
            for program in programs {
                let gnuOnly = program.option == "-I" ? " in GNU tar; bsdtar reads file names from it" : ""
                ctx.add(.caution, "tar \(program.option) runs \(program.value)\(gnuOnly)")
                ctx.classifyScript(program.value, depth: depth + 1)
            }
            let modes = tarModes(args)
            if modes.contains("x") {
                ctx.add(.caution, "tar -x extracts files and overwrites any with the same names")
            } else if !modes.isDisjoint(with: ["c", "r", "u"]) {
                ctx.add(.caution, "tar writes an archive")
            } else if modes == ["t"] {
                let xargsOptions = ctx.appendsWords && !args.contains(where: { sameText($0, "--") })
                if xargsOptions {
                    ctx.add(.caution, "tar has no --, so words from xargs can act as options")
                } else if programs.isEmpty {
                    ctx.readOnly(name)
                }
            } else {
                ctx.add(.caution, "windfall can't tell whether tar lists, creates or extracts here")
            }
        case "unzip":
            let scan = ArgumentScanner(args, valueLetters: Set("dx"))
            if scan.has("l") || scan.has("t") || scan.has("v") || scan.has("Z") {
                ctx.readOnly(name)
            } else if scan.has("o") {
                ctx.add(.destructive, "unzip -o overwrites existing files without asking")
            } else {
                ctx.add(.caution, "unzip extracts files into \(scan.shortValues["d"]?.first ?? "the current directory")")
            }
        case "zip":
            ctx.add(.caution, "zip creates or updates an archive")
        case "ln":
            let scan = ArgumentScanner(args)
            ctx.add(.caution, scan.has("f") ? "ln -f replaces \(scan.positionals.last ?? "the target") if it exists" : "ln creates a link")
        case "touch", "mkdir":
            ctx.add(.caution, "\(name) creates or updates \(list(ArgumentScanner(args, valueLetters: Set("mtrdA")).positionals))")
        default:
            return false
        }
        return true
    }

    /// The tar modes in `args`: c, r, t, u or x. Looks at every argument, not just the first,
    /// and ignores letters inside long option names and option values.
    static func tarModes(_ args: [String]) -> Set<Character> {
        let modeLetters: Set<Character> = ["c", "r", "t", "u", "x"]
        let valueLetters: Set<Character> = ["b", "C", "f", "I", "s", "T", "X"]
        let longModes: [String: Character] = [
            "--extract": "x", "--get": "x", "--create": "c", "--append": "r", "--update": "u", "--list": "t",
            "--delete": "u", "--catenate": "r", "--concatenate": "r", "--diff": "t", "--compare": "t",
        ]
        let valueLongs = tarValueLongs
        var modes: Set<Character> = []
        var index = 0
        while index < args.count {
            let word = args[index]
            let isFirst = index == 0
            index += 1
            if word == "--" { break }
            if word.hasPrefix("--") {
                let name = word.split(separator: "=", maxSplits: 1).first.map(String.init) ?? word
                if let mode = longModes[name] {
                    modes.insert(mode)
                } else if name.count >= 5, let match = longModes.first(where: { $0.key.hasPrefix(name) }) {
                    modes.insert(match.value)
                } else if !word.contains("="), valueLongs.contains(name) {
                    index += 1
                }
                continue
            }
            // Old style: the first word is a bundle of letters without a dash.
            guard word.hasPrefix("-") || isFirst, word != "-" else { continue }
            for letter in word.drop(while: { $0 == "-" }) {
                if modeLetters.contains(letter) { modes.insert(letter) }
                if valueLetters.contains(letter) { break }
            }
        }
        return modes
    }

    /// The value an option gives a command, such as the program in `--use-compress-program=./p.sh`.
    struct OptionValue: Sendable, Equatable {
        let option: String
        let value: String
        init(_ option: String, _ value: String) {
            self.option = option
            self.value = value
        }
    }

    /// tar's long options that take the next word as a value when no `=` is given.
    static let tarValueLongs: Set<String> = [
        "--format", "--options", "--file", "--directory", "--exclude", "--include", "--files-from",
        "--exclude-from", "--uname", "--gname", "--uid", "--gid", "--newer", "--newer-mtime",
        "--strip-components", "--block-size", "--to-command",
    ]

    /// Long options whose value is a command tar runs, in any mode. bsdtar has only
    /// --use-compress-program; the rest are GNU tar's, which Homebrew can put on PATH as tar.
    /// --checkpoint-action runs a command only as `exec=COMMAND`.
    static let tarProgramLongs = [
        "--use-compress-program", "--to-command", "--checkpoint-action", "--info-script",
        "--new-volume-script", "--rsh-command", "--rmt-command",
    ]

    /// The commands tar's options name, with the option as tarProgramLongs, `-I` or `-F` spell
    /// it (GNU tar's short forms of --use-compress-program and --info-script; bsdtar's `-I` is
    /// `-T`, which is read as a program too). Reads code points. A long option may be cut to
    /// any prefix, as both tars allow. The first word, when it has no dash, is an old-style
    /// bundle whose value letters take the next words in order.
    static func tarPrograms(_ args: [String]) -> [OptionValue] {
        // Letters that take a value in both tars. bsdtar's -s takes one and GNU tar's doesn't,
        // so it is read as a flag and the letters after it are still checked.
        let valueLetters: Set<Unicode.Scalar> = ["b", "C", "f", "F", "I", "T", "X"]
        let programLetters: Set<Unicode.Scalar> = ["F", "I"]
        var out: [OptionValue] = []
        var index = 0
        if let first = args.first, first.unicodeScalars.first != "-" {
            index = 1
            for letter in first.unicodeScalars where valueLetters.contains(letter) && index < args.count {
                if programLetters.contains(letter) { out.append(OptionValue("-\(Character(letter))", args[index])) }
                index += 1
            }
        }
        while index < args.count {
            let word = args[index]
            index += 1
            let scalars = word.unicodeScalars
            if sameText(word, "--") { break }
            guard scalars.first == "-", scalars.count > 1 else { continue }
            if scalars.dropFirst().first == "-" {
                let (name, attached) = splitLongOption(word)
                if let option = longOption(name, in: tarProgramLongs, except: ["--checkpoint"]) {
                    var value = attached ?? ""
                    if attached == nil, index < args.count {
                        value = args[index]
                        index += 1
                    }
                    if option == "--checkpoint-action" {
                        guard value.unicodeScalars.starts(with: "exec=".unicodeScalars) else { continue }
                        value = String(value.unicodeScalars.dropFirst(5))
                    }
                    out.append(OptionValue(option, value))
                } else if attached == nil, tarValueLongs.contains(where: { sameText($0, name) }) {
                    index += 1
                }
                continue
            }
            var rest = scalars.dropFirst()
            while let letter = rest.first {
                rest = rest.dropFirst()
                guard valueLetters.contains(letter) else { continue }
                var value = String(rest)
                if value.isEmpty, index < args.count {
                    value = args[index]
                    index += 1
                }
                if programLetters.contains(letter) { out.append(OptionValue("-\(Character(letter))", value)) }
                break
            }
        }
        return out
    }

    /// rsync's long options whose value is a program it runs, and those whose value is a file it writes.
    static let rsyncProgramLongs = ["--rsh", "--rsync-path"]
    static let rsyncWriteLongs = ["--log-file", "--write-batch", "--only-write-batch"]

    /// What rsync's options run or write, dry run or not: `-e` and `--rsh` name the remote
    /// shell and `--rsync-path` the rsync at the other end, which openrsync runs on this Mac
    /// even for a copy between local folders; `--log-file` and the batch options write files.
    /// Options count anywhere before `--`, a long one cut to any prefix, as getopt_long reads
    /// them. Every short letter but `e` is read as a flag, so a value cannot hide an `e`.
    static func rsyncOptions(_ args: [String]) -> (programs: [OptionValue], writes: [OptionValue]) {
        var programs: [OptionValue] = []
        var writes: [OptionValue] = []
        var index = 0
        while index < args.count {
            let word = args[index]
            index += 1
            let scalars = word.unicodeScalars
            if sameText(word, "--") { break }
            guard scalars.first == "-", scalars.count > 1 else { continue }
            if scalars.dropFirst().first == "-" {
                let (name, attached) = splitLongOption(word)
                guard let option = longOption(name, in: rsyncProgramLongs + rsyncWriteLongs) else { continue }
                var value = attached ?? ""
                if attached == nil, index < args.count {
                    value = args[index]
                    index += 1
                }
                if rsyncProgramLongs.contains(option) {
                    programs.append(OptionValue(option, value))
                } else {
                    writes.append(OptionValue(option, value))
                }
                continue
            }
            var rest = scalars.dropFirst()
            while let letter = rest.first {
                rest = rest.dropFirst()
                guard letter == "e" else { continue }
                var value = String(rest)
                if value.isEmpty, index < args.count {
                    value = args[index]
                    index += 1
                }
                programs.append(OptionValue("-e", value))
                break
            }
        }
        return (programs, writes)
    }

    /// Splits `--name=value` into `--name` and `value`, or gives `--name` and nil.
    static func splitLongOption(_ word: String) -> (name: String, value: String?) {
        let scalars = word.unicodeScalars
        guard let equals = scalars.firstIndex(of: "=") else { return (word, nil) }
        return (String(scalars[..<equals]), String(scalars[scalars.index(after: equals)...]))
    }

    /// The option in `names` that the long option `name` stands for: one it equals or is the
    /// start of, with at least one letter after the dashes, since getopt_long and bsdtar take
    /// any unambiguous prefix. An ambiguous prefix gives the first match, which only adds
    /// caution, since the program refuses it. A name in `others` that it equals wins.
    static func longOption(_ name: String, in names: [String], except others: [String] = []) -> String? {
        guard name.unicodeScalars.count > 2, !others.contains(where: { sameText($0, name) }) else { return nil }
        return names.first { $0.unicodeScalars.starts(with: name.unicodeScalars) }
    }

    /// Code point equality. `==` on String also treats canonically equivalent text as equal.
    static func sameText(_ a: String, _ b: String) -> Bool {
        a.unicodeScalars.elementsEqual(b.unicodeScalars)
    }

    private static func rm(_ args: [String], _ ctx: inout RiskContext) {
        let scan = ArgumentScanner(args)
        let targets = scan.positionals
        if scan.has("r") || scan.has("R") || scan.has("--recursive") {
            ctx.add(.destructive, "rm -r deletes \(list(targets)) and everything inside, skipping the Trash")
        } else {
            ctx.add(.destructive, "rm deletes \(list(targets)) permanently, skipping the Trash")
        }
        if let broad = targets.first(where: broadTargets.contains) {
            ctx.add(.destructive, "rm targets \(broad), which is a very broad path")
        }
    }

    private static func mv(_ args: [String], _ ctx: inout RiskContext) {
        let scan = ArgumentScanner(args)
        let dest = scan.positionals.last ?? "the destination"
        if scan.has("f") && !scan.has("n") && !scan.has("i") {
            ctx.add(.destructive, "mv -f replaces \(dest) without asking if it already exists")
        } else {
            ctx.add(.caution, "mv moves files and replaces \(dest) if it already exists")
        }
    }

    private static func sort(_ args: [String], _ ctx: inout RiskContext, _ depth: Int) {
        let scan = ArgumentScanner(args, valueLetters: Set("ktoST"))
        var outputs: [String] = scan.shortValues["o"] ?? []
        var programs: [String] = []
        var index = 0
        while index < args.count {
            let word = args[index]
            index += 1
            if sameText(word, "--") { break }
            guard word.unicodeScalars.starts(with: "--".unicodeScalars), word.unicodeScalars.count > 2 else { continue }
            let (name, attached) = splitLongOption(word)
            if longOption(name, in: ["--output"]) != nil {
                let value = attached ?? (index < args.count ? { defer { index += 1 }; return args[index] }() : "")
                outputs.append(value)
            } else if longOption(name, in: ["--compress-program"], except: ["--c", "--ch", "--che", "--chec", "--check"]) != nil {
                let value = attached ?? (index < args.count ? { defer { index += 1 }; return args[index] }() : "")
                programs.append(value)
            }
        }
        for program in programs {
            ctx.add(.caution, "sort --compress-program runs \(program) on temporary files")
            ctx.classifyScript(program, depth: depth + 1)
        }
        if let out = outputs.first {
            ctx.add(.caution, "sort -o writes its output to \(out)")
        } else if programs.isEmpty {
            ctx.readOnly("sort")
        }
    }

    /// Reads BSD sed and GNU sed options, including GNU sed's abbreviated long options.
    struct SedOptions: Sendable {
        var inPlace = false
        var programFile = false
        var expressions: [String] = []
        var positionals: [String] = []
        var sawDoubleDash = false
        var hasLineLengthFlag = false

        var scripts: [String] {
            if !expressions.isEmpty { return expressions }
            guard let first = positionals.first else { return [] }
            // GNU sed's `-l N` takes a number while BSD sed's `-l` is a flag: when `-l` is
            // followed by digits, check the next positional too so GNU sed's script is read.
            if hasLineLengthFlag, !first.isEmpty, first.allSatisfy({ $0.isASCII && $0.isNumber }),
               positionals.count > 1 {
                return [first, positionals[1]]
            }
            return [first]
        }

        init(_ args: [String]) {
            var index = 0
            var done = false
            while index < args.count {
                let word = args[index]
                index += 1
                if done || sameText(word, "-") || word.unicodeScalars.first != "-" {
                    positionals.append(word)
                    continue
                }
                if sameText(word, "--") {
                    sawDoubleDash = true
                    done = true
                    continue
                }
                if word.unicodeScalars.dropFirst().first == "-" {
                    let (name, attached) = splitLongOption(word)
                    if longOption(name, in: ["--in-place"]) != nil {
                        inPlace = true
                    } else if longOption(name, in: ["--file"]) != nil {
                        programFile = true
                        if attached == nil, index < args.count { index += 1 }
                    } else if longOption(name, in: ["--expression"]) != nil {
                        let text = attached ?? (index < args.count ? { defer { index += 1 }; return args[index] }() : "")
                        expressions.append(text)
                    } else if longOption(name, in: ["--line-length"]) != nil {
                        if attached == nil, index < args.count { index += 1 }
                    }
                    continue
                }
                var rest = word.unicodeScalars.dropFirst()
                while let letter = rest.first {
                    rest = rest.dropFirst()
                    switch letter {
                    case "i", "I":
                        inPlace = true
                        if letter == "I", rest.isEmpty, index < args.count { index += 1 }
                        rest = rest[rest.endIndex...]
                    case "f":
                        programFile = true
                        if rest.isEmpty, index < args.count { index += 1 }
                        rest = rest[rest.endIndex...]
                    case "e":
                        let text: String
                        if !rest.isEmpty {
                            text = String(rest)
                        } else if index < args.count {
                            text = args[index]
                            index += 1
                        } else {
                            text = ""
                        }
                        expressions.append(text)
                        rest = rest[rest.endIndex...]
                    case "l":
                        hasLineLengthFlag = true
                    default:
                        break
                    }
                }
            }
        }
    }

    private static func sed(_ name: String, _ args: [String], _ ctx: inout RiskContext, _ depth: Int) {
        let scan = SedOptions(args)
        if scan.inPlace {
            ctx.add(.caution, "\(name) -i edits files in place; the original text is not kept unless you give a backup suffix")
            return
        }
        if scan.programFile {
            ctx.add(.caution, "\(name) -f runs a script file windfall can't inspect")
            return
        }
        let scripts = scan.scripts
        let analyses = scripts.map(SedScript.analyze)
        let effects = analyses.reduce(into: SedScript.Effects()) { $0.formUnion($1.effects) }
        let built = scripts.contains { ctx.isExpanded($0) }
        if built {
            ctx.add(.caution, "the \(name) script is built from a variable, glob or command output, which windfall can't inspect")
        }
        if effects.contains(.runsCommand) {
            if analyses.contains(where: \.runsPatternSpace), let downloader = ctx.pipedFromDownloader {
                ctx.add(.destructive, "\(downloader) output is piped into \(name), which runs whatever the server sends")
            }
            ctx.add(.caution, "the \(name) script runs a shell command")
            for command in analyses.flatMap(\.literalCommands) {
                ctx.classifyScript(command, depth: depth + 1)
            }
        }
        if effects.contains(.writesFile) {
            ctx.add(.caution, "the \(name) script writes to a file with w")
        }
        if effects.contains(.unclear) {
            ctx.add(.caution, "BSD sed and GNU sed read a bracket expression in this \(name) script differently")
        }
        // xargs' words follow the arguments, so without `--` or a positional they can give a
        // missing script, fill a trailing -e, or act as options such as -i or -f.
        let lastTakesWord = args.last.map { $0.hasPrefix("-") && !$0.hasPrefix("--") && $0.hasSuffix("e") } ?? false
        let xargsOptions = ctx.appendsWords && !scan.sawDoubleDash && scan.positionals.isEmpty
        let supplied = scripts.contains { ctx.holdsPlaceholder($0) } || (ctx.appendsWords && (scripts.isEmpty || lastTakesWord))
        if supplied {
            ctx.add(.caution, "the \(name) script takes text from xargs or find, which windfall can't inspect")
        } else if xargsOptions {
            ctx.add(.caution, "\(name) has no -- or file operand yet, so words from xargs can act as options")
        }
        if effects.isEmpty, !built, !supplied, !xargsOptions { ctx.readOnly(name) }
    }

    private static func awk(_ name: String, _ args: [String], _ ctx: inout RiskContext, _ depth: Int) {
        let scan = AwkOptions(args)
        for effect in scan.effects { ctx.add(.caution, "\(name) \(effect)") }
        let xargsOptions = ctx.appendsWords && scan.positionals.isEmpty && !args.contains(where: { sameText($0, "--") })
        // gawk's -e texts, and the word macOS awk runs when it reads the options another
        // way, are each judged as a whole program.
        for text in scan.otherPrograms { awk(name, ["--", text], &ctx, depth) }
        if scan.programFromOptions {
            if xargsOptions {
                ctx.add(.caution, "\(name) has no -- or file operand yet, so words from xargs can act as options")
            }
            return
        }
        let program = scan.positionals.first ?? ""
        let analysis = AwkProgram.analyze(program)
        let effects = analysis.effects
        let built = ctx.isExpanded(program)
        if built {
            ctx.add(.caution, "the \(name) program is built from a variable, glob or command output, which windfall can't inspect")
        }
        let runs = awkProgramRunsCommands(program)
        let writes = effects.contains(.writesFile)
            || program.range(of: #"print[f]?[^;}]*>\s*""#, options: .regularExpression) != nil
        if runs {
            ctx.add(.caution, "the \(name) program runs shell commands")
            var commands = analysis.literalCommands
            for extra in awkCommandStrings(program) where !commands.contains(extra) { commands.append(extra) }
            for command in commands {
                ctx.classifyScript(command, depth: depth + 1)
            }
        }
        if effects.contains(.runsComputedCommand) {
            if let downloader = ctx.pipedFromDownloader {
                ctx.add(.destructive, "\(downloader) output is piped into \(name), which runs whatever the server sends")
            }
            ctx.add(.caution, "the \(name) program runs a command built from its input or a variable, which windfall can't check")
        }
        if writes {
            ctx.add(.caution, "the \(name) program writes to a file")
        }
        if effects.contains(.writesComputedFile) {
            ctx.add(.caution, "the \(name) program writes to a file named by its input or a variable")
        }
        if effects.contains(.usesDirective) {
            ctx.add(.caution, "the \(name) program uses @, which can load or call code windfall can't check")
        }
        if effects.contains(.unclear) {
            ctx.add(.caution, "awk and gawk end a regex in this \(name) program at different places, so windfall can't check what it runs")
        }
        let supplied = ctx.holdsPlaceholder(program) || (ctx.appendsWords && scan.positionals.isEmpty)
        if supplied {
            ctx.add(.caution, "the \(name) program takes text from xargs or find, which windfall can't inspect")
        }
        if !runs, !writes, !built, !supplied, !xargsOptions, effects.isEmpty { ctx.readOnly(name) }
    }

    /// True when an awk program runs shell commands, as `AwkProgram` reads it. The plain
    /// text checks for `system(`, `| getline` and `| "..."` stay as a floor under the
    /// reader: they also fire inside strings, but nothing they rated caution becomes safe.
    /// `PipedInputRepairer` uses the same test.
    static func awkProgramRunsCommands(_ program: String) -> Bool {
        !AwkProgram.effects(of: program).isDisjoint(with: .runs)
            || program.contains("system(") || program.range(of: #"\|\s*getline"#, options: .regularExpression) != nil
            || program.range(of: #"\|\s*""#, options: .regularExpression) != nil
    }

    /// String literals an awk program runs as commands: `system("...")`, `"..." | getline`
    /// and `print | "..."`, with blanks before the parenthesis, a parenthesised literal and
    /// gawk's `|&` too. Commands that are not one literal are left to `AwkProgram`.
    static func awkCommandStrings(_ program: String) -> [String] {
        let literal = #""((?:[^"\\]|\\.)*)""#
        let patterns = [#"system\s*\(\s*\(?\s*"# + literal, literal + #"\s*\)?\s*\|&?\s*getline"#, #"\|&?\s*\(?\s*"# + literal]
        var out: [String] = []
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(program.startIndex..., in: program)
            for match in regex.matches(in: program, range: range) {
                guard let body = Range(match.range(at: 1), in: program) else { continue }
                out.append(program[body].replacingOccurrences(of: "\\\"", with: "\""))
            }
        }
        return out
    }

    private static func find(_ args: [String], _ ctx: inout RiskContext, _ depth: Int) {
        var index = 0
        var changed = false
        while index < args.count {
            let word = args[index]
            index += 1
            switch word {
            case "-delete":
                ctx.add(.destructive, "find -delete deletes every file that matches")
                changed = true
            case "-exec", "-execdir", "-ok", "-okdir":
                var inner: [String] = []
                while index < args.count, args[index] != ";", args[index] != "+" {
                    inner.append(args[index])
                    index += 1
                }
                index += 1
                guard !inner.isEmpty else { continue }
                let invocation = CommandUnwrapper.unwrap(inner)
                let level = ctx.measure { context in
                    let outer = context.placeholders
                    context.placeholders.insert("{}")
                    context.classifyInvocation(invocation, depth: depth + 1)
                    context.placeholders = outer
                }
                if let level, level > .safe {
                    ctx.add(level, "find \(word) runs \(invocation.name ?? inner[0]) on every match")
                    changed = true
                }
            case "-fprint", "-fprint0", "-fls", "-fprintf":
                let target = index < args.count ? args[index] : "a file"
                ctx.add(.caution, "find \(word) writes to \(target)")
                changed = true
            default:
                break
            }
        }
        if !changed { ctx.readOnly("find") }
    }

    /// Short, readable list of targets for reasons.
    static func list(_ items: [String]) -> String {
        guard !items.isEmpty else { return "the given files" }
        if items.count <= 3 { return items.joined(separator: " ") }
        return items.prefix(3).joined(separator: " ") + " and \(items.count - 3) more"
    }
}
