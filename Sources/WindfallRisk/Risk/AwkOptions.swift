// How gawk and macOS awk read awk's options, for the awk rule.

/// awk's options read two ways, since the text doesn't say which awk runs and Homebrew's gawk
/// can be `awk` too. gawk bundles short options, reads `-W name` as `--name` and takes a long
/// option cut to any unambiguous prefix. macOS awk (version 20200816) knows only `-f`, `-F`,
/// `-v` and `--version`: it skips any other option word whole and runs the next word as its
/// program, so `awk -nv '<program>'` runs what gawk would take as a `-v` value. Both stop at
/// `--` or at the first word that is not an option. Words are read one code point at a time,
/// as both programs read bytes.
struct AwkOptions: Sendable, Equatable {
    /// What the options do that the program text doesn't show, from either reading, such as
    /// "-f runs a program file windfall can't inspect".
    private(set) var effects: [String] = []
    /// gawk's words after its options. The first is the program unless `programFromOptions`.
    private(set) var positionals: [String] = []
    /// True when gawk takes its program from -f, -E or -e, so every positional is a data file.
    private(set) var programFromOptions = false
    /// Other texts an awk runs as its program: gawk's -e texts, and macOS awk's program
    /// word when it is not gawk's.
    private(set) var otherPrograms: [String] = []

    init(_ args: [String]) {
        let sources = readAsGawk(args)
        let macOSProgram = readAsMacOSAwk(args)
        let gawkProgram = programFromOptions ? nil : positionals.first
        for text in sources + [macOSProgram].compactMap({ $0 }) where text != gawkProgram {
            if !otherPrograms.contains(text) { otherPrograms.append(text) }
        }
    }

    private enum Argument { case required, optional }

    private enum Effect {
        case programFile, source, include, load, debugger
        case writes(String)
    }

    /// gawk's long options that take an argument, with what each does that the program text
    /// doesn't show. The flags are listed apart, for prefix matching.
    private static let gawkValueOptions: [(name: String, argument: Argument, effect: Effect?)] = [
        ("assign", .required, nil),
        ("debug", .optional, .debugger),
        ("dump-variables", .optional, .writes("its variables")),
        ("exec", .required, .programFile),
        ("field-separator", .required, nil),
        ("file", .required, .programFile),
        ("include", .required, .include),
        ("lint", .optional, nil),
        ("load", .required, .load),
        ("pretty-print", .optional, .writes("the program")),
        ("profile", .optional, .writes("a profile")),
        ("source", .required, .source),
    ]
    private static let gawkFlags = [
        "bignum", "characters-as-bytes", "copyright", "csv", "gen-pot", "help", "lint-old", "no-optimize",
        "non-decimal-data", "optimize", "posix", "re-interval", "sandbox", "trace", "traditional", "usage",
        "use-lc-numeric", "version",
    ]
    /// The short letters of the options above. Any other letter is read as a flag.
    private static let gawkLetters: [(letter: Unicode.Scalar, name: String)] = [
        ("D", "debug"), ("E", "exec"), ("F", "field-separator"), ("L", "lint"), ("d", "dump-variables"),
        ("e", "source"), ("f", "file"), ("i", "include"), ("l", "load"), ("o", "pretty-print"),
        ("p", "profile"), ("v", "assign"),
    ]

    /// The option a long name stands for: itself, or one it is the start of. When the prefix
    /// could mean several, one with an effect wins; gawk refuses an ambiguous prefix, so this
    /// only adds caution, and macOS awk's reading of the words still counts.
    private static func gawkOption(named name: String) -> (name: String, argument: Argument, effect: Effect?)? {
        guard !name.isEmpty else { return nil }
        if let exact = gawkValueOptions.first(where: { same($0.name, name) }) { return exact }
        if gawkFlags.contains(where: { same($0, name) }) { return nil }
        let matches = gawkValueOptions.filter { $0.name.unicodeScalars.starts(with: name.unicodeScalars) }
        let flagMatches = gawkFlags.filter { $0.unicodeScalars.starts(with: name.unicodeScalars) }
        if let risky = matches.first(where: { $0.effect != nil }) { return risky }
        return matches.count == 1 && flagMatches.isEmpty ? matches[0] : nil
    }

