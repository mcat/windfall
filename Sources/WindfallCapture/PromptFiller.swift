/// Removes what zsh prints for PROMPT_SP from the end of a command's output.
///
/// Before precmd runs, so before the end mark, zsh writes its end-of-line
/// mark (`PROMPT_EOL_MARK`, by default a bold inverse `%`), then enough
/// spaces to wrap the line, then `\r`, as many spaces as the mark is wide,
/// and `\r` again. On a terminal that moves the prompt to a new line when the
/// output did not end with one. In captured output it would hide that last
/// line, because a carriage return starts the line again.
///
/// The suffix is recognised by its shape: `\r`, w spaces, `\r`, one or more
/// spaces, and a mark w characters wide with any escape sequences around it.
/// Anything else is left alone.
public enum PromptFiller {
    public static func strip(_ bytes: [UInt8]) -> [UInt8] {
        var end = bytes.count
        guard end > 0, bytes[end - 1] == 0x0D else { return bytes }
        end -= 1
        var width = 0
        while end > 0, bytes[end - 1] == 0x20 { end -= 1; width += 1 }
        guard end > 0, bytes[end - 1] == 0x0D else { return bytes }
        end -= 1
        var padding = 0
        while end > 0, bytes[end - 1] == 0x20 { end -= 1; padding += 1 }
        guard padding > 0 else { return bytes }
        // The mark: `width` visible characters, with SGR sequences before, between and after them.
        var visible = 0
        while end > 0 {
            if let start = sgrStart(bytes, endingAt: end) {
                end = start
                continue
            }
            guard visible < width else { break }
            let byte = bytes[end - 1]
            guard byte != 0x0A, byte != 0x0D, byte >= 0x20 else { return bytes }
            // Step back over a whole UTF-8 character, to its lead byte.
            end -= 1
            while end > 0, bytes[end] & 0xC0 == 0x80 { end -= 1 }
            visible += 1
        }
        guard visible == width else { return bytes }
        return Array(bytes[..<end])
    }

    /// The start of an SGR sequence (`ESC [ digits ; m`) that ends right before `end`, or nil.
    static func sgrStart(_ bytes: [UInt8], endingAt end: Int) -> Int? {
        guard end >= 3, bytes[end - 1] == UInt8(ascii: "m") else { return nil }
        var index = end - 2
        while index >= 0, bytes[index] == UInt8(ascii: ";") || (0x30...0x39).contains(bytes[index]) { index -= 1 }
        guard index >= 1, bytes[index] == UInt8(ascii: "["), bytes[index - 1] == 0x1B else { return nil }
        return index - 1
    }
}
