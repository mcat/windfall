/// Text from a model, a captured or remembered command, piped input or a
/// remote server, made safe to print on a terminal.
///
/// A control character in such text could move the cursor, erase a line or
/// start an escape sequence, so the panel would draw something other than
/// what runs: `ESC [ 2 K` followed by a carriage return clears what came
/// before it, and U+009B starts a sequence on its own. A format character
/// draws as nothing or reorders the line: U+202E draws the text after it
/// backwards, and `a.txt` and `a\u{200B}.txt` would look the same. Each of
/// them is shown as visible text instead. Only the display changes: the
/// command that runs, goes to the clipboard or lands in the prompt keeps its
/// exact bytes.
public enum TerminalText {
    /// True for the control characters `visible` replaces: C0 controls
    /// (U+0000 to U+001F, the line feed and tab included), DEL (U+007F) and
    /// C1 controls (U+0080 to U+009F).
    public static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value < 0x20 || (0x7F...0x9F).contains(scalar.value)
    }

    /// True for every character `visible` replaces: the controls of
    /// `isControl`, format characters (general category Cf: bidirectional
    /// controls, zero-width characters, U+FEFF, tags) and the line and
    /// paragraph separators U+2028 and U+2029.
    public static func isHidden(_ scalar: Unicode.Scalar) -> Bool {
        if isControl(scalar) { return true }
        if scalar.value == 0x2028 || scalar.value == 0x2029 { return true }
        return scalar.properties.generalCategory == .format
    }

    /// `text` with every hidden character shown as visible text: C0 controls
    /// in caret notation (`^[` for ESC, `^M` for a carriage return, `^I` for a
    /// tab, `^J` for a line feed), DEL as `^?`, C1 controls as `\x9b`, and
    /// format characters and separators as `\u202e` (`\U000e0041` above
    /// U+FFFF), as zsh's `(V)` flag shows them.
    ///
    /// With `keepingNewlines`, line feeds stay, and a carriage return right
    /// before one goes, for prose the caller prints as several lines. Without
    /// it the result is always one line. A command is never shown this way,
    /// since its carriage returns run: see `commandLines`.
    public static func visible(_ text: String, keepingNewlines: Bool = false) -> String {
        guard text.unicodeScalars.contains(where: isHidden) else { return text }
        let scalars = Array(text.unicodeScalars)
        var out = ""
        out.reserveCapacity(scalars.count + 8)
        for (index, scalar) in scalars.enumerated() {
            if keepingNewlines {
                if scalar == "\n" {
                    out.unicodeScalars.append(scalar)
                    continue
                }
                if scalar == "\r", index + 1 < scalars.count, scalars[index + 1] == "\n" { continue }
            }
            out += shown(scalar)
        }
        return out
    }

    /// The lines of prose `text`, split at line feeds (a carriage return
    /// right before one goes with it), each shown with `visible`. For a
    /// layout that puts every line in its own place, such as the panel's
    /// explanation.
    public static func visibleLines(_ text: String) -> [String] {
        visible(text, keepingNewlines: true).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    /// The lines of a command, split at line feeds only, each shown with
    /// `visible`. Every other character is shown, a carriage return before a
    /// line feed too: zsh keeps it in the word, so `cd ./sub` followed by CR
    /// LF fails and the next line runs in the starting folder.
    public static func commandLines(_ command: String) -> [String] {
        var lines: [String] = []
        var line = String.UnicodeScalarView()
        // Scalars, not Characters: CR LF is one Character, which equals neither.
        for scalar in command.unicodeScalars {
            if scalar == "\n" {
                lines.append(visible(String(line)))
                line = String.UnicodeScalarView()
            } else {
                line.append(scalar)
            }
        }
        lines.append(visible(String(line)))
        return lines
    }

    /// The visible form of one character.
    static func shown(_ scalar: Unicode.Scalar) -> String {
        let value = scalar.value
        if value < 0x20 { return "^" + String(UnicodeScalar(UInt8(value + 0x40))) }
        if value == 0x7F { return "^?" }
        if (0x80...0x9F).contains(value) {
            let hex = String(value, radix: 16)
            return "\\x" + hex
        }
        if isHidden(scalar) {
            // As zsh's (V) flag shows them: \u202e, or \U000e0041 above U+FFFF.
            let hex = String(value, radix: 16)
            let digits = value > 0xFFFF ? 8 : 4
            return (value > 0xFFFF ? "\\U" : "\\u") + String(repeating: "0", count: max(0, digits - hex.count)) + hex
        }
        return String(scalar)
    }
}
