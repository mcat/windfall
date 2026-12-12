import Foundation
import WindfallKit

/// One finished command as `windfall shell` saw it. Stored as JSON in
/// `capture/<session>/last.json` and, one per line, in `history.jsonl`.
public struct CaptureEntry: Codable, Sendable, Hashable {
    /// The command line as typed, with secrets redacted.
    public var command: String
    /// Its exit status, or nil when the shell did not report one.
    public var status: Int32?
    public var startedAt: Date
    public var endedAt: Date
    /// The shell's folder from OSC 7, or `unknown`.
    public var cwd: String
    /// What the command printed: plain text, redacted, at most `maxOutputBytes`.
    public var output: String
    /// True when part of the output was left out to fit.
    public var truncated: Bool
    /// How many bytes the command printed, before anything was removed.
    public var bytes: Int

    /// The cap on `output`, in UTF-8 bytes.
    public static let maxOutputBytes = 64 * 1024
    /// The `cwd` value when the shell never reported its folder.
    public static let unknownFolder = "unknown"

    public init(command: String, status: Int32?, startedAt: Date, endedAt: Date, cwd: String, output: String, truncated: Bool, bytes: Int) {
        self.command = command
        self.status = status
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.cwd = cwd
        self.output = output
        self.truncated = truncated
        self.bytes = bytes
    }

    /// The encoder for entries: ISO 8601 dates, sorted keys, one line.
    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

/// A command whose output was collected but not yet cleaned.
public struct PendingCapture: Sendable {
    public var command: String
    public var status: Int32?
    public var startedAt: Date
    public var endedAt: Date
    public var cwd: String?
    public var raw: RawOutput

    public init(command: String, status: Int32?, startedAt: Date, endedAt: Date, cwd: String?, raw: RawOutput) {
        self.command = command
        self.status = status
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.cwd = cwd
        self.raw = raw
    }

    /// The entry to store: escape sequences removed, carriage returns
    /// collapsed, secrets redacted, then capped at `CaptureEntry.maxOutputBytes`
    /// keeping head and tail. Redaction runs on at most twice the cap, so its
    /// cost stays bounded, and before the final cut, so a cut never leaves half a secret.
    public func entry() -> CaptureEntry {
        var text: String
        if raw.cut {
            let head = OutputCleaner.clean(raw.head)
            // The tail starts mid-line, maybe mid-sequence: start it at a line.
            var tailBytes = PromptFiller.strip(raw.tail)
            if let newline = tailBytes.firstIndex(of: 0x0A) { tailBytes.removeSubrange(...newline) }
            let tail = OutputCleaner.clean(tailBytes)
            text = head + "\n" + HeadTailText.marker(lines: 0) + "\n" + tail
        } else {
            text = OutputCleaner.clean(PromptFiller.strip(raw.head + raw.tail))
        }
        let first = HeadTailText.cap(text, maxBytes: 2 * CaptureEntry.maxOutputBytes)
        let redacted = SecretRedaction.redact(first.text)
        let final = HeadTailText.cap(redacted, maxBytes: CaptureEntry.maxOutputBytes)
        return CaptureEntry(
            command: SecretRedaction.redact(command),
            status: status,
            startedAt: startedAt,
            endedAt: endedAt,
            cwd: cwd ?? CaptureEntry.unknownFolder,
            output: final.text,
            truncated: raw.cut || first.cut || final.cut,
            bytes: raw.total
        )
    }
}
