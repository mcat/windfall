import Darwin
import Foundation
import WindfallKit

/// A small spinner while the model works, on stderr or on the terminal.
/// Silent when that is not a terminal.
public final class Spinner: @unchecked Sendable {
    private static let frames = Glyphs.spinnerFrames

    private let lock = NSLock()
    private let enabled: Bool
    private let fd: Int32
    private let ownsFD: Bool
    private var message: String
    private var frame = 0
    private var timer: DispatchSourceTimer?
    private var interruptTrap: SignalTrap?

    /// A spinner on stderr showing `message`. Pass `enabled: false` to make every call a no-op.
    /// The message may name a command, so its control characters are shown, not sent.
    public init(message: String = "thinking", enabled: Bool = isatty(STDERR_FILENO) != 0) {
        self.message = TerminalText.visible(message)
        self.enabled = enabled
        self.fd = STDERR_FILENO
        self.ownsFD = false
    }

    /// A spinner drawn on /dev/tty, for `windfall --emit`, whose stderr may be
    /// redirected. A no-op when there is no terminal.
    public static func onTerminal(_ message: String = "thinking") -> Spinner {
        Spinner(message: message, fd: open("/dev/tty", O_WRONLY | O_NOCTTY))
    }

    private init(message: String, fd: Int32) {
        self.message = TerminalText.visible(message)
        self.enabled = fd >= 0 && isatty(fd) != 0
        self.fd = fd
        self.ownsFD = fd >= 0
    }

    deinit {
        if ownsFD { close(fd) }
    }

    /// Starts drawing. Safe to call more than once.
    public func start() {
        guard enabled else { return }
        lock.withLock {
            guard timer == nil else { return }
            let t = DispatchSource.makeTimerSource(queue: .global(qos: .userInteractive))
            t.schedule(deadline: .now(), repeating: .milliseconds(80))
            t.setEventHandler { [weak self] in self?.tick() }
            timer = t
            t.resume()
            // Ctrl-C while the model works: clear the spinner line before exiting.
            let fd = fd
            interruptTrap = SignalTrap([SIGINT, SIGTERM]) { _ in Self.write("\r\u{1B}[2K", to: fd) }
        }
    }

    /// Changes the text next to the spinner.
    public func update(_ text: String) {
        let shown = TerminalText.visible(text)
        lock.withLock { message = shown }
    }

    /// Stops and clears the spinner line.
    public func stop() {
        guard enabled else { return }
        lock.withLock {
            timer?.cancel()
            timer = nil
            interruptTrap?.cancel()
            interruptTrap = nil
            Self.write("\r\u{1B}[2K", to: fd)
        }
    }

    private func tick() {
        lock.withLock {
            guard timer != nil else { return }
            let glyph = Self.frames[frame % Self.frames.count]
            frame += 1
            Self.write("\r\u{1B}[2K" + Self.line(glyph: glyph, message: message, columns: Self.columns(of: fd)), to: fd)
        }
    }

    /// What one tick draws: the glyph and the message, cut so it stays on
    /// one row of a terminal `columns` wide (0 for unknown leaves it whole).
    /// Each tick clears one row only, so a line that wrapped would leave a
    /// row behind every 80 ms.
    static func line(glyph: String, message: String, columns: Int) -> String {
        guard columns > 0 else { return "\(glyph) \(message)" }
        let glyphWidth = TerminalUI.widthRange(glyph[...]).upperBound
        // One column spare, so the line is never exactly as wide as the terminal.
        let room = columns - glyphWidth - 2
        return "\(glyph) " + TerminalSize.fit(message, columns: max(0, room))
    }

    /// Columns of the terminal behind `fd`, or 0 when unknown.
    private static func columns(of fd: Int32) -> Int {
        var size = winsize()
        guard ioctl(fd, TIOCGWINSZ, &size) == 0 else { return 0 }
        return Int(size.ws_col)
    }

    private static func write(_ text: String, to fd: Int32) {
        let bytes = Array(text.utf8)
        bytes.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let n = Darwin.write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                if n < 0, errno == EINTR { continue }
                if n <= 0 { return }
                offset += n
            }
        }
    }
}

extension AgentProgress {
    /// Short text for the spinner, e.g. "asking fm/pcc".
    public var label: String {
        switch self {
        case .retrieving: "finding examples"
        case .generating(let attempt, let generator): attempt == 1 ? "thinking (\(generator))" : "trying again (\(generator))"
        case .validating: "checking the command"
        case .retrying(let errors): errors == 1 ? "fixing 1 problem" : "fixing \(errors) problems"
        case .escalating(let name): "asking \(name)"
        case .assessing: "assessing risk"
        }
    }
}
