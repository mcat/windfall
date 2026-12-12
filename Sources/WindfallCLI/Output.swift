import Darwin
import Foundation
import WindfallApp

/// Small helpers for writing to stdout and stderr.
enum Output {
    static func out(_ text: String) {
        FileHandle.standardOutput.write(Data(text.utf8))
    }

    static func err(_ text: String) {
        FileHandle.standardError.write(Data(text.utf8))
    }

    /// True when `arguments` ask for `--emit` before any `--`.
    static func emitRequested(_ arguments: [String]) -> Bool {
        arguments.prefix { $0 != "--" }.contains("--emit")
    }

    /// Keeps the real stdout for `emit(_:)` alone and sends everything else
    /// written to stdout to stderr from now on. Call it once, first thing.
    ///
    /// Under `--emit`, stdout carries only an approved command, and the zsh
    /// `wf` function runs whatever it gets there. So no other text, whichever
    /// command prints it (help, an explanation, a brief answer), can reach it.
    static func reserveStandardOutputForCommands() {
        commandOutput.reserve()
    }

    /// Writes what an `EmitAction` puts on stdout: the approved command or
    /// nothing. The only writer of the real stdout under `--emit`.
    static func emit(_ action: EmitAction) {
        commandOutput.write(action.standardOutput)
    }

    private static let commandOutput = CommandOutput()

    /// True when stdin is a pipe or a file rather than a terminal or nothing.
    static var stdinHasData: Bool {
        guard isatty(STDIN_FILENO) == 0 else { return false }
        var info = stat()
        guard fstat(STDIN_FILENO, &info) == 0 else { return false }
        let type = info.st_mode & S_IFMT
        return type == S_IFIFO || type == S_IFREG || type == S_IFSOCK
    }

    /// True when stdin has data, or has reached its end, within `milliseconds`.
    /// Keeps windfall from hanging on a pipe that is open but silent, as some
    /// tool runners leave it.
    static func stdinReady(milliseconds: Int32) -> Bool {
        guard stdinHasData else { return false }
        var fd = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        return poll(&fd, 1, milliseconds) > 0
    }

    /// Seconds with one decimal, e.g. "1.4 s".
    static func seconds(_ duration: Duration) -> String {
        String(format: "%.1f s", duration.secondsValue)
    }
}

extension Duration {
    /// The duration as floating-point seconds.
    var secondsValue: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}

/// Collects lines from a @Sendable callback, such as recipe loading warnings.
final class LineSink: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []

    var lines: [String] { lock.withLock { items } }

    func append(_ line: String) { lock.withLock { items.append(line) } }
}

/// The file descriptor approved commands go to: a copy of the real stdout
/// once `reserve` ran, else stdout itself.
private final class CommandOutput: @unchecked Sendable {
    private let lock = NSLock()
    private var fd = STDOUT_FILENO

    func reserve() {
        lock.withLock {
            guard fd == STDOUT_FILENO else { return }
            let saved = dup(STDOUT_FILENO)
            guard saved >= 0 else { return }
            // Commands windfall starts (lint, a rerun, pbcopy) must not inherit it.
            _ = fcntl(saved, F_SETFD, FD_CLOEXEC)
            dup2(STDERR_FILENO, STDOUT_FILENO)
            fd = saved
        }
    }

    func write(_ text: String) {
        lock.withLock {
            let bytes = Array(text.utf8)
            var offset = 0
            while offset < bytes.count {
                let n = bytes.withUnsafeBytes { Darwin.write(fd, $0.baseAddress! + offset, bytes.count - offset) }
                if n < 0, errno == EINTR { continue }
                if n <= 0 { return }
                offset += n
            }
        }
    }
}
