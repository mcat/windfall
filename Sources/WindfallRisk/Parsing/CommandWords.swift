// Turns a simple command's words into the words that actually run:
// shell keywords are stripped and segments that are not commands are dropped.

enum CommandWords {
    /// Reserved words that can precede a command in the same segment.
    static let leadingKeywords: Set<String> = [
        "if", "then", "else", "elif", "do", "while", "until", "!", "{", "}", "fi", "done", "esac", "repeat",
        "always", "end",
    ]

    /// Segments starting with these words are loop headers or definitions, not commands.
    static let nonCommandStarters: Set<String> = ["for", "foreach", "select", "case", "function", "in"]

    /// Returns the command words with leading keywords removed, or nil for a non-command segment.
    /// The result is empty for a bare redirection such as `> file`.
    static func effective(_ command: SimpleCommand) -> [String]? {
        var words = command.argv[...]
        if let first = words.first, nonCommandStarters.contains(first) { return nil }
        while let first = words.first, leadingKeywords.contains(first) {
            words = words.dropFirst()
            if let next = words.first, nonCommandStarters.contains(next) { return nil }
        }
        // `repeat 3 cmd` takes a count.
        if command.argv.first == "repeat", let first = words.first, first.allSatisfy(\.isNumber) {
            words = words.dropFirst()
        }
        return Array(words)
    }

    /// True when the segment started with a keyword such as `}` or `done`, so a redirection on it
    /// applies to a whole group rather than to an empty command.
    static func startsWithKeyword(_ command: SimpleCommand) -> Bool {
        guard let first = command.argv.first else { return false }
        return leadingKeywords.contains(first)
    }

    /// The last path component of a command word: `/bin/rm` becomes `rm`.
    static func baseName(_ word: String) -> String {
        guard let slash = word.lastIndex(of: "/") else { return word }
        return String(word[word.index(after: slash)...])
    }
}
