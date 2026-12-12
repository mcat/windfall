import WindfallKit

/// How `wf` replaces its panel once the user chose: the arithmetic and the
/// escape sequences, kept apart from TerminalUI so they can be tested.
extension TerminalUI {
    /// The escape sequence that moves up `rows`, clears to the end of the
    /// screen and writes the one-line summary of `action`: `$ command` for a
    /// run, unless `runLine` is false because the shell shows the command
    /// itself (at the next prompt, or on the line the user edited it on).
    static func collapse(rows: Int, action: EmitAction, style: TerminalStyle, runLine: Bool = true) -> String {
        var text = (rows > 0 ? "\u{1B}[\(rows)A" : "") + "\r\u{1B}[J"
        if runLine, case .run(let command) = action {
            text += ProposalFormatter.commandLines(command, style: style).joined(separator: "\n") + "\n"
        }
        return text
    }

    /// Rows the cursor moves down while `text`, which ends with a line
    /// break, is drawn from the start of a line on a terminal `columns` wide:
    /// one per line, more for a line that wraps. Nil when that is not certain:
    /// a line that may be exactly as wide as the terminal, where terminals
    /// differ, a line whose row count depends on characters whose width
    /// terminals disagree on (`widthRange`), or a last line without a line
    /// break. `settle` then leaves the panel alone: counting too many rows
    /// would erase the user's output above the panel.
    static func rows(of text: String, columns: Int) -> Int? {
        guard columns > 0 else { return nil }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.last?.isEmpty == true else { return nil }
        var rows = 0
        for line in lines.dropLast() {
            let widths = widthRange(line)
            if widths.contains(where: { $0 > 0 && $0 % columns == 0 }) { return nil }
            let fewest = max(1, (widths.lowerBound + columns - 1) / columns)
            let most = max(1, (widths.upperBound + columns - 1) / columns)
            guard fewest == most else { return nil }
            rows += fewest
        }
        return rows
    }

    /// The columns `text` may take outside ANSI escape sequences: the sum of
    /// `columnRange(of:)` over its characters.
    static func widthRange(_ text: Substring) -> ClosedRange<Int> {
        var low = 0
        var high = 0
        var inEscape = false
        for scalar in text.unicodeScalars {
            if inEscape {
                if (0x40...0x7E).contains(scalar.value), scalar != "[" { inEscape = false }
            } else if scalar == "\u{1B}" {
                inEscape = true
            } else {
                let range = columnRange(of: scalar)
                low += range.lowerBound
                high += range.upperBound
            }
        }
        return low...high
    }

    /// The columns one character may take on the user's terminal. Exact for
    /// printable ASCII, combining marks (none) and the CJK ideographs, kana,
    /// Hangul syllables and fullwidth forms every terminal draws two wide.
    /// Any other character may take one or two: East Asian ambiguous
    /// characters, emoji and regional indicators, and blocks where the
    /// system's wcwidth and terminals disagree.
    static func columnRange(of scalar: Unicode.Scalar) -> ClosedRange<Int> {
        let value = scalar.value
        if value < 0x20 || (0x7F..<0xA0).contains(value) { return 0...0 }
        if value < 0x7F { return 1...1 }
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .enclosingMark, .format: return 0...0
        default: break
        }
        let wide: [ClosedRange<UInt32>] = [
            0x3041...0x3096, 0x30A1...0x30FA, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xAC00...0xD7A3,
            0xF900...0xFAFF, 0xFF01...0xFF60, 0xFFE0...0xFFE6, 0x20000...0x2FFFD, 0x30000...0x3FFFD,
        ]
        return wide.contains { $0.contains(value) } ? 2...2 : 1...2
    }

    /// Terminal columns `text` takes outside ANSI escape sequences: two for
    /// wide characters such as CJK and emoji, none for combining marks.
    static func visibleWidth(_ text: Substring) -> Int {
        var width = 0
        var inEscape = false
        for scalar in text.unicodeScalars {
            if inEscape {
                if (0x40...0x7E).contains(scalar.value), scalar != "[" { inEscape = false }
            } else if scalar == "\u{1B}" {
                inEscape = true
            } else {
                width += columns(of: scalar)
            }
        }
        return width
    }

    /// 0, 1 or 2 columns for one character, close to wcwidth.
    static func columns(of scalar: Unicode.Scalar) -> Int {
        let value = scalar.value
        if value < 0x20 || (0x7F..<0xA0).contains(value) { return 0 }
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .enclosingMark, .format: return 0
        default: break
        }
        if scalar.properties.isEmojiPresentation { return 2 }
        let wide: [ClosedRange<UInt32>] = [
            0x1100...0x115F, 0x2E80...0x303E, 0x3041...0x33FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xA000...0xA4CF,
            0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFF60, 0xFFE0...0xFFE6, 0x20000...0x3FFFD,
        ]
        return wide.contains { $0.contains(value) } ? 2 : 1
    }
}
