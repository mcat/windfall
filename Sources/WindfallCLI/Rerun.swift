import Darwin
import Foundation
import WindfallApp
import WindfallCapture
import WindfallKit

/// Runs an allowlisted read-only command again to read what it prints, after
/// the user said yes. Its stdout and stderr are read together, as on a
/// terminal, with stdin closed, no pager and a time limit.
enum Rerun {
    /// Seconds before the command is stopped.
    static let timeLimit: TimeInterval = 10
    /// Bytes read before the command is stopped.
    static let maxBytes = 512 * 1024

    struct Result: Sendable {
        var output: String
        /// Nil when windfall stopped it.
        var status: Int32?
        /// True when bytes were left out because the output was too long.
        var cut: Bool
        /// True when it was stopped at the time limit.
        var timedOut = false
    }

    /// The answer to the rerun question.
    enum Answer: Sendable, Equatable {
        case yes
        /// n, Enter or any other key: answer without the output.
        case no
        /// Ctrl-C, Esc, Ctrl-D or q: stop here, as the panel's cancel does.
        case cancel
    }

    /// Asks "rerun `command` to read its output? [y/N/q]" on the terminal.
    /// `.no` when there is no terminal.
    static func ask(_ command: String) -> Answer {
        guard let tty = PlainTTY() else { return .no }
        let shown = TerminalSize.fit(TerminalText.visible(command), width: max(20, TerminalSize.columns() - 38))
        let answer = answer(forKey: tty.readKey(after: "rerun \(shown) to read its output? [y/N/q] "))
        switch answer {
        case .yes: tty.write("y\n")
        case .no: tty.write("n\n")
        case .cancel: tty.write("\r\u{1B}[2K")
        }
        return answer
    }

    /// What a key means at the rerun question. Nil (no terminal) is a no.
    static func answer(forKey key: UInt8?) -> Answer {
        switch key {
        case UInt8(ascii: "y"), UInt8(ascii: "Y"): .yes
        case 3, 4, 27, UInt8(ascii: "q"), UInt8(ascii: "Q"): .cancel
        default: .no
        }
    }

    /// Runs `command` with `zsh -f -c` in `cwd`, for at most `timeLimit`
    /// seconds. Nil when it could not start, or holds a NUL that zsh cannot be given.
    static func run(
        _ command: String, cwd: String, environment: [String: String] = ProcessInfo.processInfo.environment,
        timeLimit: TimeInterval = Rerun.timeLimit
    ) -> Result? {
        guard !command.unicodeScalars.contains("\u{0}") else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-f", "-c", command]
        process.currentDirectoryURL = URL(fileURLWithPath: cwd)
        var env = environment
        for key in ["WINDFALL_LAST_COMMAND", "WINDFALL_LAST_STATUS", "WINDFALL_OUTCOME_ID",
                    "WINDFALL_SHELL_NAMES", "WINDFALL_RUN_AT_PROMPT"] {
            env.removeValue(forKey: key)
        }
        env["PAGER"] = "cat"
        env["GIT_PAGER"] = "cat"
        env["TERM"] = "dumb"
        env["NO_COLOR"] = "1"
        process.environment = env
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }

        // Stop a command that runs too long, even while it prints nothing.
        let stopped = Flag()
        DispatchQueue.global().asyncAfter(deadline: .now() + timeLimit) {
            if process.isRunning {
                stopped.set()
                process.terminate()
            }
        }
        let reader = pipe.fileHandleForReading
        var bytes = RawOutput(limit: maxBytes / 2)
        var cut = false
        while true {
            let data = reader.availableData
            if data.isEmpty { break }
            data.withUnsafeBytes { bytes.append($0.bindMemory(to: UInt8.self)) }
            if bytes.total > maxBytes {
                cut = true
                process.terminate()
                break
            }
        }
        process.waitUntilExit()
        let text = OutputCleaner.clean(bytes.cut ? bytes.head + Array("\n".utf8) + bytes.tail : bytes.head + bytes.tail)
        let capped = HeadTailText.cap(SecretRedaction.redact(text), maxBytes: CaptureEntry.maxOutputBytes)
        let status = process.terminationReason == .exit ? process.terminationStatus : 128 + process.terminationStatus
        let timedOut = stopped.isSet
        return Result(output: capped.text, status: cut || timedOut ? nil : status, cut: cut || capped.cut || bytes.cut, timedOut: timedOut)
    }
}

/// A flag set from another thread.
final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}

/// The controlling terminal, for one question and one key.
final class PlainTTY {
    let fd: Int32

    init?() {
        fd = open("/dev/tty", O_RDWR | O_NOCTTY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        guard isatty(fd) != 0 else {
            close(fd)
            return nil
        }
    }

    deinit { close(fd) }

    func write(_ text: String) {
        let bytes = Array(text.utf8)
        var offset = 0
        while offset < bytes.count {
            let n = bytes.withUnsafeBytes { Darwin.write(fd, $0.baseAddress! + offset, bytes.count - offset) }
            if n < 0, errno == EINTR { continue }
            if n <= 0 { return }
            offset += n
        }
    }

    /// Writes `prompt`, then reads one key with echo and signal keys off, so
    /// Ctrl-C arrives as byte 3. Keys typed before the question are dropped
    /// (TCSAFLUSH), so the start of the next command cannot answer it. The
    /// switch happens before the prompt is written: a key pressed as soon
    /// as the prompt shows is kept, not echoed and then flushed. The mode is
    /// always put back.
    func readKey(after prompt: String) -> UInt8? {
        var original = termios()
        guard tcgetattr(fd, &original) == 0 else {
            write(prompt)
            return nil
        }
        var raw = original
        raw.c_lflag &= ~tcflag_t(ICANON | ECHO | ISIG | IEXTEN)
        withUnsafeMutableBytes(of: &raw.c_cc) { cc in
            cc[Int(VMIN)] = 1
            cc[Int(VTIME)] = 0
        }
        tcsetattr(fd, TCSAFLUSH, &raw)
        defer { tcsetattr(fd, TCSANOW, &original) }
        write(prompt)
        var byte: UInt8 = 0
        while true {
            let n = read(fd, &byte, 1)
            if n == 1 { return byte }
            if n < 0, errno == EINTR { continue }
            return nil
        }
    }
}
