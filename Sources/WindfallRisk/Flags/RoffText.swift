// The parts of roff that man pages use for option names: escapes, comments
// and the way a macro line splits into words.

enum RoffText {
    /// Two-letter special characters that can appear in option names or summaries.
    private static let specials: [String: String] = [
        "mi": "-", "hy": "-", "en": "-", "em": "-", "aq": "'", "dq": "\"", "lq": "\"", "rq": "\"",
        "oq": "'", "cq": "'", "bu": "*", "ti": "~", "ha": "^", "ba": "|", "rs": "\\", "lB": "[", "rB": "]",
        "lC": "{", "rC": "}", "la": "<", "ra": ">", "Aq": "'", "Lq": "\"", "Rq": "\"",
    ]

    /// Replaces escapes with the text they print. Font changes, size changes and
    /// zero-width marks print nothing; `\-` prints a hyphen. Works on UTF-8
    /// bytes: escapes are ASCII, and other bytes pass through unchanged.
    static func decode(_ text: some StringProtocol) -> String {
        let bytes = Array(text.utf8)
        guard bytes.contains(backslash) else { return String(text) }
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            index += 1
            guard byte == backslash else {
                out.append(byte)
                continue
            }
            guard index < bytes.count else { break }
            let next = bytes[index]
            index += 1
            switch next {
            case UInt8(ascii: "-"): out.append(UInt8(ascii: "-"))
            case UInt8(ascii: "e"), backslash: out.append(backslash)
            case UInt8(ascii: " "), UInt8(ascii: "~"), UInt8(ascii: "0"): out.append(UInt8(ascii: " "))
            case UInt8(ascii: "\""): return String(decoding: out, as: UTF8.self) // a comment runs to the end of the line
            case UInt8(ascii: "("):
                let name = String(decoding: bytes[index..<min(index + 2, bytes.count)], as: UTF8.self)
                index = min(index + 2, bytes.count)
                out += Array((specials[name] ?? "").utf8)
            case UInt8(ascii: "["):
                let close = bytes[index...].firstIndex(of: UInt8(ascii: "]")) ?? bytes.count
                let name = String(decoding: bytes[index..<close], as: UTF8.self)
                index = min(close + 1, bytes.count)
                out += Array((specials[name] ?? "").utf8)
            case UInt8(ascii: "f"), UInt8(ascii: "n"):
                _ = takeName(bytes, &index)
            case UInt8(ascii: "*"):
                let name = takeName(bytes, &index)
                out += Array((name == "q" ? "\"" : specials[name] ?? "").utf8)
            case UInt8(ascii: "s"):
                if index < bytes.count, bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-") { index += 1 }
                while index < bytes.count, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(bytes[index]) { index += 1 }
            default:
                if !zeroWidth.contains(next) { out.append(next) }
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static let backslash = UInt8(ascii: "\\")
    /// Escapes that print nothing: `\&`, `\|`, `\^`, `\:`, `\%`, `\c`, `\/`, `\,`, `\!`, `\{`, `\}`.
    private static let zeroWidth: Set<UInt8> = Set("&|^:%c/,!{}".utf8)

    /// The name after `\f`, `\n` or `\*`: one character, `(xx` or `[name]`.
    private static func takeName(_ bytes: [UInt8], _ index: inout Int) -> String {
        guard index < bytes.count else { return "" }
        let first = bytes[index]
        index += 1
        if first == UInt8(ascii: "(") {
            let end = min(index + 2, bytes.count)
            defer { index = end }
            return String(decoding: bytes[index..<end], as: UTF8.self)
        }
        if first == UInt8(ascii: "[") {
            let close = bytes[index...].firstIndex(of: UInt8(ascii: "]")) ?? bytes.count
            defer { index = min(close + 1, bytes.count) }
            return String(decoding: bytes[index..<close], as: UTF8.self)
        }
        return String(UnicodeScalar(first))
    }

    /// Removes a `\"` comment from a line.
    static func stripComment(_ line: some StringProtocol) -> Substring {
        var previousBackslash = false
        var index = line.startIndex
        while index < line.endIndex {
            let char = line[index]
            if previousBackslash {
                if char == "\"" {
                    return Substring(line[..<line.index(before: index)])
                }
                previousBackslash = false
            } else if char == "\\" {
                previousBackslash = true
            }
            index = line.index(after: index)
        }
        return Substring(line)
    }

    /// Splits a macro line's arguments into raw words: blanks separate words,
    /// double quotes group them (`""` inside quotes is one quote), and an
    /// escaped blank stays inside its word. Escapes are left for `decode`.
    static func words(_ line: some StringProtocol) -> [String] {
        var words: [String] = []
        var current = ""
        var inQuotes = false
        var hasWord = false
        var chars = Array(stripComment(line))[...]
        while let char = chars.popFirst() {
            if char == "\\", let next = chars.popFirst() {
                current.append(char)
                current.append(next)
                hasWord = true
                continue
            }
            if inQuotes {
                if char == "\"" {
                    if chars.first == "\"" {
                        chars = chars.dropFirst()
                        current.append("\"")
                    } else {
                        inQuotes = false
                    }
                } else {
                    current.append(char)
                }
                continue
            }
            if char == "\"" {
                inQuotes = true
                hasWord = true
            } else if char == " " || char == "\t" {
                if hasWord { words.append(current) }
                current = ""
                hasWord = false
            } else {
                current.append(char)
                hasWord = true
            }
        }
        if hasWord { words.append(current) }
        return words
    }

    /// Joins lines that end in an escaped newline.
    static func logicalLines(_ text: String) -> [String] {
        var lines: [String] = []
        var pending: [UInt8] = []
        let newline = UInt8(ascii: "\n"), carriageReturn = UInt8(ascii: "\r")
        for raw in text.utf8.split(separator: newline, omittingEmptySubsequences: false) {
            var line = raw[...]
            if line.last == carriageReturn { line = line.dropLast() }
            let endsEscaped = line.last == backslash && (line.count < 2 || line[line.index(line.endIndex, offsetBy: -2)] != backslash)
            if endsEscaped {
                pending += line.dropLast()
                continue
            }
            if pending.isEmpty {
                lines.append(String(decoding: line, as: UTF8.self))
            } else {
                lines.append(String(decoding: pending + line, as: UTF8.self))
                pending = []
            }
        }
        if !pending.isEmpty { lines.append(String(decoding: pending, as: UTF8.self)) }
        return lines
    }
}
