/// The shape of a command with names, numbers and paths taken out.
///
/// Two commands share a template when they run the same simple commands in
/// the same order, joined the same way, and each simple command has the same
/// name, subcommand, set of options and command substitutions. Normalization:
/// - the command word is reduced to its base name (`/usr/bin/find` is `find`);
/// - `sudo`, `env`, `command`, `nohup`, `exec`, `time`, `nice`, `noglob`,
///   `nocorrect`, `builtin` and leading `NAME=value` words are dropped;
/// - tools with subcommands keep them (`git stash pop`, `diskutil apfs list`),
///   and options before the subcommand (`git -C dir`) are dropped;
/// - short option clusters are split into letters (`-lhS` is `-l -h -S`),
///   stopping at a letter that takes a value (`sort -k2,2nr` is `-k`);
///   single-dash long options (`find -name`, `top -stats`) and signal names
///   (`kill -HUP`) stay whole; long options are cut at `=`;
/// - option values, operands, redirections, here-documents and comments are ignored;
/// - `|` joins with "|"; `;`, `&&`, `||`, `&` and newlines all join with ";";
///   `find -exec CMD` and `xargs CMD` start a new simple command joined with "+";
/// - the templates of `$(...)`, backtick and `<(...)` bodies are kept.
///
/// The looser ``commandKey`` keeps only the command names and joiners.
public struct CommandTemplate: Sendable, Hashable, Codable, CustomStringConvertible {
    /// One simple command in the template.
    public struct Segment: Sendable, Hashable, Codable {
        /// "" for the first segment, then "|", ";" or "+".
        public var joiner: String
        /// Base name plus any subcommand, e.g. "git log" or "du".
        public var name: String
        /// Sorted, without duplicates.
        public var flags: [String]
        /// Template keys of command substitutions in this command.
        public var substitutions: [String]

        public init(joiner: String, name: String, flags: [String], substitutions: [String] = []) {
            self.joiner = joiner
            self.name = name
            self.flags = flags
            self.substitutions = substitutions
        }

        var text: String {
            ([name] + flags + substitutions.map { "$(\($0))" }).joined(separator: " ")
        }
    }

    public var segments: [Segment]

    public init(_ command: String) {
        segments = Self.segments(from: command, depth: 0)
    }

    /// The template as one string. Equal keys mean equal templates.
    public var key: String {
        segments.map { ($0.joiner.isEmpty ? "" : " \($0.joiner) ") + $0.text }.joined()
    }

    /// Command names and joiners only, e.g. "du | sort | head".
    public var commandKey: String {
        segments.map { ($0.joiner.isEmpty ? "" : " \($0.joiner) ") + $0.name }.joined()
    }

    public var description: String { key }

    static func segments(from text: String, depth: Int) -> [Segment] {
        guard depth < 4 else { return [] }
        let list = ShellWords.split(text)
        var out: [Segment] = []
        for (index, command) in list.commands.enumerated() {
            var parts = segments(words: command.words, joiner: list.joiners[index], depth: depth)
            guard !parts.isEmpty else { continue }
            if !out.isEmpty, parts[0].joiner.isEmpty { parts[0].joiner = ";" }
            if out.isEmpty { parts[0].joiner = "" }
            parts[0].substitutions = command.substitutions
                .map { CommandTemplate.segments(from: $0, depth: depth + 1) }
                .map { CommandTemplate(segments: $0).key }
                .filter { !$0.isEmpty }
            out += parts
        }
        return out
    }

    private init(segments: [Segment]) {
        self.segments = segments
    }

    static func segments(words: [String], joiner: String, depth: Int) -> [Segment] {
        var rest = ArraySlice(words)
        unwrap: while let first = rest.first {
            if isAssignment(first) {
                rest = rest.dropFirst()
                continue
            }
            switch first {
            case "if", "then", "else", "elif", "while", "until", "do", "done", "fi", "esac", "!", "{", "}", "coproc":
                rest = rest.dropFirst()
            case "for", "foreach", "select", "repeat", "case":
                return [Segment(joiner: joiner, name: first == "foreach" ? "for" : first, flags: [])]
            case "function":
                return []
            default:
                guard let valueLetters = TemplateRules.wrappers[first] else { break unwrap }
                if first == "command", let next = rest.dropFirst().first, next == "-v" || next == "-V" { break unwrap }
                rest = dropWrapperOptions(rest.dropFirst(), valueLetters: valueLetters, isEnv: first == "env")
            }
        }
        guard let first = rest.first else { return [] }
        let name = baseName(first)
        var args = Array(rest.dropFirst())
        var display = name
        if TemplateRules.subcommandTools.contains(name) {
            let (verbs, remaining) = subcommands(of: name, args)
            display = ([name] + verbs).joined(separator: " ")
            args = remaining
        }
        switch name {
        case "find": return findSegments(args, joiner: joiner, depth: depth)
        case "xargs": return xargsSegments(args, joiner: joiner, depth: depth)
        default: return [Segment(joiner: joiner, name: display, flags: flags(of: name, args))]
        }
    }

    /// The option set of one command, normalized as described on the type.
    static func flags(of name: String, _ args: [String]) -> [String] {
        var flags: Set<String> = []
        var index = 0
        while index < args.count {
            let arg = args[index]
            index += 1
            if arg == "--" { break }
            if arg == "-" { continue }
            if arg.hasPrefix("--") {
                flags.insert(String(arg.prefix(while: { $0 != "=" })))
            } else if arg.hasPrefix("-"), arg.count > 1 {
                let body = arg.dropFirst()
                if body.allSatisfy(\.isNumber) || TemplateRules.singleDashLong.contains(name) {
                    flags.insert(String(arg.prefix(while: { $0 != "=" })))
                } else if TemplateRules.signalTools.contains(name), body.count > 1,
                          body.allSatisfy({ $0.isUppercase || $0.isNumber }) {
                    flags.insert(arg)
                } else {
                    let cluster = shortCluster(body, valueLetters: TemplateRules.valueLetters[name] ?? [])
                    flags.formUnion(cluster.flags)
                    if cluster.valueIsNextWord { index += 1 }
                }
            } else if arg.hasPrefix("+"), arg.count > 1, TemplateRules.plusOptions.contains(name) {
                flags.insert(arg)
            }
        }
        return flags.sorted()
    }

    /// Splits `-abc` into letters, stopping after a letter that takes a value
    /// or at the first character that is not a letter.
    static func shortCluster(_ body: Substring, valueLetters: Set<Character>) -> (flags: [String], valueIsNextWord: Bool) {
        var flags: [String] = []
        for (offset, letter) in body.enumerated() {
            guard letter.isLetter else { break }
            flags.append("-\(letter)")
            if valueLetters.contains(letter) {
                return (flags, offset == body.count - 1)
            }
        }
        return (flags, false)
    }
}
