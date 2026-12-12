/// Turns raw terminal output into the plain text a person saw.
///
/// - Escape sequences (CSI, OSC, DCS and the rest) are removed.
/// - A carriage return that is not part of a line end starts the line again,
///   so a progress bar keeps only its last state. Backspace removes the
///   character before it, which also undoes man-page overstrike.
/// - Cursor-up (`CSI n A`) drops the lines it moves over, since they are
///   redrawn, and clearing the screen (`CSI 2 J`) drops what was on it.
/// - Text drawn on the alternate screen (less, vim, top) is not kept; one
///   marker line says it was there.
/// - Other control characters are dropped, trailing spaces trimmed, and empty
///   lines at the start and end removed.
public struct OutputCleaner: Sendable {
    /// The line that replaces what a full-screen program drew.
    public static let fullScreenMarker = "[full-screen program output not kept]"
    /// The text that replaces output that is mostly not text.
    public static let binaryMarker = "[binary output not kept]"

    /// Longest line kept; the rest of a longer line starts a new one.
    static let maxLineBytes = 16 * 1024

    enum State: Sendable {
        case ground, escape, csi, string, stringEscape, charset
    }

    var state = State.ground
    var csiParameters: [UInt8] = []
    var lines: [[UInt8]] = []
    var line: [UInt8] = []
    var carriageReturn = false
    var alternateScreen = false
    var markedFullScreen = false
    /// Set on leaving the alternate screen: the line end that follows is not a line of output.
    var leftFullScreen = false

    public init() {}

    /// The plain text of `bytes`.
    public static func clean(_ bytes: [UInt8]) -> String {
        var cleaner = OutputCleaner()
        cleaner.feed(bytes)
        return cleaner.finish()
    }

    /// Adds more output.
    public mutating func feed(_ bytes: [UInt8]) {
        for byte in bytes { step(byte) }
    }

    /// The text so far, as lines joined by newlines.
    public mutating func finish() -> String {
        if !line.isEmpty { commitLine() }
        var text = lines.map { String(decoding: $0, as: UTF8.self) }
        while text.first?.isEmpty == true { text.removeFirst() }
        while text.last?.isEmpty == true { text.removeLast() }
        let joined = text.joined(separator: "\n")
        return Self.looksBinary(joined) ? Self.binaryMarker : joined
    }

    mutating func step(_ byte: UInt8) {
        switch state {
        case .ground: ground(byte)
        case .escape: escape(byte)
        case .csi:
            if (0x40...0x7E).contains(byte) {
                finishCSI(final: byte)
                state = .ground
            } else if byte == 0x1B {
                state = .escape
            } else if byte == 0x18 || byte == 0x1A {
                state = .ground
            } else if csiParameters.count < 64 {
                csiParameters.append(byte)
            }
        case .string:
            // OSC, DCS, SOS, PM and APC bodies: skipped until BEL or ST.
            if byte == 0x07 || byte == 0x18 || byte == 0x1A { state = .ground }
            else if byte == 0x1B { state = .stringEscape }
        case .stringEscape:
            if byte == UInt8(ascii: "\\") { state = .ground } else { state = .escape; escape(byte) }
        case .charset:
            state = .ground
        }
    }

    mutating func ground(_ byte: UInt8) {
        switch byte {
        case 0x1B:
            state = .escape
        case 0x0A:
            carriageReturn = false
            commitLine()
        case 0x0D:
            carriageReturn = true
        case 0x08:
            removeLastCharacter()
        case 0x09:
            append(byte)
        case 0x00...0x1F, 0x7F:
            break
        default:
            append(byte)
        }
    }

    mutating func escape(_ byte: UInt8) {
        switch byte {
        case UInt8(ascii: "["):
            csiParameters.removeAll(keepingCapacity: true)
            state = .csi
        case UInt8(ascii: "]"), UInt8(ascii: "P"), UInt8(ascii: "X"), UInt8(ascii: "^"), UInt8(ascii: "_"):
            state = .string
        case UInt8(ascii: "("), UInt8(ascii: ")"), UInt8(ascii: "*"), UInt8(ascii: "+"), UInt8(ascii: "#"), UInt8(ascii: "%"):
            state = .charset
        case 0x1B:
            state = .escape
        default:
            state = .ground
        }
    }

    mutating func finishCSI(final: UInt8) {
        let parameters = String(decoding: csiParameters, as: UTF8.self)
        switch final {
        case UInt8(ascii: "h"), UInt8(ascii: "l"):
            guard parameters.hasPrefix("?") else { return }
            let modes = parameters.dropFirst().split(separator: ";")
            guard modes.contains(where: { $0 == "1049" || $0 == "1047" || $0 == "47" }) else { return }
            if final == UInt8(ascii: "h") {
                alternateScreen = true
                if !markedFullScreen {
                    if !line.isEmpty { commitLine() }
                    lines.append(Array(Self.fullScreenMarker.utf8))
                    markedFullScreen = true
                }
            } else {
                alternateScreen = false
                line.removeAll()
                carriageReturn = false
                leftFullScreen = true
            }
        case UInt8(ascii: "A") where !alternateScreen:
            let count = max(1, Int(parameters) ?? 1)
            line.removeAll()
            carriageReturn = false
            lines.removeLast(min(count, lines.count))
        case UInt8(ascii: "J") where !alternateScreen:
            if parameters == "2" || parameters == "3" {
                lines.removeAll()
                line.removeAll()
                markedFullScreen = false
            }
        default:
            break
        }
    }

    mutating func append(_ byte: UInt8) {
        guard !alternateScreen else { return }
        if carriageReturn {
            line.removeAll(keepingCapacity: true)
            carriageReturn = false
        }
        // Break an overlong line before a character starts, never inside one.
        if line.count >= Self.maxLineBytes, byte & 0xC0 != 0x80 {
            commitLine()
        }
        line.append(byte)
    }

    mutating func removeLastCharacter() {
        guard !alternateScreen else { return }
        // Drop UTF-8 continuation bytes, then the lead byte.
        while let last = line.last, last & 0xC0 == 0x80 { line.removeLast() }
        if !line.isEmpty { line.removeLast() }
    }

    mutating func commitLine() {
        guard !alternateScreen else {
            line.removeAll(keepingCapacity: true)
            return
        }
        while let last = line.last, last == 0x20 || last == 0x09 { line.removeLast() }
        defer { leftFullScreen = false }
        if leftFullScreen, line.isEmpty { return }
        lines.append(line)
        line.removeAll(keepingCapacity: true)
    }

    /// True when much of the text is replacement characters, as when binary data was printed.
    static func looksBinary(_ text: String) -> Bool {
        guard text.unicodeScalars.count > 32 else { return false }
        var replaced = 0
        var total = 0
        for scalar in text.unicodeScalars {
            total += 1
            if scalar == "\u{FFFD}" { replaced += 1 }
        }
        return replaced * 10 > total
    }
}
