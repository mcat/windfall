import Foundation

/// Follows the shell's marks in its output and collects each command's output.
///
/// The bytes between a `commandStart` and the next `commandEnd` belong to the
/// command. A `commandEnd` with no start before it, as precmd writes for the
/// first prompt or an empty line, is ignored. A second `commandStart` before
/// the end starts the output again. A command line that starts with a space
/// is not kept, as zsh's HIST_IGNORE_SPACE does for history. With a token,
/// only marks that carry it count (see `ShellMark`), and a folder reported
/// while a command runs is ignored: only the shell reports one, at the prompt.
///
/// Not thread-safe: `windfall shell` feeds it from its one I/O thread and
/// hands finished commands to `finished`, which should return quickly.
public final class CaptureRecorder {
    private var parser: MarkParser
    private var commandLine: String?
    private var folder: String?
    private var current: RawOutput?
    private var startedAt = Date()
    private let rawLimit: Int
    private let clock: @Sendable () -> Date
    private let finished: (PendingCapture) -> Void

    /// - Parameters:
    ///   - token: the session's mark token; nil accepts marks without one.
    ///   - rawLimit: raw bytes kept at each end of one command's output.
    ///   - finished: gets each finished command, on the caller's thread.
    public init(
        token: String? = nil, rawLimit: Int = 256 * 1024, clock: @escaping @Sendable () -> Date = Date.init,
        finished: @escaping (PendingCapture) -> Void
    ) {
        self.parser = MarkParser(token: token)
        self.rawLimit = rawLimit
        self.clock = clock
        self.finished = finished
    }

    /// True while a command is running and its output is being kept.
    public var capturing: Bool { current != nil }

    /// Reads one chunk of the shell's output.
    public func consume(_ chunk: UnsafeBufferPointer<UInt8>) {
        parser.feed(chunk, output: { [self] bytes in
            current?.append(bytes)
        }, mark: { [self] mark in
            handle(mark)
        })
    }

    public func consume(_ bytes: [UInt8]) {
        bytes.withUnsafeBufferPointer { consume($0) }
    }

    func handle(_ mark: ShellMark) {
        switch mark {
        case .commandLine(let line):
            commandLine = line
        case .workingDirectory(let path):
            guard current == nil else { return }
            folder = path
        case .commandStart:
            // A second start inside a command restarts its output, and takes
            // a new command line when one came with it. The `wf` function
            // uses this to mark where the approved command's own output begins.
            let line = commandLine ?? (current != nil ? pendingCommand : "")
            commandLine = nil
            guard !line.hasPrefix(" ") else {
                current = nil
                return
            }
            pendingCommand = line
            startFolder = folder
            current = RawOutput(limit: rawLimit)
            startedAt = clock()
        case .commandEnd(let status):
            guard let raw = current else { return }
            current = nil
            finished(PendingCapture(
                command: pendingCommand, status: status, startedAt: startedAt, endedAt: clock(), cwd: startFolder, raw: raw
            ))
        case .promptStart:
            current = nil
        }
    }

    /// The command line and folder of the command being captured.
    private var pendingCommand = ""
    private var startFolder: String?
}
