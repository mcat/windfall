import Foundation
import WindfallApp
import WindfallKit

/// Shapes the model's answer about an output for the terminal: at most a
/// few lines, each fitted to the width, and the "Next:" command pulled out so
/// it can be offered with the approval panel.
enum AnswerFormatter {
    struct Answer: Sendable, Equatable {
        /// The answer's lines without the Next line, with control characters shown (`TerminalText`).
        var lines: [String]
        /// The suggested command, when the model gave one that reads as a command.
        /// Exactly as the model wrote it, since it may run: show it through `TerminalText`.
        var next: String?
        /// A Next line that is advice, not a command ("Next: check the cable"), with control characters shown.
        var nextAdvice: String?
    }

    /// Splits `text` into lines and the Next suggestion.
    /// - Parameter isCommand: whether a suggested first word names a command.
    static func parse(_ text: String, isCommand: (String) -> Bool = AnswerFormatter.namesCommand) -> Answer {
        var lines: [String] = []
        var next: String?
        var advice: String?
        for raw in text.split(whereSeparator: \.isNewline) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            while line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") { line = String(line.dropFirst(2)) }
            guard !line.isEmpty else { continue }
            if next == nil, advice == nil, let value = nextValue(line) {
                if let command = command(in: value, isCommand: isCommand) { next = command } else { advice = TerminalText.visible(value) }
                continue
            }
            // A bare command in backticks on its own line also counts.
            if next == nil, line.hasPrefix("`"), line.hasSuffix("`"), let command = command(in: line, isCommand: isCommand) {
                next = command
                continue
            }
            lines.append(TerminalText.visible(line))
        }
        return Answer(lines: lines, next: next, nextAdvice: advice)
    }

    /// The text after "Next:" or "Next step:", or nil for any other line.
    static func nextValue(_ line: String) -> String? {
        let lower = line.lowercased()
        for prefix in ["next step:", "next steps:", "next:", "try:", "fix:"] where lower.hasPrefix(prefix) {
            let value = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            return value.isEmpty ? nil : value
        }
        return nil
    }

    /// The command in a suggestion: the text in backticks, else the whole
    /// value without a leading `$ `, when its first word names a command.
    static func command(in value: String, isCommand: (String) -> Bool) -> String? {
        var text = value
        if let open = text.firstIndex(of: "`") {
            let after = text.index(after: open)
            guard let close = text[after...].firstIndex(of: "`") else { return nil }
            text = String(text[after..<close])
        } else if text.hasSuffix(".") {
            text.removeLast()
        }
        text = text.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("$ ") { text = String(text.dropFirst(2)) }
        guard !text.isEmpty, !text.contains("\n"), let first = text.split(separator: " ").first.map(String.init) else { return nil }
        return isCommand(first) ? text : nil
    }

    /// True when `word` is a zsh builtin or keyword, a path to a program, or a program on PATH.
    static func namesCommand(_ word: String) -> Bool {
        if shellWords.contains(word) { return true }
        guard word.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_./~+".contains($0)) }),
              word.first.map({ !$0.isUppercase }) ?? false else { return false }
        if word.contains("/") { return access((word as NSString).expandingTildeInPath, X_OK) == 0 }
        let path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        return path.split(separator: ":").contains { access("\($0)/\(word)", X_OK) == 0 }
    }

    static let shellWords: Set<String> = [
        "cd", "export", "unset", "alias", "source", ".", "set", "setopt", "unsetopt", "pushd", "popd", "echo",
        "print", "printf", "kill", "jobs", "fg", "bg", "wait", "type", "whence", "which", "history", "fc",
        "for", "while", "if", "time", "nohup", "sudo", "exec", "eval", "rehash", "hash", "ulimit", "umask",
    ]

    /// Word-wraps each line to `width` columns and keeps at most `maxLines`,
    /// ending the last kept line with an ellipsis when something was cut.
    static func fit(_ lines: [String], width: Int, maxLines: Int) -> [String] {
        let columns = width > 20 ? width - 1 : 79
        var out: [String] = []
        var cut = false
        for line in lines {
            for piece in wrap(line, width: columns) {
                if out.count == maxLines {
                    cut = true
                    break
                }
                out.append(piece)
            }
            if cut { break }
        }
        if cut, let last = out.popLast() {
            out.append(String(last.prefix(max(1, columns - Glyphs.ellipsis.count))) + Glyphs.ellipsis)
        }
        return out
    }

    /// One line cut to `width` with an ellipsis, for the two-line brief answer.
    static func clip(_ line: String, width: Int) -> String {
        let columns = width > 20 ? width - 1 : 79
        return line.count > columns ? String(line.prefix(columns - Glyphs.ellipsis.count)) + Glyphs.ellipsis : line
    }

    /// `line` broken at spaces into pieces of at most `width` characters.
    static func wrap(_ line: String, width: Int) -> [String] {
        guard line.count > width else { return [line] }
        var pieces: [String] = []
        var current = ""
        for word in line.split(separator: " ", omittingEmptySubsequences: false) {
            if current.isEmpty {
                current = String(word)
            } else if current.count + 1 + word.count <= width {
                current += " " + word
            } else {
                pieces.append(current)
                current = String(word)
            }
            while current.count > width {
                pieces.append(String(current.prefix(width)))
                current = String(current.dropFirst(width))
            }
        }
        if !current.isEmpty { pieces.append(current) }
        return pieces
    }
}
