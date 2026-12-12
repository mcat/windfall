import Darwin
import WindfallKit

/// The controlling terminal, opened directly so stdin and stdout can stay pipes.
/// Every mode change is undone on return, and also on SIGINT or SIGTERM.
final class TTY {
    let fd: Int32

    /// Opens /dev/tty, or returns nil when there is no controlling terminal.
    init?() {
        let fd = open("/dev/tty", O_RDWR | O_NOCTTY)
        guard fd >= 0, isatty(fd) != 0 else {
            if fd >= 0 { close(fd) }
            return nil
        }
        self.fd = fd
    }

    deinit { close(fd) }

    /// Reads one byte with echo, line buffering and signal keys turned off,
    /// so Ctrl-C arrives as byte 3 instead of killing windfall.
    func readKey() -> UInt8? {
        readKey(after: "") { $0 }
    }

    /// Writes `prompt`, then reads keys until `accept` returns a value; nil
    /// at end of input. The mode switch drops keys typed before the prompt
    /// (TCSAFLUSH), and it happens before the prompt is written, so a key
    /// pressed as soon as the prompt shows is kept. The mode stays set for
    /// the whole loop, so a key right after an ignored one is kept too.
    func readKey<T>(after prompt: String, until accept: (UInt8) -> T?) -> T? {
        withMode({ t in
            t.c_lflag &= ~tcflag_t(ICANON | ECHO | ISIG | IEXTEN)
            t.c_iflag &= ~tcflag_t(IXON | ICRNL)
            setControl(&t, VMIN, 1)
            setControl(&t, VTIME, 0)
        }) {
            if !prompt.isEmpty { write(prompt) }
            var byte: UInt8 = 0
            while true {
                let n = read(fd, &byte, 1)
                if n < 0, errno == EINTR { continue }
                guard n == 1 else { return nil }
                if let value = accept(byte) { return value }
            }
        }
    }

    /// Writes `prompt`, then reads one line in normal cooked mode with echo,
    /// without the newline. As with `readKey(after:until:)`, the mode switch
    /// comes first, so the first letters typed after the prompt are kept.
    func readLine(after prompt: String = "") -> String? {
        withMode({ t in
            t.c_lflag |= tcflag_t(ICANON | ECHO | ISIG | ECHOE | ECHOK)
            t.c_iflag |= tcflag_t(ICRNL)
        }) {
            if !prompt.isEmpty { write(prompt) }
            var bytes: [UInt8] = []
            var byte: UInt8 = 0
            while true {
                let n = read(fd, &byte, 1)
                if n < 0, errno == EINTR { continue }
                if n <= 0 { return bytes.isEmpty ? nil : String(decoding: bytes, as: UTF8.self) }
                if byte == 10 { return String(decoding: bytes, as: UTF8.self) }
                bytes.append(byte)
            }
        }
    }

    /// Edits a single-line string in place on `/dev/tty` with `initial` pre-filled.
    /// Returns nil when cancelled with Ctrl-C, Ctrl-G, Esc or Ctrl-D on an empty line.
    func editLine(initial: String, prompt: String, promptWidth: Int, columns: Int) -> String? {
        withMode({ t in
            t.c_lflag &= ~tcflag_t(ICANON | ECHO | ISIG | IEXTEN)
            t.c_iflag &= ~tcflag_t(IXON | ICRNL)
            setControl(&t, VMIN, 1)
            setControl(&t, VTIME, 0)
        }) {
            var editor = LineEditor(initial)
            write(editor.render(prompt: prompt, promptWidth: promptWidth, columns: columns))
            while let byte = readByte() {
                let action: LineEditor.Action?
                switch byte {
                case 13, 10: action = .submit
                case 3, 7: action = .cancel
                case 1: action = .home
                case 2: action = .left
                case 4: action = .deleteOrCancel
                case 5: action = .end
                case 6: action = .right
                case 8, 127: action = .backspace
                case 11: action = .killEnd
                case 21: action = .killStart
                case 23: action = .killWord
                case 27: action = readEscapeAction()
                case 0x20...0x7E: action = .insert(Character(UnicodeScalar(byte)))
                case 0xC2...0xF4: action = readUTF8Insert(first: byte)
                default: action = nil
                }
                guard let action else { continue }
                if let outcome = editor.apply(action) {
                    switch outcome {
                    case .submitted(let text):
                        write("\n")
                        return text
                    case .cancelled:
                        write("\r\u{1B}[2K")
                        return nil
                    }
                }
                write(editor.render(prompt: prompt, promptWidth: promptWidth, columns: columns))
            }
            write("\r\u{1B}[2K")
            return nil
        }
    }

