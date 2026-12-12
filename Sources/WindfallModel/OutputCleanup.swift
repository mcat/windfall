import Foundation

/// Small fixes for model output before it reaches the user.
enum OutputCleanup {
    /// Strips backticks, code fences and a leading `$ ` prompt from a command.
    static func command(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        text = LenientJSON.stripCodeFences(text).trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("`") && text.hasSuffix("`") && text.count >= 2 {
            text = String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        }
        if text.hasPrefix("$ ") { text = String(text.dropFirst(2)) }
        return restoreEscapes(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The model writes `\r`, `\t`, `\n`, `\b` or `\f` inside its JSON string
    /// meaning the two characters, as in `sed $'s/\r$//'`, `tr ',' '\n'` or the
    /// regex word boundary in `grep -E '\bfoo\b'`, but the decoder turns them into
    /// control characters. windfall asks for a single command line, which never
    /// needs a raw newline, CR, tab, backspace or form feed, so they are turned
    /// back into the escapes. This also keeps widget output to one line.
    static func restoreEscapes(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\\n")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
            .replacingOccurrences(of: "\u{0008}", with: "\\b")
            .replacingOccurrences(of: "\u{000C}", with: "\\f")
    }

    /// Keeps at most `max` non-empty lines, with markdown bold and headings removed.
    static func lines(_ raw: String, max: Int) -> String {
        raw.split(whereSeparator: \.isNewline)
            .map { $0.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespaces) }
            .map { line in line.hasPrefix("#") ? line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces) : line }
            .filter { !$0.isEmpty }
            .prefix(max)
            .joined(separator: "\n")
    }
}
