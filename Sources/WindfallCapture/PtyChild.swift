import Darwin

/// A program running on a new pseudo-terminal, as the session leader with
/// that terminal as its controlling terminal, so job control works in it.
public struct PtyChild: Sendable {
    public let pid: pid_t
    /// The master side: what the program writes is read here, and bytes
    /// written here are its keyboard input.
    public let master: Int32

    /// Why a program could not be started.
    public struct Failure: Error, CustomStringConvertible {
        public var description: String
    }

    /// Starts `path` with `arguments` (arguments[0] is its name) and
    /// `environment` on a new pty with the given mode and size.
    ///
    /// Everything the child needs is allocated before `forkpty`; after the
    /// fork the child only resets signals and calls `execve`, which are
    /// async-signal-safe, so the fork is safe in a threaded process.
    public static func spawn(path: String, arguments: [String], environment: [String: String], mode: termios?, size: winsize) throws(Failure) -> PtyChild {
        let argv = CStringArray(arguments)
        let envp = CStringArray(environment.map { "\($0.key)=\($0.value)" }.sorted())
        let cPath = CStringArray([path])
        defer {
            argv.free()
            envp.free()
            cPath.free()
        }

        var master: Int32 = -1
        var termMode = mode ?? termios()
        var windowSize = size
        let pid: pid_t = mode == nil
            ? forkpty(&master, nil, nil, &windowSize)
            : forkpty(&master, nil, &termMode, &windowSize)
        if pid < 0 {
            throw Failure(description: "could not open a pseudo-terminal: \(String(cString: strerror(errno)))")
        }
        if pid == 0 {
            // The child. Signals windfall ignores would stay ignored across
            // exec (a SIGPIPE ignored here breaks `yes | head`), so put every
            // one back to its default and unblock them all.
            var sig: Int32 = 1
            while sig < NSIG {
                signal(sig, SIG_DFL)
                sig += 1
            }
            var empty = sigset_t()
            sigemptyset(&empty)
            sigprocmask(SIG_SETMASK, &empty, nil)
            execve(cPath.pointers[0], argv.pointers, envp.pointers)
            _exit(127)
        }
        let flags = fcntl(master, F_GETFL)
        _ = fcntl(master, F_SETFL, flags | O_NONBLOCK)
        _ = fcntl(master, F_SETFD, FD_CLOEXEC)
        return PtyChild(pid: pid, master: master)
    }
}

/// A NULL-terminated array of C strings, allocated up front.
struct CStringArray {
    let pointers: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>
    let count: Int

    init(_ strings: [String]) {
        count = strings.count
        pointers = .allocate(capacity: strings.count + 1)
        for (index, string) in strings.enumerated() { pointers[index] = strdup(string) }
        pointers[strings.count] = nil
    }

    func free() {
        for index in 0..<count { Darwin.free(pointers[index]) }
        pointers.deallocate()
    }
}