    private func readByte() -> UInt8? {
        var byte: UInt8 = 0
        while true {
            let n = read(fd, &byte, 1)
            if n < 0, errno == EINTR { continue }
            return n == 1 ? byte : nil
        }
    }

    private func hasPendingByte(milliseconds: Int32) -> Bool {
        var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        while true {
            let ready = poll(&pfd, 1, milliseconds)
            if ready < 0, errno == EINTR { continue }
            return ready > 0 && (pfd.revents & Int16(POLLIN)) != 0
        }
    }

    private func readEscapeAction() -> LineEditor.Action? {
        guard hasPendingByte(milliseconds: 25), let next = readByte() else { return .cancel }
        switch next {
        case UInt8(ascii: "b"), UInt8(ascii: "B"): return .wordLeft
        case UInt8(ascii: "f"), UInt8(ascii: "F"): return .wordRight
        case 8, 127: return .killWord
        case UInt8(ascii: "["), UInt8(ascii: "O"):
            var seq: [UInt8] = []
            while hasPendingByte(milliseconds: 25), let b = readByte() {
                seq.append(b)
                if (0x40...0x7E).contains(b) { break }
            }
            switch String(decoding: seq, as: UTF8.self) {
            case "D": return .left
            case "C": return .right
            case "H", "1~", "7~": return .home
            case "F", "4~", "8~": return .end
            case "3~": return .delete
            case "1;5D", "1;3D": return .wordLeft
            case "1;5C", "1;3C": return .wordRight
            default: return nil
            }
        default:
            return nil
        }
    }

    private func readUTF8Insert(first: UInt8) -> LineEditor.Action? {
        let needed: Int = first < 0xE0 ? 1 : (first < 0xF0 ? 2 : 3)
        var bytes = [first]
        for _ in 0..<needed {
            guard hasPendingByte(milliseconds: 25), let b = readByte() else { return nil }
            bytes.append(b)
        }
        let decoded = String(decoding: bytes, as: UTF8.self)
        guard decoded.count == 1, !decoded.contains("\u{FFFD}"),
              TerminalText.visible(decoded) == decoded, let ch = decoded.first else { return nil }
        return .insert(ch)
    }

    /// Writes text straight to the terminal.
    func write(_ text: String) {
        var bytes = Array(text.utf8)
        var offset = 0
        while offset < bytes.count {
            let n = bytes.withUnsafeMutableBytes { Darwin.write(fd, $0.baseAddress! + offset, $0.count - offset) }
            if n < 0, errno == EINTR { continue }
            if n <= 0 { return }
            offset += n
        }
    }

    private func withMode<T>(_ configure: (inout termios) -> Void, _ body: () -> T) -> T {
        var original = termios()
        guard tcgetattr(fd, &original) == 0 else { return body() }
        var changed = original
        configure(&changed)
        TTYRestore.arm(fd: fd, mode: original)
        tcsetattr(fd, TCSAFLUSH, &changed)
        defer {
            tcsetattr(fd, TCSAFLUSH, &original)
            TTYRestore.disarm()
        }
        return body()
    }
}

private func setControl(_ t: inout termios, _ index: Int32, _ value: cc_t) {
    withUnsafeMutableBytes(of: &t.c_cc) { $0[Int(index)] = value }
}

/// Restores the saved terminal mode from a signal handler. Only
/// async-signal-safe calls happen inside the handler.
enum TTYRestore {
    nonisolated(unsafe) private static var savedFD: Int32 = -1
    nonisolated(unsafe) private static var savedMode = termios()
    nonisolated(unsafe) private static var installed = false

    static func arm(fd: Int32, mode: termios) {
        savedMode = mode
        savedFD = fd
        guard !installed else { return }
        installed = true
        for sig in [SIGINT, SIGTERM, SIGHUP] {
            signal(sig) { sig in
                TTYRestore.restoreNow()
                signal(sig, SIG_DFL)
                raise(sig)
            }
        }
    }

    static func disarm() {
        savedFD = -1
    }

    static func restoreNow() {
        guard savedFD >= 0 else { return }
        var mode = savedMode
        tcsetattr(savedFD, TCSANOW, &mode)
    }
}
