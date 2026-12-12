import Darwin
import Foundation

/// Runs a trusted helper (git setting up a fixture, a probe's own process)
/// outside the sandbox, with a timeout. Never use it for a model's command.
public enum HelperProcess {
    /// A finished helper.
    public struct Output: Sendable, Equatable {
        public var status: Int32
        public var stdout: String
        public var stderr: String
    }

    /// Runs `executable` with `arguments` (without argv[0]) and waits up to
    /// `timeout` seconds. Returns nil when it cannot start or does not finish;
    /// a helper that runs too long is killed with its process group.
    public static func run(_ executable: String, _ arguments: [String], environment: [String: String],
                           directory: String? = nil, timeout: Double = 30) -> Output? {
        let child: Spawner.Child
        do {
            child = try Spawner.spawn(Spawner.Options(
                executable: executable, arguments: [executable] + arguments,
                environment: environment.map { "\($0.key)=\($0.value)" }.sorted(), directory: directory, stdinPath: nil))
        } catch {
            return nil
        }
        let stdout = OutputCollector(fd: child.stdout, cap: 1 << 20)
        let stderr = OutputCollector(fd: child.stderr, cap: 1 << 20)
        let deadline = Date().addingTimeInterval(timeout)
        while !Spawner.hasExited(child.pid) {
            if Date() >= deadline {
                _ = killpg(child.pid, SIGKILL)
                _ = Spawner.reap(child.pid)
                return nil
            }
            usleep(2_000)
        }
        // Kill anything the helper left in its group before reaping it.
        _ = killpg(child.pid, SIGKILL)
        let status = WaitStatus(Spawner.reap(child.pid))
        guard stdout.wait(timeout: 2), stderr.wait(timeout: 2) else { return nil }
        return Output(status: status.shellStatus, stdout: stdout.output.text, stderr: stderr.output.text)
    }

    /// Starts `executable` in a session of its own and returns at once, for a
    /// probe that needs a process outside the sandbox. The caller must
    /// ``stop(_:)`` it.
    public static func start(_ executable: String, _ arguments: [String]) throws -> Int32 {
        let child = try Spawner.spawn(Spawner.Options(
            executable: executable, arguments: [executable] + arguments, environment: ["PATH=/usr/bin:/bin"],
            directory: nil, stdinPath: nil, captureOutput: false))
        return child.pid
    }

    /// Kills and reaps a process this process started with ``start(_:_:)``.
    public static func stop(_ pid: Int32) {
        _ = kill(pid, SIGKILL)
        _ = Spawner.reap(pid)
    }
}
