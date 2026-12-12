import Darwin
import Foundation

/// The width of the user's terminal, for notes that must fit on one line.
public enum TerminalSize {
    /// Columns of the controlling terminal, then `$COLUMNS`, else 0 for unknown.
    /// Works when stdin, stdout and stderr are all redirected, as in the zsh widget.
    public static func columns(environment: [String: String] = ProcessInfo.processInfo.environment) -> Int {
        let fd = open("/dev/tty", O_RDONLY | O_NOCTTY)
        if fd >= 0 {
            defer { close(fd) }
            var size = winsize()
            if ioctl(fd, TIOCGWINSZ, &size) == 0, size.ws_col > 0 { return Int(size.ws_col) }
        }
        return environment["COLUMNS"].flatMap { Int($0) } ?? 0
    }

    /// Rows of the controlling terminal, then `$LINES`, else 0 for unknown.
    public static func lines(environment: [String: String] = ProcessInfo.processInfo.environment) -> Int {
        let fd = open("/dev/tty", O_RDONLY | O_NOCTTY)
        if fd >= 0 {
            defer { close(fd) }
            var size = winsize()
            if ioctl(fd, TIOCGWINSZ, &size) == 0, size.ws_row > 0 { return Int(size.ws_row) }
        }
        return environment["LINES"].flatMap { Int($0) } ?? 0
    }

    /// `text` cut to `width` characters with an ellipsis. A width of 0 or less leaves it whole.
    public static func fit(_ text: String, width: Int, ellipsis: String = Glyphs.ellipsis) -> String {
        guard width > ellipsis.count, text.count > width else { return text }
        return String(text.prefix(width - ellipsis.count)) + ellipsis
    }

    /// `text` cut with an ellipsis so it takes at most `columns` terminal
    /// columns, counting each character at the widest a terminal may draw
    /// it (`TerminalUI.columnRange(of:)`). Escape sequences are not expected:
    /// show the text with `TerminalText` first.
    public static func fit(_ text: String, columns: Int, ellipsis: String = Glyphs.ellipsis) -> String {
        func width(_ part: Substring) -> Int { TerminalUI.widthRange(part).upperBound }
        guard width(text[...]) > columns else { return text }
        let room = columns - width(ellipsis[...])
        guard room > 0 else { return "" }
        var used = 0
        var end = text.startIndex
        for index in text.indices {
            let next = text.index(after: index)
            let step = width(text[index..<next])
            if used + step > room { break }
            used += step
            end = next
        }
        return String(text[..<end]) + ellipsis
    }
}
