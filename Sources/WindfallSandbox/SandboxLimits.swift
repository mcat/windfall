import Darwin
import Foundation

/// Resource limits for one sandboxed command.
///
/// File size, process count and CPU time are set with `ulimit -HS` in the
/// wrapper shell just before it execs sandbox-exec, so they hold for every
/// process of the command and it cannot raise them again. Wall-clock time,
/// output size and disk use are enforced by the runner.
public struct SandboxLimits: Sendable, Equatable, Codable {
    /// Seconds before the runner kills the whole process group.
    public var wallClockSeconds: Double
    /// CPU seconds per process (RLIMIT_CPU). A process over it gets SIGXCPU.
    public var cpuSeconds: Int
    /// Largest file any process may write, in bytes (RLIMIT_FSIZE, set in
    /// 512-byte blocks, rounded up). A write past it gets SIGXFSZ.
    public var fileSizeBytes: Int
    /// Processes the command may add to the user's current count.
    ///
    /// RLIMIT_NPROC counts every process of the user's real uid, not just the
    /// command's, so the runner sets it to the current count plus this
    /// headroom. Other runs of the same user share the headroom: keep it
    /// generous unless a run tests the limit itself.
    public var processHeadroom: Int
    /// Bytes of stdout and of stderr kept each. The rest is read and dropped.
    public var outputBytes: Int
    /// Most bytes the fixture and the fake home may hold together. The runner
    /// checks a few times a second and kills the command when it is over.
    public var diskBytes: Int64
    /// Most files and folders in the fixture and the fake home together,
    /// checked like ``diskBytes``.
    public var diskEntries: Int

    public init(wallClockSeconds: Double = 10, cpuSeconds: Int = 30, fileSizeBytes: Int = 16 << 20,
                processHeadroom: Int = 128, outputBytes: Int = 1 << 20, diskBytes: Int64 = 256 << 20,
                diskEntries: Int = 50_000) {
        self.wallClockSeconds = wallClockSeconds
        self.cpuSeconds = cpuSeconds
        self.fileSizeBytes = fileSizeBytes
        self.processHeadroom = processHeadroom
        self.outputBytes = outputBytes
        self.diskBytes = diskBytes
        self.diskEntries = diskEntries
    }

    /// The defaults.
    public static let standard = SandboxLimits()

    /// The pre-approval dry run (roadmap item 19): short, small, and no file
    /// writes. The profile denies writes anyway; the disk limits only keep a
    /// bug in the profile from filling the fake home.
    public static let readOnly = SandboxLimits(
        wallClockSeconds: 2, cpuSeconds: 2, fileSizeBytes: 0,
        processHeadroom: 32, outputBytes: 256 << 10, diskBytes: 1 << 20, diskEntries: 1_000
    )

    /// RLIMIT_FSIZE in zsh's unit for `ulimit -f`, 512-byte blocks.
    public var fileSizeBlocks: Int { max(1, (fileSizeBytes + 511) / 512) }

    /// The RLIMIT_NPROC value for a run starting now: the user's process count
    /// plus the headroom.
    public func processLimit(currentCount: Int = ProcessTable.userProcessCount()) -> Int {
        currentCount + max(1, processHeadroom)
    }
}
