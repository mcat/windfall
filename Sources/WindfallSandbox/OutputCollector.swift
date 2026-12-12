import Darwin
import Foundation
import Synchronization

/// Captured stdout or stderr of a sandboxed command.
public struct CapturedOutput: Sendable, Equatable, Codable {
    /// The kept bytes as UTF-8, with invalid sequences replaced.
    public var text: String
    /// Every byte the command wrote, kept or not.
    public var bytes: Int
    /// True when ``bytes`` is more than was kept.
    public var truncated: Bool

    public init(text: String, bytes: Int, truncated: Bool) {
        self.text = text
        self.bytes = bytes
        self.truncated = truncated
    }

    public static let empty = CapturedOutput(text: "", bytes: 0, truncated: false)
}

/// Reads one pipe to its end on a dedicated thread, keeping at most `cap` bytes.
///
/// It keeps reading past the cap and drops the rest, so a command that writes
/// a lot never blocks on a full pipe. A dedicated thread, not a dispatch
/// queue, so a reader always starts even when many runs block at once.
final class OutputCollector: Sendable {
    private struct State {
        var data = Data()
        var total = 0
        var finished = false
    }

    private let state = Mutex(State())
    private let done = DispatchSemaphore(value: 0)
    private let cap: Int

    /// Starts reading `fd`, which the collector closes when the pipe ends.
    init(fd: Int32, cap: Int) {
        self.cap = max(0, cap)
        guard fd >= 0 else {
            state.withLock { $0.finished = true }
            done.signal()
            return
        }
        let thread = Thread { [self] in
            self.drain(fd)
        }
        thread.name = "windfall-sandbox-output"
        thread.start()
    }

    private func drain(_ fd: Int32) {
        let chunk = 64 * 1024
        var buffer = [UInt8](repeating: 0, count: chunk)
        while true {
            let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, chunk) }
            if count < 0, errno == EINTR { continue }
            if count <= 0 { break }
            state.withLock { state in
                state.total += count
                let room = cap - state.data.count
                if room > 0 { state.data.append(contentsOf: buffer.prefix(min(room, count))) }
            }
        }
        close(fd)
        state.withLock { $0.finished = true }
        done.signal()
    }

    /// Waits up to `timeout` seconds for the pipe to end. False when it is still open.
    func wait(timeout: Double) -> Bool {
        if state.withLock({ $0.finished }) { return true }
        return done.wait(timeout: .now() + timeout) == .success
    }

    /// What was read so far.
    var output: CapturedOutput {
        state.withLock { state in
            CapturedOutput(text: String(decoding: state.data, as: UTF8.self), bytes: state.total,
                           truncated: state.total > state.data.count)
        }
    }
}
