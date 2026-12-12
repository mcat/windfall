/// Shortens piped-in text to its first and last lines, within a byte budget.
public enum StdinExcerpt {
    /// Keeps the first `head` and last `tail` lines, with a marker for what was
    /// cut, then trims to at most about `maxBytes` UTF-8 bytes.
    /// Returns nil for empty or whitespace-only input.
    public static func make(_ text: String, head: Int = 40, tail: Int = 40, maxBytes: Int = 6144) -> String? {
        let trimmed = text.trimmingTrailingNewlines()
        guard trimmed.contains(where: { !$0.isWhitespace }) else { return nil }

        let lines = trimmed.split(separator: "\n", omittingEmptySubsequences: false)
        var headPart: String
        var tailPart: String
        var omitted = 0
        if lines.count <= head + tail {
            headPart = trimmed
            tailPart = ""
        } else {
            headPart = lines.prefix(head).joined(separator: "\n")
            tailPart = lines.suffix(tail).joined(separator: "\n")
            omitted = lines.count - head - tail
        }

        let full = join(headPart, tailPart, omitted: omitted)
        if full.utf8.count <= maxBytes { return full }

        // Over budget: split what is left evenly between head and tail.
        if tailPart.isEmpty {
            tailPart = headPart
        }
        let marker = "\n... (cut to fit) ...\n"
        let half = max(0, (maxBytes - marker.utf8.count) / 2)
        headPart = headPart.prefix(utf8Bytes: half)
        tailPart = tailPart.suffix(utf8Bytes: half)
        return headPart + marker + tailPart
    }

    private static func join(_ head: String, _ tail: String, omitted: Int) -> String {
        guard omitted > 0 else { return tail.isEmpty ? head : head + "\n" + tail }
        return head + "\n... (\(omitted) lines omitted) ...\n" + tail
    }
}

extension String {
    func trimmingTrailingNewlines() -> String {
        var s = Substring(self)
        while let last = s.last, last == "\n" || last == "\r\n" || last == "\r" { s = s.dropLast() }
        return String(s)
    }

    /// The longest prefix whose UTF-8 size fits in `bytes`, cut on a character boundary.
    func prefix(utf8Bytes bytes: Int) -> String {
        var count = 0
        var end = startIndex
        for index in indices {
            let size = self[index].utf8.count
            if count + size > bytes { break }
            count += size
            end = self.index(after: index)
        }
        return String(self[..<end])
    }

    /// The longest suffix whose UTF-8 size fits in `bytes`, cut on a character boundary.
    func suffix(utf8Bytes bytes: Int) -> String {
        var count = 0
        var start = endIndex
        while start > startIndex {
            let previous = index(before: start)
            let size = self[previous].utf8.count
            if count + size > bytes { break }
            count += size
            start = previous
        }
        return String(self[start...])
    }
}
