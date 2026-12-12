import Darwin

/// Puts the user's terminal in raw mode for `windfall shell` and makes sure
/// it comes back, on every way out:
/// - a normal return calls `restore()`;
/// - `exit()` runs an atexit handler;
/// - a crash (SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGABRT, SIGFPE, SIGSYS)
///   restores the mode in the signal handler, deletes the files given to
///   `removeOnCrash` (the session's captured output), then dies of the same
///   signal, so a crash report is still written. The shell inside ends with
///   it, as when a terminal window closes;
/// - SIGHUP and SIGTERM are handled by `PtyProxy`, which restores too.
///
/// Only SIGKILL of windfall itself cannot be caught. The shell that started
/// it then gets the terminal back; zsh resets the mode at its next prompt,
/// and `stty sane` does it by hand.
public enum TerminalMode {
    nonisolated(unsafe) private static var savedFD: Int32 = -1
    nonisolated(unsafe) private static var saved = termios()
    nonisolated(unsafe) private static var handlersInstalled = false
    // Paths for the crash handler, prepared beforehand: it may only call async-signal-safe functions.
    nonisolated(unsafe) private static var crashFiles: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
    nonisolated(unsafe) private static var crashFileCount = 0
    nonisolated(unsafe) private static var crashFolder: UnsafeMutablePointer<CChar>?

    /// Files to delete, then a folder to remove, if windfall crashes while the
    /// terminal is in raw mode. Call once, before `enterRaw`.
    public static func removeOnCrash(files: [String], folder: String) {
        // Create the shared gate now: its lazy init must not run inside a signal handler.
        _ = CrashGate.shared
        let list = UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>.allocate(capacity: max(1, files.count))
        for (index, file) in files.enumerated() { list[index] = strdup(file) }
        crashFiles = list
        crashFileCount = files.count
        crashFolder = strdup(folder)
    }

    /// Deletes the files from `removeOnCrash`. Async-signal-safe.
    static func removeCrashFiles() {
        if let list = crashFiles {
            var index = 0
            while index < crashFileCount {
                if let path = list[index] { unlink(path) }
                index += 1
            }
        }
        if let folder = crashFolder { rmdir(folder) }
    }

    /// The terminal's current mode, or nil when `fd` is not a terminal.
    public static func current(_ fd: Int32) -> termios? {
        var mode = termios()
        return tcgetattr(fd, &mode) == 0 ? mode : nil
    }

    /// Saves the mode of `fd`, then switches it to raw: no echo, no line
    /// editing, no signal keys, no output processing. Keys typed before the
    /// switch are kept (TCSANOW, not TCSAFLUSH).
    public static func enterRaw(_ fd: Int32) -> Bool {
        guard let original = current(fd) else { return false }
        saved = original
        savedFD = fd
        installHandlers()
        return applyRaw()
    }

    /// Applies raw mode again, as after SIGCONT, when another program may have changed it.
    @discardableResult
    public static func applyRaw() -> Bool {
        guard savedFD >= 0 else { return false }
        var raw = saved
        cfmakeraw(&raw)
        withUnsafeMutableBytes(of: &raw.c_cc) { cc in
            cc[Int(VMIN)] = 1
            cc[Int(VTIME)] = 0
        }
        return tcsetattr(savedFD, TCSANOW, &raw) == 0
    }

    /// Puts the saved mode back. Safe to call more than once and from a signal handler.
    public static func restore() {
        guard savedFD >= 0 else { return }
        var mode = saved
        tcsetattr(savedFD, TCSANOW, &mode)
    }

    /// Stops restoring, once the terminal is no longer ours to manage.
    public static func forget() {
        savedFD = -1
    }

    /// The mode saved by `enterRaw`, for starting the shell's own terminal with it.
    public static var savedMode: termios? { savedFD >= 0 ? saved : nil }

    private static func installHandlers() {
        guard !handlersInstalled else { return }
        handlersInstalled = true
        atexit { TerminalMode.restore() }
        for sig in [SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGABRT, SIGFPE, SIGSYS] {
            var action = sigaction()
            action.__sigaction_u.__sa_handler = { sig in
                TerminalMode.restore()
                CrashGate.shared.enterDying()
                TerminalMode.removeCrashFiles()
                signal(sig, SIG_DFL)
                raise(sig)
            }
            sigemptyset(&action.sa_mask)
            action.sa_flags = SA_RESETHAND
            sigaction(sig, &action, nil)
        }
    }
}
