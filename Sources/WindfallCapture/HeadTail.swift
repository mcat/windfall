/// The raw bytes of one command's output, kept within a fixed size: the
/// first `limit` bytes and the last `limit` bytes. Appending only copies, so
/// it costs almost nothing per chunk even for a command that prints gigabytes.
public struct RawOutput: Sendable {
    public let limit: Int
    public private(set) var head: [UInt8] = []
    /// The latest bytes after the head filled up. It holds up to twice the
    /// limit before it is trimmed, so trimming is rare.
    private var tailStore: [UInt8] = []
    /// Every byte the command printed, kept or not.
    public private(set) var total = 0

    public init(limit: Int = 256 * 1024) {
        self.limit = limit
    }

    /// True when bytes between the head and the tail were dropped.
    public var cut: Bool { total > head.count + min(tailStore.count, limit) }

    /// The kept bytes after the head.
    public var tail: [UInt8] { tailStore.count > limit ? Array(tailStore.suffix(limit)) : tailStore }

    public mutating func append(_ bytes: UnsafeBufferPointer<UInt8>) {
        total += bytes.count
        var rest = bytes[...]
        if head.count < limit {
            let take = min(limit - head.count, rest.count)
            head.append(contentsOf: rest.prefix(take))
            rest = rest.dropFirst(take)
        }
        guard !rest.isEmpty else { return }
        tailStore.append(contentsOf: rest)
        if tailStore.count > 2 * limit {
            tailStore.removeFirst(tailStore.count - limit)
        }
    }

    public mutating func append(_ bytes: [UInt8]) {
        bytes.withUnsafeBufferPointer { append($0) }
    }
}

/// Shortens text to a size by keeping its first and last lines.
public enum HeadTailText {
    /// `text` within `maxBytes` UTF-8 bytes. When it is longer, the first and
    /// last whole lines that fit are kept around a marker that says how many
    /// lines were left out, and `cut` is true.
    public static func cap(_ text: String, maxBytes: Int) -> (text: String, cut: Bool) {
        guard text.utf8.count > maxBytes else { return (text, false) }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let room = max(0, maxBytes - 64)
        var headLines: [Substring] = []
        var tailLines: [Substring] = []
        var headSize = 0
        var tailSize = 0
        var front = 0
        var back = lines.count - 1
        // Fill the head and the tail in turn so both get half of the room.
        while front <= back {
            let takeHead = headSize <= tailSize
            let line = takeHead ? lines[front] : lines[back]
            let size = line.utf8.count + 1
            if headSize + tailSize + size > room { break }
            if takeHead {
                headLines.append(line)
                headSize += size
                front += 1
            } else {
                tailLines.append(line)
                tailSize += size
                back -= 1
            }
        }
        let omitted = back - front + 1
        if headLines.isEmpty && tailLines.isEmpty {
            // One huge line: keep characters instead.
            let half = room / 2
            return (String(text.prefix(utf8Bytes: half)) + "\n" + marker(lines: 0) + "\n" + String(text.suffix(utf8Bytes: half)), true)
        }
        let parts = headLines.map(String.init) + [marker(lines: omitted)] + tailLines.reversed().map(String.init)
        return (parts.joined(separator: "\n"), true)
    }

    /// The line that stands for what was cut.
    public static func marker(lines: Int) -> String {
        lines > 0 ? "[... \(lines) lines cut ...]" : "[... output cut ...]"
    }
}

extension String {
    /// The longest prefix whose UTF-8 size fits in `bytes`, cut on a character boundary.
    func prefix(utf8Bytes bytes: Int) -> Substring {
        var count = 0
        var end = startIndex
        for index in indices {
            let size = self[index].utf8.count
            if count + size > bytes { break }
            count += size
            end = self.index(after: index)
        }
        return self[..<end]
    }

    /// The longest suffix whose UTF-8 size fits in `bytes`, cut on a character boundary.
    func suffix(utf8Bytes bytes: Int) -> Substring {
        var count = 0
        var start = endIndex
        while start > startIndex {
            let previous = index(before: start)
            let size = self[previous].utf8.count
            if count + size > bytes { break }
            count += size
            start = previous
        }
        return self[start...]
    }
}
