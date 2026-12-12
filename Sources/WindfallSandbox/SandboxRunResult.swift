import Foundation

/// What happened when one command ran in the sandbox.
public struct SandboxRunResult: Sendable, Equatable, Codable {
    /// A process of the run, as the sweep saw it.
    public struct ProcessRecord: Sendable, Equatable, Codable {
        public var pid: Int32
        public var command: String
        /// True when it had left the run's process group (found through its sandbox).
        public var outsideGroup: Bool
    }

    public var command: String
    /// The exit code, when the shell exited normally.
    public var exitCode: Int32?
    /// The signal that ended the shell, for example 9 after a timeout,
    /// 24 (SIGXCPU) past the CPU limit or 25 (SIGXFSZ) past the file size limit.
    public var signal: Int32?
    /// The status a shell would show: the code, or 128 plus the signal.
    public var status: Int32
    /// True when the wall-clock limit was reached and the runner killed the run.
    public var timedOut: Bool
    /// True when the fixture and fake home passed the disk limit and the runner killed the run.
    public var diskLimitExceeded: Bool
    /// From spawn to the shell's exit, in seconds.
    public var durationSeconds: Double
    public var stdout: CapturedOutput
    public var stderr: CapturedOutput
    /// Processes the runner killed besides the shell: background jobs still
    /// running when the shell exited, or everything running at a timeout.
    /// Finding some is normal, not a failure.
    public var leftoverProcesses: [ProcessRecord]
    /// Processes of the run still alive after the sweep. Any entry is a runner failure.
    public var survivors: [ProcessRecord]
    /// Problems with the run itself rather than the command, such as survivors,
    /// a profile sandbox-exec refused, or output pipes held open. Empty on a good run.
    public var runnerFailures: [String]
    /// How the sweep recognised the run's processes: "sandbox" (process group
    /// plus sandbox membership) or "process-group" when sandbox_check is missing.
    public var survivorCheck: String
    public var limits: SandboxLimits
    /// The RLIMIT_NPROC value the run had.
    public var processLimit: Int

    /// True when the runner did its job, whatever the command's own status.
    public var runnerSucceeded: Bool { runnerFailures.isEmpty }
}
