import Darwin
import Dispatch
import Foundation

/// Runs an approved command. Abstracted so the approval flow can be tested.
public protocol CommandRunning: Sendable {
    /// Runs `command` in `cwd` and returns its exit status.
    func run(_ command: String, cwd: String) -> Int32
}

/// Runs commands with `/bin/zsh -c`, sharing windfall's stdin, stdout and
/// stderr so the user sees live output. Ctrl-C reaches the child, not windfall.
public struct Runner: CommandRunning {
    /// Environment prefixes windfall uses for shell state; never inherited by child commands.
    static let privateEnvironmentPrefixes = [
        "WINDFALL_LAST_COMMAND=", "WINDFALL_LAST_STATUS=", "WINDFALL_OUTCOME_ID=",
        "WINDFALL_SHELL_NAMES=", "WINDFALL_RUN_AT_PROMPT=",
    ]

    public var shell: String
    /// Input windfall already read from its own stdin. When set, the command gets it
    /// on stdin, followed by anything still unread, instead of sharing windfall's stdin.
    public var input: PipedInput?

    public init(shell: String = "/bin/zsh", input: PipedInput? = nil) {
        self.shell = shell
        self.input = input
    }

    /// Exit status of the child, 128 + signal when it was killed by a signal,
    /// or 127 when it could not be started or holds a NUL.
    public func run(_ command: String, cwd: String) -> Int32 {
        // A C string ends at a NUL, so zsh would get only the part before it,
        // not the command that was shown and approved.
        guard !command.unicodeScalars.contains("\u{0}") else {
            FileHandle.standardError.write(Data("windfall: the command contains a NUL character (^@), so it did not run\n".utf8))
            return 127
        }
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addchdir(&actions, cwd)

        var inputPipe: [Int32] = [-1, -1]
        if input != nil, pipe(&inputPipe) == 0 {
            posix_spawn_file_actions_adddup2(&actions, inputPipe[0], STDIN_FILENO)
            posix_spawn_file_actions_addclose(&actions, inputPipe[0])
            posix_spawn_file_actions_addclose(&actions, inputPipe[1])
        }

        // windfall ignores SIGINT while the child runs; the child must not inherit that.
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        var defaults = sigset_t()
        sigemptyset(&defaults)
        sigaddset(&defaults, SIGINT)
        sigaddset(&defaults, SIGQUIT)
        sigaddset(&defaults, SIGTERM)
        sigaddset(&defaults, SIGPIPE) // so `yes | head` ends normally even if windfall ignores SIGPIPE
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        // Worker threads may block signals; the child starts with none blocked.
        var emptyMask = sigset_t()
        sigemptyset(&emptyMask)
        posix_spawnattr_setsigmask(&attributes, &emptyMask)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))

        let previousInt = signal(SIGINT, SIG_IGN)
        let previousQuit = signal(SIGQUIT, SIG_IGN)
        defer {
            signal(SIGINT, previousInt)
            signal(SIGQUIT, previousQuit)
        }

        let argv: [String] = [shell, "-c", command]
        var cArgs = argv.map { strdup($0) } + [nil]
        defer { cArgs.forEach { free($0) } }

        var cEnv: [UnsafeMutablePointer<CChar>?] = []
        var cursor = environ
        while let entry = cursor.pointee {
            let text = String(cString: entry)
            if !Self.privateEnvironmentPrefixes.contains(where: { text.hasPrefix($0) }) {
                cEnv.append(strdup(entry))
            }
            cursor = cursor.advanced(by: 1)
        }
        cEnv.append(nil)
        defer { cEnv.forEach { free($0) } }

        var pid: pid_t = 0
        let spawned = posix_spawn(&pid, shell, &actions, &attributes, &cArgs, &cEnv)
        if inputPipe[0] >= 0 {
            close(inputPipe[0])
            if spawned == 0, let input { input.feed(to: inputPipe[1]) } else { close(inputPipe[1]) }
        }
        guard spawned == 0 else {
            FileHandle.standardError.write(Data("windfall: could not start \(shell): \(String(cString: strerror(spawned)))\n".utf8))
            return 127
        }

        let forwarder = SignalForwarder(child: pid)
        defer { forwarder.cancel() }

        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1 {
            if errno != EINTR { return 127 }
        }
        return Self.exitCode(fromWaitStatus: status)
    }

    /// Decodes a waitpid status the way shells do.
    static func exitCode(fromWaitStatus status: Int32) -> Int32 {
        let signal = status & 0x7f
        if signal == 0 { return (status >> 8) & 0xff }
        return 128 + signal
    }
}

/// Forwards SIGINT and SIGTERM sent to windfall on to the child. A Ctrl-C typed
/// at the terminal already reaches the child through the foreground process
/// group, so SIGINT is forwarded only when windfall is not in the foreground.
private final class SignalForwarder: @unchecked Sendable {
    private let sources: [DispatchSourceSignal]

    init(child: pid_t) {
        let queue = DispatchQueue(label: "windfall.signal-forwarder")
        sources = [SIGINT, SIGTERM].map { sig in
            let source = DispatchSource.makeSignalSource(signal: sig, queue: queue)
            source.setEventHandler {
                if sig == SIGINT, tcgetpgrp(STDIN_FILENO) == getpgrp() { return }
                kill(child, sig)
            }
            source.resume()
            return source
        }
    }

    func cancel() {
        sources.forEach { $0.cancel() }
    }
}
