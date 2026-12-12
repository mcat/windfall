import Foundation
import Synchronization

/// What one host process did.
public struct HostProcessResult: Sendable, Equatable {
    /// The exit code, or 128 plus the signal that ended it.
    public var status: Int32
    public var stdout: Data
    public var stderr: Data
    /// True when it ran past its time limit and was killed.
    public var timedOut: Bool
    public var seconds: Double

    public var stdoutText: String { String(decoding: stdout, as: UTF8.self) }
    public var stderrText: String { String(decoding: stderr, as: UTF8.self) }
}

/// Runs tart, ssh and tar on the host: an executable with separate
/// arguments (never a shell), optional bytes on stdin, and a wall-clock
/// limit after which it gets SIGTERM and, two seconds later, SIGKILL.
public enum HostProcess {
    /// Runs on a thread of its own, so a long ssh call does not hold a
    /// thread of the cooperative pool.
    public static func run(_ executable: String, _ arguments: [String], environment: [String: String]? = nil,
                           stdin: Data? = nil, timeout: Double) async throws -> HostProcessResult {
        try await withCheckedThrowingContinuation { continuation in
            let thread = Thread {
                continuation.resume(with: Result {
                    try runBlocking(executable, arguments, environment: environment, stdin: stdin, timeout: timeout)
                })
            }
            thread.name = "windfall-vm-host-process"
            thread.start()
        }
    }

    /// The blocking form of ``run(_:_:environment:stdin:timeout:)``.
    public static func runBlocking(_ executable: String, _ arguments: [String], environment: [String: String]? = nil,
                                   stdin: Data? = nil, timeout: Double) throws -> HostProcessResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment { process.environment = environment }
        let output = Pipe()
        let errors = Pipe()
        let input = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = stdin == nil ? FileHandle.nullDevice : input
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        let started = Date()
        do {
            try process.run()
        } catch {
            throw VMError("cannot start \(executable): \(error.localizedDescription)")
        }
        let collected = Mutex<[Int: Data]>([:])
        let readers = DispatchGroup()
        for (index, pipe) in [output, errors].enumerated() {
            readers.enter()
            Thread {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                collected.withLock { $0[index] = data }
                readers.leave()
            }.start()
        }
        if let stdin {
            Thread {
                // A process that exits without reading gives EPIPE, which only ends the write.
                try? input.fileHandleForWriting.write(contentsOf: stdin)
                try? input.fileHandleForWriting.close()
            }.start()
        }
        var timedOut = false
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            process.terminate()
            if finished.wait(timeout: .now() + 2) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                finished.wait()
            }
        }
        // Output pipes close when the process and anything it left holding them are gone.
        if readers.wait(timeout: .now() + 5) == .timedOut {
            try? output.fileHandleForReading.close()
            try? errors.fileHandleForReading.close()
        }
        let status = process.terminationReason == .uncaughtSignal ? 128 + process.terminationStatus : process.terminationStatus
        let data = collected.withLock { $0 }
        return HostProcessResult(status: status, stdout: data[0] ?? Data(), stderr: data[1] ?? Data(), timedOut: timedOut,
                                 seconds: Date().timeIntervalSince(started))
    }
}

/// A long-running host process whose output goes to a file: `tart run`,
/// which lives as long as its VM.
public final class BackgroundProcess: @unchecked Sendable {
    // Process is not Sendable; every use goes through the lock.
    private let lock = NSLock()
    private let process: Process
    public let pid: Int32

    public init(_ executable: String, _ arguments: [String], environment: [String: String]? = nil, log: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment { process.environment = environment }
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let handle = try FileHandle(forWritingTo: log)
        process.standardOutput = handle
        process.standardError = handle
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw VMError("cannot start \(executable): \(error.localizedDescription)")
        }
        try? handle.close()
        self.process = process
        pid = process.processIdentifier
    }

    public var isRunning: Bool {
        lock.withLock { process.isRunning }
    }

    /// SIGTERM, then SIGKILL after `grace` seconds if it still runs.
    public func stop(grace: Double = 5) {
        lock.withLock {
            guard process.isRunning else { return }
            process.terminate()
        }
        let deadline = Date().addingTimeInterval(grace)
        while isRunning, Date() < deadline { usleep(50_000) }
        if isRunning { kill(pid, SIGKILL) }
    }
}
