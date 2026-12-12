import Darwin

/// Copies bytes between the user's terminal and a shell on a pty, unchanged
/// and in order, and shows every chunk of the shell's output to a recorder
/// after it has been written to the terminal.
///
/// One thread, one `poll` loop. Keystrokes go to the shell as soon as they
/// arrive. Writes to the shell are non-blocking and buffered, so a shell that
/// is busy printing never deadlocks against a large paste. Window size
/// changes are passed on; SIGCONT puts raw mode back; SIGHUP and SIGTERM end
/// the session the way closing a terminal would.
public final class PtyProxy {
    let child: PtyChild
    let input: Int32
    let output: Int32
    let recorder: CaptureRecorder?

    /// Input not yet accepted by the shell. Reading from the terminal pauses above this.
    static let maxPendingInput = 1 << 20
    static let chunkSize = 64 * 1024

    public init(child: PtyChild, input: Int32 = STDIN_FILENO, output: Int32 = STDOUT_FILENO, recorder: CaptureRecorder?) {
        self.child = child
        self.input = input
        self.output = output
        self.recorder = recorder
    }

    /// Runs until the shell exits or the session is hung up, and returns the
    /// status windfall should exit with: the shell's own, or 128 + signal.
    public func run() -> Int32 {
        let signals = SignalPipe.install([SIGWINCH, SIGCHLD, SIGHUP, SIGTERM, SIGCONT])
        defer { SignalPipe.uninstall() }
        // Signals that must not end windfall while it owns the terminal.
        for sig in [SIGINT, SIGQUIT, SIGTSTP, SIGTTIN, SIGTTOU, SIGPIPE] { signal(sig, SIG_IGN) }
        resize()

        var pending: [UInt8] = []
        var pendingStart = 0
        var buffer = [UInt8](repeating: 0, count: Self.chunkSize)
        var inputOpen = true
        var exitStatus: Int32?
        var hangup: Int32?
        var drainDeadline: UInt64 = 0

        loop: while true {
            let hasPending = pendingStart < pending.count
            var fds = [
                pollfd(fd: child.master, events: Int16(POLLIN) | (hasPending ? Int16(POLLOUT) : 0), revents: 0),
                pollfd(fd: inputOpen && pending.count - pendingStart < Self.maxPendingInput ? input : -1, events: Int16(POLLIN), revents: 0),
                pollfd(fd: signals, events: Int16(POLLIN), revents: 0),
            ]
            // After the shell exits, keep reading only what it left behind.
            let timeout: Int32 = exitStatus == nil ? -1 : 20
            let ready = poll(&fds, 3, timeout)
            if ready < 0 {
                if errno == EINTR { continue }
                break
            }
            if ready == 0 {
                if exitStatus != nil { break }
                continue
            }

            if fds[2].revents & Int16(POLLIN) != 0 {
                for sig in SignalPipe.drain(signals) {
                    switch sig {
                    case SIGWINCH: resize()
                    case SIGCONT:
                        TerminalMode.applyRaw()
                        resize()
                    case SIGCHLD:
                        if exitStatus == nil, let status = reap(block: false) {
                            exitStatus = status
                            drainDeadline = Self.now() + 200_000_000
                        }
                    case SIGHUP, SIGTERM:
                        hangup = sig
                        break loop
                    default: break
                    }
                }
            }

            if fds[0].revents & Int16(POLLIN | POLLHUP | POLLERR) != 0 {
                let count = read(child.master, &buffer, Self.chunkSize)
                if count > 0 {
                    guard writeAll(output, buffer, count: count) else {
                        hangup = SIGHUP
                        break loop
                    }
                    buffer.withUnsafeBufferPointer { recorder?.consume(UnsafeBufferPointer(rebasing: $0[0..<count])) }
                } else if count == 0 || (errno != EAGAIN && errno != EINTR) {
                    // Every process on the pty closed it: the shell is gone.
                    break loop
                }
            }

            if fds[0].revents & Int16(POLLOUT) != 0, hasPending {
                flushPending(&pending, &pendingStart)
            }

            if fds[1].revents & Int16(POLLIN | POLLHUP | POLLERR) != 0 {
                let count = read(input, &buffer, Self.chunkSize)
                if count > 0 {
                    pending.append(contentsOf: buffer[0..<count])
                    flushPending(&pending, &pendingStart)
                } else if count == 0 || (errno != EAGAIN && errno != EINTR) {
                    // The terminal went away.
                    inputOpen = false
                    hangup = SIGHUP
                    break loop
                }
            }

            if exitStatus != nil, Self.now() > drainDeadline { break }
        }

        if let hangup {
            kill(child.pid, SIGHUP)
            if hangup == SIGTERM { kill(child.pid, SIGTERM) }
        }
        let status = exitStatus ?? reap(block: true) ?? 128 + (hangup ?? SIGHUP)
        close(child.master)
        return hangup.map { 128 + $0 } ?? status
    }

