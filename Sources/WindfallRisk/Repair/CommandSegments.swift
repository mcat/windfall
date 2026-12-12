// The commands inside one simple command that a rewrite can target: the
// command left after wrappers such as sudo or xargs, and each command that
// find -exec runs. Each carries where its words start, so an edit to it maps
// back to the simple command's words.

/// One command inside a simple command's words.
struct CommandSegment: Sendable, Hashable {
    /// Index of `argv[0]` in the simple command's `argv`.
    var offset: Int
    var argv: [String]
    /// True when the command can get more operands than it shows: under xargs,
    /// or in `find -exec ... +`.
    var getsMoreOperands: Bool
}

enum CommandSegments {
    static let execPrimaries: Set<String> = ["-exec", "-execdir", "-ok", "-okdir"]

    /// The segments of a simple command, outermost first. Empty for a
    /// non-command segment such as a loop header.
    static func of(_ command: SimpleCommand) -> [CommandSegment] {
        guard let effective = CommandWords.effective(command), !effective.isEmpty else { return [] }
        return segments(effective, offset: command.argv.count - effective.count, inheritsMoreOperands: false)
    }

    private static func segments(_ words: [String], offset: Int, inheritsMoreOperands: Bool) -> [CommandSegment] {
        let invocation = CommandUnwrapper.unwrap(words)
        let argv = invocation.argv
        // Wrappers are stripped from the front, so the command is a suffix of the words.
        // env -S and a bare xargs build new words; those are skipped.
        guard !argv.isEmpty, argv.count <= words.count, Array(words.suffix(argv.count)) == argv else { return [] }
        let start = offset + words.count - argv.count
        var out = [CommandSegment(offset: start, argv: argv,
                                  getsMoreOperands: inheritsMoreOperands || invocation.takesArgumentsFromStdin)]
        guard invocation.name == "find" else { return out }
        var index = 1
        while index < argv.count {
            let word = argv[index]
            index += 1
            guard execPrimaries.contains(word) else { continue }
            let innerStart = index
            while index < argv.count, argv[index] != ";", argv[index] != "+" { index += 1 }
            let batches = index < argv.count && argv[index] == "+"
            let inner = Array(argv[innerStart..<index])
            if !inner.isEmpty {
                out += segments(inner, offset: start + innerStart, inheritsMoreOperands: batches)
            }
        }
        return out
    }
}
