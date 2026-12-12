/// The base commands of a shell command, as the eval's `command-disjoint`
/// slice and failure causes use them.
///
/// A base command is the command word of each simple command, with
/// wrappers such as `sudo`, `env`, `time`, `nice` and `xargs` removed.
/// Tools with subcommands keep the first one (`git log`, `diskutil list`),
/// and `networksetup`, `scutil` and `systemsetup` keep their first option
/// (`networksetup -setairportpower`). Commands inside `$(...)`, backticks
/// and `<(...)` count too. Glue commands (``glue``) count only when nothing
/// else is left.
public enum BaseCommands {
    /// Commands that only filter or format the output of the real command.
    public static let glue: Set<String> = [
        "grep", "egrep", "fgrep", "sort", "uniq", "head", "tail", "awk", "sed", "cut", "wc", "echo", "printf", "tr",
        "tee", "column", "less", "more", "cat", "test", "[", "true", "false", "xargs", "for", "case", "select", "repeat",
    ]

    /// Tools whose first option names the action.
    static let optionSubcommands: Set<String> = ["networksetup", "scutil", "systemsetup"]

    public static func of(_ command: String) -> Set<String> {
        var names: [String] = []
        collect(command, depth: 0, into: &names)
        let main = names.filter { !glue.contains(String($0.split(separator: " ").first ?? "")) }
        return Set(main.isEmpty ? names : main)
    }

    static func collect(_ text: String, depth: Int, into names: inout [String]) {
        guard depth < 4 else { return }
        let list = ShellWords.split(text)
        for (index, command) in list.commands.enumerated() {
            for segment in CommandTemplate.segments(words: command.words, joiner: list.joiners[index], depth: depth) {
                names.append(name(of: segment))
            }
            for body in command.substitutions {
                collect(body, depth: depth + 1, into: &names)
            }
        }
    }

    static func name(of segment: CommandTemplate.Segment) -> String {
        let words = segment.name.split(separator: " ").map(String.init)
        guard let tool = words.first else { return segment.name }
        if words.count > 1 { return words.prefix(2).joined(separator: " ") }
        if optionSubcommands.contains(tool), let first = segment.flags.first(where: { $0.hasPrefix("-") }) {
            return tool + " " + first
        }
        return tool
    }
}