    /// Passes the terminal's size on to the shell's pty, which tells the
    /// programs running there with SIGWINCH.
    func resize() {
        var size = winsize()
        guard ioctl(input, TIOCGWINSZ, &size) == 0, size.ws_row > 0, size.ws_col > 0 else { return }
        _ = ioctl(child.master, TIOCSWINSZ, &size)
    }

    /// The shell's exit status once it has exited; nil while it runs.
    /// With `block`, waits up to a second, then hangs it up.
    func reap(block: Bool) -> Int32? {
        var status: Int32 = 0
        var tries = 0
        while true {
            let result = waitpid(child.pid, &status, WNOHANG)
            if result == child.pid { return Self.exitCode(status) }
            if result < 0, errno != EINTR { return nil }
            guard block else { return nil }
            tries += 1
            if tries == 50 { kill(child.pid, SIGHUP) }
            if tries > 100 { return nil }
            usleep(20_000)
        }
    }

    /// Writes as much pending input as the shell takes now.
    func flushPending(_ pending: inout [UInt8], _ start: inout Int) {
        while start < pending.count {
            let written = pending.withUnsafeBytes { write(child.master, $0.baseAddress! + start, pending.count - start) }
            if written > 0 {
                start += written
            } else {
                if written < 0, errno == EINTR { continue }
                break
            }
        }
        if start == pending.count {
            pending.removeAll(keepingCapacity: true)
            start = 0
        } else if start > Self.chunkSize {
            pending.removeFirst(start)
            start = 0
        }
    }

    /// Writes all `count` bytes, waiting when the terminal is busy. False when it is gone.
    func writeAll(_ fd: Int32, _ bytes: [UInt8], count: Int) -> Bool {
        var offset = 0
        while offset < count {
            let written = bytes.withUnsafeBytes { write(fd, $0.baseAddress! + offset, count - offset) }
            if written > 0 {
                offset += written
            } else if written < 0, errno == EINTR {
                continue
            } else if written < 0, errno == EAGAIN {
                var wait = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                _ = poll(&wait, 1, 100)
            } else {
                return false
            }
        }
        return true
    }

    /// Decodes a waitpid status the way shells do.
    static func exitCode(_ status: Int32) -> Int32 {
        let signal = status & 0x7f
        return signal == 0 ? (status >> 8) & 0xff : 128 + signal
    }

    static func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_MONOTONIC) }
}

/// Turns signals into bytes on a pipe, so the poll loop handles them in order.
enum SignalPipe {
    nonisolated(unsafe) static var writeEnd: Int32 = -1
    nonisolated(unsafe) static var readEnd: Int32 = -1
    nonisolated(unsafe) static var installed: [Int32] = []

    /// Installs handlers for `signals` and returns the pipe's read end.
    static func install(_ signals: [Int32]) -> Int32 {
        var ends: [Int32] = [-1, -1]
        pipe(&ends)
        for fd in ends {
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
            _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        }
        readEnd = ends[0]
        writeEnd = ends[1]
        installed = signals
        for sig in signals {
            var action = sigaction()
            action.__sigaction_u.__sa_handler = { sig in
                let saved = errno
                var byte = UInt8(truncatingIfNeeded: sig)
                _ = write(SignalPipe.writeEnd, &byte, 1)
                errno = saved
            }
            sigemptyset(&action.sa_mask)
            action.sa_flags = SA_RESTART
            sigaction(sig, &action, nil)
        }
        return readEnd
    }

    /// The signals that arrived since the last call.
    static func drain(_ fd: Int32) -> [Int32] {
        var bytes = [UInt8](repeating: 0, count: 64)
        var signals: [Int32] = []
        while true {
            let count = read(fd, &bytes, bytes.count)
            guard count > 0 else { break }
            signals.append(contentsOf: bytes[0..<count].map(Int32.init))
        }
        return signals
    }

    static func uninstall() {
        for sig in installed { signal(sig, SIG_DFL) }
        installed = []
        close(readEnd)
        close(writeEnd)
        readEnd = -1
        writeEnd = -1
    }
}
