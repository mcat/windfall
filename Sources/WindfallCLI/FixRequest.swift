import WindfallApp
import WindfallKit

/// The pieces of `--fix` that need no model: what the model is asked, which
/// output it sees, and the one-line note that says what changed.
enum FixRequest {
    /// The request the agent gets for a failed command.
    static func request(command: String, status: Int32) -> String {
        "fix this command, which failed with exit \(status): \(command)"
    }

    /// Why an exit status is nothing to fix, or nil when it is a failure.
    /// Ctrl-C, a closed pipe and a stopped job (Ctrl-Z) end a command
    /// without anything going wrong. The zsh hint skips the same statuses.
    static func notAFailure(_ status: Int32) -> String? {
        switch status {
        case 0: "your last command worked, so there is nothing to fix"
        case 130: "your last command was interrupted, so there is nothing to fix"
        case 141: "your last command stopped at a closed pipe, which is not a failure"
        case 145...150: "your last command is stopped, not failed. fg resumes it"
        default: nil
        }
    }

    /// The failed command's output as context: a few first lines and the last
    /// lines, where errors usually are. Nil when there is none.
    static func excerpt(_ output: String?) -> String? {
        guard let output else { return nil }
        return StdinExcerpt.make(output, head: 5, tail: 40, maxBytes: 4096)
    }

    /// True when the proposal is the failed command again: the same words
    /// once the shell has removed their quotes. `grep 'TODO' scr` is no fix
    /// for `grep TODO scr`, but `cat 'my notes.txt'` is one for
    /// `cat my notes.txt`, since the quotes make one word of two.
    static func isSame(_ fixed: String, as failed: String) -> Bool {
        if let a = RerunAllowlist.words(fixed), let b = RerunAllowlist.words(failed) { return a == b }
        // A quote left open: compare the text, with spacing collapsed.
        return words(fixed) == words(failed)
    }

    /// The note for the widget, e.g. "fix for exit 1: pussh → push", with the
    /// risk when it is not safe, and control characters shown (`TerminalText`).
    /// Cut to `width` (0 leaves it whole).
    static func note(failed: String, status: Int32, result: AgentResult, width: Int) -> String {
        var line = "fix for exit \(status): " + CommandDiff.summary(from: failed, to: result.proposal.command)
        if result.risk.level != .safe {
            line += ". " + result.risk.level.rawValue
            if !result.risk.reasons.isEmpty { line += ": " + result.risk.reasons.joined(separator: "; ") }
        }
        var lines = [TerminalSize.fit(TerminalText.visible(line), width: width - 1)]
        // Lint problems in the fix stay visible, as in every widget note.
        lines.append(contentsOf: result.issues.map { TerminalSize.fit(TerminalText.visible("\($0.severity.rawValue): \($0.message)"), width: width - 1) })
        return lines.joined(separator: "\n")
    }

    static func words(_ command: String) -> [Substring] {
        command.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" })
    }

    /// A word without its quote characters, for lining up the words of two
    /// commands in a diff: `'TODO'`, `"TODO"` and `TODO` match.
    static func unquoted(_ word: Substring) -> Substring {
        Substring(word.filter { $0 != "'" && $0 != "\"" })
    }
}

/// Says in a few words how one command line differs from another, word by word.
enum CommandDiff {
    /// Commands longer than this many words are summarized as a whole.
    static let maxWords = 60

    /// For example "pussh → push", "added -p", "dropped --color" or, when
    /// little of the old one is left, "new command, was lsx -l".
    static func summary(from old: String, to new: String) -> String {
        let a = FixRequest.words(old)
        let b = FixRequest.words(new)
        let rewritten = "new command, was " + a.joined(separator: " ")
        guard a.count <= maxWords, b.count <= maxWords else { return rewritten }
        if a == b { return "same command" }
        // Words are matched without their quotes, so a change of quoting alone is named as such.
        let kept = commonSubsequence(a.map(FixRequest.unquoted), b.map(FixRequest.unquoted))
        if a.map(FixRequest.unquoted) == b.map(FixRequest.unquoted) {
            let quotes = { (words: [Substring]) in words.reduce(0) { $0 + $1.filter { $0 == "'" || $0 == "\"" }.count } }
            let before = quotes(a), after = quotes(b)
            return before == 0 ? "added quotes" : after == 0 ? "removed quotes" : "changed quotes"
        }
        // Mostly rewritten: listing the changed words would be as long as the command.
        if kept.count * 2 < max(a.count, b.count) { return rewritten }
        let removed = leftovers(a, keeping: Set(kept.map(\.0)))
        let added = leftovers(b, keeping: Set(kept.map(\.1)))
        switch (removed.isEmpty, added.isEmpty) {
        case (true, true): return "reordered words"
        case (true, false): return "added " + added.joined(separator: " ")
        case (false, true): return "dropped " + removed.joined(separator: " ")
        case (false, false): return removed.joined(separator: " ") + " \(Glyphs.arrow) " + added.joined(separator: " ")
        }
    }

    /// Indexes into `a` and `b` of a longest common subsequence of words.
    static func commonSubsequence(_ a: [Substring], _ b: [Substring]) -> [(Int, Int)] {
        guard !a.isEmpty, !b.isEmpty else { return [] }
        var length = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                length[i][j] = a[i] == b[j] ? length[i + 1][j + 1] + 1 : max(length[i + 1][j], length[i][j + 1])
            }
        }
        var pairs: [(Int, Int)] = []
        var i = 0, j = 0
        while i < a.count, j < b.count {
            if a[i] == b[j] {
                pairs.append((i, j))
                i += 1
                j += 1
            } else if length[i + 1][j] >= length[i][j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        return pairs
    }

    /// The words whose index is not in `kept`, in order.
    private static func leftovers(_ words: [Substring], keeping kept: Set<Int>) -> [String] {
        words.indices.filter { !kept.contains($0) }.map { String(words[$0]) }
    }
}
