// Strips precommand wrappers (sudo, env, xargs, nohup and friends) to find
// the command that actually runs.

/// The command left after removing wrappers.
struct Invocation: Sendable, Hashable {
    /// The real command and its arguments. Empty for `sudo -s` and similar.
    var argv: [String]
    /// Wrapper names in the order they appeared, e.g. `["sudo", "xargs"]`.
    var wrappers: [String] = []
    /// True when sudo, doas or similar raised privileges.
    var privileged: Bool = false
    /// True when xargs appends words read from stdin.
    var takesArgumentsFromStdin: Bool = false
    /// Texts xargs replaces with words it reads, from -I, -J, -i or --replace.
    var placeholders: Set<String> = []
    /// `NAME=value` words given to env, which the walker checks like prefix assignments.
    var assignments: [String] = []
    /// Reasons a wrapper itself changes something, e.g. script writing a transcript file.
    var wrapperCautions: [String] = []

    var name: String? { argv.first.map(CommandWords.baseName) }
}

enum CommandUnwrapper {
    static let wrapperNames: Set<String> = [
        "sudo", "doas", "env", "nohup", "time", "command", "exec", "builtin", "noglob", "nocorrect",
        "nice", "timeout", "gtimeout", "caffeinate", "xargs", "-", "arch", "xcrun", "stdbuf", "script", "coproc",
    ]

    /// Removes wrappers from the front of `argv`, repeatedly.
    static func unwrap(_ argv: [String]) -> Invocation {
        var result = Invocation(argv: argv)
        var words = argv
        var guardCount = 0
        while let first = words.first, wrapperNames.contains(CommandWords.baseName(first)), guardCount < 16 {
            guardCount += 1
            let name = CommandWords.baseName(first)
            guard let rest = strip(name, words, &result) else { break }
            result.wrappers.append(name)
            words = rest
        }
        result.argv = words
        return result
    }

    /// Returns the words after wrapper `name`, or nil when the wrapper is itself the command
    /// (for example `env` with nothing after it, or `command -v git`).
    private static func strip(_ name: String, _ words: [String], _ result: inout Invocation) -> [String]? {
        switch name {
        case "sudo":
            result.privileged = true
            let start = firstNonOption(words, from: 1, valueLetters: Set("ugpCrtUDRT"),
                                       valueLongs: ["--user", "--group", "--prompt", "--close-from", "--role",
                                                    "--type", "--other-user", "--chdir", "--chroot",
                                                    "--command-timeout", "--host"])
            return Array(words[start...])
        case "doas":
            result.privileged = true
            let start = firstNonOption(words, from: 1, valueLetters: Set("uC"))
            return Array(words[start...])
        case "env":
            return stripEnv(words, &result)
        case "arch":
            var index = 1
            while index < words.count, words[index].hasPrefix("-") {
                index += ["-arch", "-d", "-e"].contains(words[index]) ? 2 : 1
            }
            return index < words.count ? Array(words[index...]) : nil
        case "xcrun":
            var index = 1
            while index < words.count, words[index].hasPrefix("-") {
                let word = words[index]
                if ["-f", "--find", "-h", "--help", "--version"].contains(word) || word.hasPrefix("--show-") { return nil }
                index += ["--sdk", "-sdk", "--toolchain", "-toolchain"].contains(word) ? 2 : 1
            }
            return index < words.count ? Array(words[index...]) : nil
        case "stdbuf":
            var index = 1
            while index < words.count, words[index].hasPrefix("-") {
                index += ["-i", "-o", "-e"].contains(words[index]) ? 2 : 1
            }
            return index < words.count ? Array(words[index...]) : nil
        case "script":
            let start = firstNonOption(words, from: 1, valueLetters: Set("tTF"))
            guard start < words.count else { return nil }
            let file = words[start]
            if file != "/dev/null" {
                result.wrapperCautions.append("script writes a transcript to \(file)")
            }
            return start + 1 < words.count ? Array(words[(start + 1)...]) : nil
        case "xargs":
            result.takesArgumentsFromStdin = true
            let start = firstNonOption(words, from: 1, valueLetters: Set("EIJLnPRSsd"),
                                       valueLongs: ["--max-args", "--max-procs", "--replace", "--delimiter"])
            let rest = Array(words[start...])
            let scan = ArgumentScanner(words[1..<start], valueLetters: Set("EIJLnPRSsd"), valueLongs: ["--replace"])
            for letter: Character in ["I", "J"] { result.placeholders.formUnion(scan.shortValues[letter] ?? []) }
            result.placeholders.formUnion(scan.longValues["--replace"] ?? [])
            if scan.has("i") || scan.has("--replace") { result.placeholders.insert("{}") }
            return rest.isEmpty ? ["echo"] : rest
        case "command":
            let scan = ArgumentScanner(words.dropFirst(), stopAtFirstPositional: true)
            if scan.has("v") || scan.has("V") { return nil }
            let start = firstNonOption(words, from: 1)
            return start < words.count ? Array(words[start...]) : nil
        case "exec":
            let start = firstNonOption(words, from: 1, valueLetters: ["a"])
            return start < words.count ? Array(words[start...]) : nil
        case "time":
            let start = firstNonOption(words, from: 1)
            return start < words.count ? Array(words[start...]) : nil
        case "nice":
            let start = firstNonOption(words, from: 1, valueLetters: ["n"])
            return start < words.count ? Array(words[start...]) : nil
        case "timeout", "gtimeout":
            let start = firstNonOption(words, from: 1, valueLetters: Set("ks"),
                                       valueLongs: ["--signal", "--kill-after"])
            // The first non-option is the duration.
            return start + 1 < words.count ? Array(words[(start + 1)...]) : nil
        case "caffeinate":
            let start = firstNonOption(words, from: 1, valueLetters: Set("tw"))
            return start < words.count ? Array(words[start...]) : nil
        default:
            // nohup, builtin, noglob, nocorrect, "-"
            return words.count > 1 ? Array(words.dropFirst()) : nil
        }
    }

    private static func stripEnv(_ words: [String], _ result: inout Invocation) -> [String]? {
        var index = 1
        var split: [String] = []
        while index < words.count {
            let word = words[index]
            if word == "--" { index += 1; break }
            if word == "-" || word == "-i" || word == "-0" || word == "-v" { index += 1; continue }
            if word.hasPrefix("-S") || word == "--split-string" || word.hasPrefix("--split-string=") {
                let value: String
                if word.hasPrefix("--split-string=") {
                    value = String(word.dropFirst("--split-string=".count))
                    index += 1
                } else if word.count > 2, word.hasPrefix("-S") {
                    value = String(word.dropFirst(2))
                    index += 1
                } else {
                    value = index + 1 < words.count ? words[index + 1] : ""
                    index += 2
                }
                split += ShellLexer.lex(value).tokens.compactMap {
                    if case .word(let w) = $0 { return w.text } else { return nil }
                }
                continue
            }
            if word == "-u" || word == "-P" || word == "-C" { index += 2; continue }
            if word.hasPrefix("-") { index += 1; continue }
            if ShellParser.isAssignment(word) {
                result.assignments.append(word)
                index += 1
                continue
            }
            break
        }
        let rest = split + Array(words[min(index, words.count)...])
        return rest.isEmpty ? nil : rest
    }
}
