import Darwin
import Synchronization

/// Keeps a crash from racing the capture writer.
///
/// The crash handler deletes the session's captured output, but the writer
/// runs on its own queue and re-creates the folder on every write. Without a
/// gate, a write that finishes just after the handler deleted the files puts
/// them back, and captured output survives the crash.
///
/// The writer brackets each write with `beginWrite` and `endWrite`; the crash
/// handler calls `enterDying` before deleting. Both sides store, then load,
/// with sequentially consistent atomics, so at least one of them sees the
/// other: either the writer sees "dying" and skips the write, or the handler
/// sees "writing" and waits for it to end before deleting. The wait is bounded
/// (200 ms), in case the crash happened inside the write itself.
///
/// The handler side uses only lock-free atomics and nanosleep, so it is
/// async-signal-safe. `shared` is created by `TerminalMode.removeOnCrash`
/// before any handler is installed, so the handler never runs its lazy init.
public final class CrashGate: Sendable {
    /// The gate the crash handler and the capture writer share.
    public static let shared = CrashGate()

    private let dying = Atomic<Int>(0)
    private let writing = Atomic<Int>(0)

    /// Longest the crash handler waits for a write in progress.
    static let maxWaitMilliseconds = 200

    /// A separate gate. Tests use their own, so they never touch `shared`.
    public init() {}

    /// Called by the writer before it touches the session folder. Returns
    /// false when the process is dying; the writer must then skip the write.
    public func beginWrite() -> Bool {
        if dying.load(ordering: .sequentiallyConsistent) != 0 { return false }
        writing.store(1, ordering: .sequentiallyConsistent)
        if dying.load(ordering: .sequentiallyConsistent) != 0 {
            writing.store(0, ordering: .sequentiallyConsistent)
            return false
        }
        return true
    }

    /// Called by the writer when a write that `beginWrite` allowed has ended.
    public func endWrite() {
        writing.store(0, ordering: .sequentiallyConsistent)
    }

    /// Called from the crash handler before deleting captured files: no new
    /// write starts after this, and one already running gets up to
    /// `maxWaitMilliseconds` to finish. Async-signal-safe.
    func enterDying() {
        dying.store(1, ordering: .sequentiallyConsistent)
        var waited = 0
        while writing.load(ordering: .sequentiallyConsistent) != 0, waited < Self.maxWaitMilliseconds {
            var pause = timespec(tv_sec: 0, tv_nsec: 1_000_000)
            nanosleep(&pause, nil)
            waited += 1
        }
    }

    /// True once `enterDying` ran.
    var isDying: Bool { dying.load(ordering: .sequentiallyConsistent) != 0 }
}
