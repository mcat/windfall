import Darwin
import Foundation

/// Starts processes with posix_spawn, in a new session and process group, with
/// default signal handling and only the three standard descriptors inherited.
enum Spawner {
    /// What to start and how.
    struct Options {
        var executable: String
        /// argv, including argv[0].
        var arguments: [String]
        /// The whole environment, as `NAME=value` strings.
        var environment: [String]
        /// Working folder, or nil to inherit this process's.
        var directory: String?
        /// File for stdin, or nil for /dev/null.
        var stdinPath: String?
        /// Pipe stdout and stderr back to the caller; otherwise both go to /dev/null.
        var captureOutput = true
    }

    /// A started process and the read ends of its output pipes (-1 when not captured).
    struct Child {
        var pid: Int32
        var stdout: Int32
        var stderr: Int32
    }

    struct SpawnError: Error, CustomStringConvertible {
        var description: String
    }

    static func spawn(_ options: Options) throws -> Child {
        var outPipe: [Int32] = [-1, -1]
        var errPipe: [Int32] = [-1, -1]
        if options.captureOutput {
            guard pipe(&outPipe) == 0 else { throw SpawnError(description: "pipe failed: \(errnoText())") }
            guard pipe(&errPipe) == 0 else {
                close(outPipe[0]); close(outPipe[1])
                throw SpawnError(description: "pipe failed: \(errnoText())")
            }
            // Close-on-exec right away, so a process another thread starts
            // cannot inherit a write end and hold the pipe open.
            for fd in outPipe + errPipe { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }
        }
        defer {
            // The child has its copies; the parent keeps only the read ends.
            if outPipe[1] >= 0 { close(outPipe[1]) }
            if errPipe[1] >= 0 { close(errPipe[1]) }
        }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, options.stdinPath ?? "/dev/null", O_RDONLY, 0)
        if options.captureOutput {
            posix_spawn_file_actions_adddup2(&actions, outPipe[1], 1)
            posix_spawn_file_actions_adddup2(&actions, errPipe[1], 2)
        } else {
            posix_spawn_file_actions_addopen(&actions, 1, "/dev/null", O_WRONLY, 0)
            posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)
        }
        if let directory = options.directory {
            posix_spawn_file_actions_addchdir(&actions, directory)
        }

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        let flags = POSIX_SPAWN_SETSID | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_CLOEXEC_DEFAULT
        posix_spawnattr_setflags(&attributes, Int16(flags))
        var all = sigset_t()
        sigfillset(&all)
        posix_spawnattr_setsigdefault(&attributes, &all)
        var none = sigset_t()
        sigemptyset(&none)
        posix_spawnattr_setsigmask(&attributes, &none)

        let argv = options.arguments.map { strdup($0) } + [nil]
        let envp = options.environment.map { strdup($0) } + [nil]
        defer {
            argv.forEach { free($0) }
            envp.forEach { free($0) }
        }
        var pid: pid_t = 0
        let result = posix_spawn(&pid, options.executable, &actions, &attributes, argv, envp)
        guard result == 0 else {
            for fd in [outPipe[0], errPipe[0]] where fd >= 0 { close(fd) }
            throw SpawnError(description: "cannot start \(options.executable): \(String(cString: strerror(result)))")
        }
        return Child(pid: pid, stdout: outPipe[0], stderr: errPipe[0])
    }

    /// True once `pid` has exited, without reaping it: while it stays a zombie
    /// its pid, and so its process group id, cannot be reused.
    static func hasExited(_ pid: Int32) -> Bool {
        var info = siginfo_t()
        let result = waitid(P_PID, id_t(pid), &info, WEXITED | WNOHANG | WNOWAIT)
        if result != 0 { return errno == ECHILD }
        return info.si_pid == pid
    }

    /// Reaps `pid`, waiting for it, and returns its wait status.
    static func reap(_ pid: Int32) -> Int32 {
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0 {
            if errno != EINTR { return -1 }
        }
        return status
    }

    static func errnoText() -> String {
        String(cString: strerror(errno))
    }
}

/// A decoded wait status.
struct WaitStatus: Equatable {
    /// The exit code, when the process exited normally.
    var code: Int32?
    /// The signal that ended the process.
    var signal: Int32?

    init(_ raw: Int32) {
        let low = raw & 0x7f
        if raw < 0 {
            code = nil
            signal = nil
        } else if low == 0 {
            code = (raw >> 8) & 0xff
            signal = nil
        } else {
            code = nil
            signal = low
        }
    }

    /// The status the way a shell reports it: the code, or 128 plus the signal.
    var shellStatus: Int32 {
        if let code { return code }
        if let signal { return 128 + signal }
        return -1
    }
}
