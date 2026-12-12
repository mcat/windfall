import Foundation

/// Runs a short helper process (like git) and captures its stdout, with a timeout.
public enum ProcessCapture {
    /// Exit status and captured stdout of a finished process.
    public struct Output: Sendable {
        public var status: Int32
        public var stdout: String
    }

    /// Returns nil when the process cannot start or does not finish in time.
    /// - Parameter environment: the child's whole environment; nil inherits this process's.
    public static func run(_ executable: String, _ arguments: [String], timeout: TimeInterval,
                           environment: [String: String]? = nil) -> Output? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment { process.environment = environment }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() } catch { return nil }

        // Drain the pipe on its own thread so a large output cannot block the
        // child. A dedicated thread, not a dispatch queue: when many callers
        // block at once, a queued reader can start too late and lose the output.
        let collected = DataBox()
        let readDone = DispatchSemaphore(value: 0)
        let handle = pipe.fileHandleForReading
        Thread {
            collected.set(handle.readDataToEndOfFile())
            readDone.signal()
        }.start()

        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            _ = finished.wait(timeout: .now() + 0.5)
            return nil
        }
        // The pipe closes when the child exits, unless a grandchild keeps it
        // open. Output that is still unread then counts as no answer, not as empty.
        guard readDone.wait(timeout: .now() + max(1, timeout)) == .success else { return nil }
        let text = String(decoding: collected.get(), as: UTF8.self)
        return Output(status: process.terminationStatus, stdout: text)
    }
}

/// Environments for git helper processes.
public enum GitEnvironment {
    /// `environment` without any `GIT_*` variable. Git exports `GIT_DIR`,
    /// `GIT_INDEX_FILE` and others to hooks, and with them set, `git -C dir`
    /// acts on that repository instead of the one at `dir`.
    public static func withoutRepositoryVariables(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        environment.filter { !$0.key.hasPrefix("GIT_") }
    }

    /// Like ``withoutRepositoryVariables(_:)``, and also ignores the system
    /// and global git config and never prompts, so a scratch repository is
    /// the same on every machine.
    public static func isolated(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var result = withoutRepositoryVariables(environment)
        result["GIT_CONFIG_NOSYSTEM"] = "1"
        result["GIT_CONFIG_GLOBAL"] = "/dev/null"
        result["GIT_TERMINAL_PROMPT"] = "0"
        return result
    }
}

/// A lock-protected Data value shared between threads.
private final class DataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func set(_ value: Data) { lock.withLock { data = value } }
    func get() -> Data { lock.withLock { data } }
}
