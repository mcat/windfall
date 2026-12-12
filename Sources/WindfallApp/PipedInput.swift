import Darwin
import Foundation

/// Text piped into windfall, kept so it can be both read as context and passed
/// on to the approved command. Without this, `printf 'a\nb\n' | wf count the
/// lines` would run `wc -l` on an empty stdin, because windfall already read it.
public final class PipedInput: Sendable {
    /// Every byte read, up to the cap.
    public let data: Data
    /// True when stdin reached its end within the cap, so `data` is all of it.
    public let isComplete: Bool

    public init(data: Data, isComplete: Bool) {
        self.data = data
        self.isComplete = isComplete
    }

    /// The input as text for the context excerpt, or nil when it is empty.
    public var text: String? {
        data.isEmpty ? nil : String(decoding: data, as: UTF8.self)
    }

    /// Reads stdin until its end or until `capBytes`. Returns nil when stdin is a terminal.
    /// Input over the cap stays unread in stdin and is copied to the command later.
    public static func readStandardInput(capBytes: Int = 32 << 20) -> PipedInput? {
        guard isatty(STDIN_FILENO) == 0 else { return nil }
        var data = Data()
        var complete = false
        while data.count < capBytes {
            guard let chunk = try? FileHandle.standardInput.read(upToCount: min(64 << 10, capBytes - data.count)),
                  !chunk.isEmpty else {
                complete = true
                break
            }
            data.append(chunk)
        }
        return PipedInput(data: data, isComplete: complete)
    }

    /// Writes the saved bytes, then whatever is still unread in stdin, to `fd`,
    /// and closes it. Runs on a background thread so a command that never reads
    /// its input does not block windfall.
    func feed(to fd: Int32) {
        _ = fcntl(fd, F_SETNOSIGPIPE, 1)
        let thread = Thread { [self] in
            defer { close(fd) }
            guard Self.writeAll(data, to: fd) else { return }
            guard !isComplete else { return }
            var buffer = [UInt8](repeating: 0, count: 64 << 10)
            while true {
                let count = read(STDIN_FILENO, &buffer, buffer.count)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { return }
                guard Self.writeAll(Data(buffer[0..<count]), to: fd) else { return }
            }
        }
        thread.start()
    }

    private static func writeAll(_ data: Data, to fd: Int32) -> Bool {
        data.withUnsafeBytes { raw -> Bool in
            guard var pointer = raw.baseAddress else { return true }
            var left = raw.count
            while left > 0 {
                let written = write(fd, pointer, left)
                if written < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                left -= written
                pointer += written
            }
            return true
        }
    }
}