    /// Reads `args` as gawk's getopt does and returns the -e texts. Sets `positionals`,
    /// `programFromOptions` and gawk's effects.
    private mutating func readAsGawk(_ args: [String]) -> [String] {
        var sources: [String] = []
        var index = 0
        var done = false
        /// Takes an option's value: the attached text, or the next word when it needs one.
        func value(_ attached: String, _ argument: Argument) -> String {
            guard attached.isEmpty, argument == .required, index < args.count else { return attached }
            index += 1
            return args[index - 1]
        }
        func apply(_ option: (name: String, argument: Argument, effect: Effect?), shown: String, _ text: String) {
            switch option.effect {
            case .programFile:
                note("\(shown) runs a program file windfall can't inspect")
                programFromOptions = true
            case .source:
                sources.append(text)
                programFromOptions = true
            case .include: note("\(shown) loads awk code from a file windfall can't inspect")
            case .load: note("\(shown) loads a compiled extension, which can run any code")
            case .debugger: note("\(shown) starts gawk's debugger, which can run any awk code")
            case .writes(let what): note("\(shown) writes \(what) to a file")
            case nil: break
            }
            // -E ends option processing: the words after it go to the program.
            if option.name == "exec" { done = true }
        }
        /// `--name`, `--name=value`, or the text after `-W`.
        func long(_ spec: String) {
            let scalars = spec.unicodeScalars
            let equals = scalars.firstIndex(of: "=")
            let name = String(scalars[..<(equals ?? scalars.endIndex)])
            let attached = equals.map { String(scalars[scalars.index(after: $0)...]) }
            guard let option = Self.gawkOption(named: name) else { return }
            apply(option, shown: "--\(option.name)", attached ?? value("", option.argument))
        }
        while !done, index < args.count {
            let word = args[index]
            let scalars = Array(word.unicodeScalars)
            guard scalars.count > 1, scalars[0] == "-" else { break }
            index += 1
            if Self.same(word, "--") { break }
            if scalars[1] == "-" {
                long(String(String.UnicodeScalarView(scalars.dropFirst(2))))
                continue
            }
            var at = 1
            while at < scalars.count {
                let letter = scalars[at]
                at += 1
                let rest = String(String.UnicodeScalarView(scalars[at...]))
                if letter == "W" {
                    long(value(rest, .required))
                    break
                }
                guard let short = Self.gawkLetters.first(where: { $0.letter == letter }),
                      let option = Self.gawkValueOptions.first(where: { $0.name == short.name }) else { continue }
                apply(option, shown: "-\(Character(letter))", value(rest, option.argument))
                break
            }
        }
        positionals = Array(args[index...])
        return sources
    }

    /// Reads `args` as macOS awk's main.c does, which looks only at the second character of
    /// each option word. Returns the word it runs as its program, or nil when -f names a file,
    /// `--version` makes it stop, or no word is left. Adds its -f effect.
    private mutating func readAsMacOSAwk(_ args: [String]) -> String? {
        var index = 0
        var programFile = false
        while index < args.count {
            let word = args[index]
            let scalars = Array(word.unicodeScalars)
            guard scalars.count > 1, scalars[0] == "-" else { break }
            index += 1
            if Self.same(word, "-version") || Self.same(word, "--version") { return nil }
            if Self.same(word, "--") { break }
            guard ["f", "F", "v"].contains(scalars[1]) else { continue }
            if scalars.count == 2 { index += 1 }
            if scalars[1] == "f" {
                note("-f runs a program file windfall can't inspect")
                programFile = true
            }
        }
        return programFile || index >= args.count ? nil : args[index]
    }

    private mutating func note(_ effect: String) {
        if !effects.contains(effect) { effects.append(effect) }
    }

    /// Code point equality; `==` on String also treats canonically equivalent text as equal.
    private static func same(_ a: String, _ b: String) -> Bool {
        a.unicodeScalars.elementsEqual(b.unicodeScalars)
    }
}
