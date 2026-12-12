import Darwin
import Foundation
import WindfallKit
import WindfallModel

/// `windfall prewarm`: loads the on-device model so the next request starts warm.
///
/// The zsh integration starts it in the background when a shell starts. One
/// runs at a time, and none starts within `freshSeconds` of the last one, so
/// opening many terminal tabs costs one model load. It prints only when stderr
/// is a terminal, that is when you run it by hand.
enum PrewarmCommand {
    /// A prewarm this recent counts as still warm.
    static let freshSeconds: TimeInterval = 120

    static func run(local: LocalModel?, environment: [String: String] = ProcessInfo.processInfo.environment) async -> Int32 {
        let chatty = isatty(STDERR_FILENO) != 0
        // A stand-in model or the test fake has nothing to load in the system process.
        if local != nil || Composition.usesFakeModel { return 0 }
        let lock: PrewarmLock
        switch PrewarmLock.acquire(path: PrewarmLock.path(environment: environment), freshSeconds: freshSeconds) {
        case .acquired(let held):
            lock = held
        case .busy:
            if chatty { Output.err("windfall: another prewarm is running\n") }
            return 0
        case .fresh(let age):
            if chatty { Output.err("windfall: the model was warmed \(Int(age)) s ago\n") }
            return 0
        }
        defer { lock.release() }
        let clock = ContinuousClock()
        let start = clock.now
        do {
            try await ModelPrewarm.run()
        } catch {
            lock.forget()
            if chatty { Output.err("windfall: \(TerminalText.visible(error.localizedDescription))\n") }
            return 1
        }
        if chatty { Output.err("windfall: model ready in \(Output.seconds(clock.now - start))\n") }
        return 0
    }
}

/// A lock file that makes prewarms single-flight. Its modification time is
/// when the last prewarm finished.
final class PrewarmLock {
    enum Outcome {
        case acquired(PrewarmLock)
        /// Another process holds the lock.
        case busy
        /// The last prewarm finished this many seconds ago.
        case fresh(TimeInterval)
    }

    /// In the windfall folder (`$WINDFALL_HOME` or ~/.windfall), which only
    /// you can write to, never in a temporary folder another user may share.
    static var defaultPath: String {
        path(environment: ProcessInfo.processInfo.environment)
    }

    /// `prewarm.lock` in the windfall home `environment` names.
    static func path(environment: [String: String]) -> String {
        WindfallDirectory.url(environment: environment).appendingPathComponent("prewarm.lock").path
    }

    private let fd: Int32
    private var touchOnRelease = true

    private init(fd: Int32) { self.fd = fd }

    /// Takes the lock without waiting, unless another process holds it or the
    /// last prewarm is younger than `freshSeconds`. The lock must be a plain
    /// file of yours with one name: a symlink, a hard link to another file,
    /// or anything else counts as busy, so the timestamp is never written
    /// through it. Its folder is made ready as `PrivateFiles.prepareHome`
    /// says, and the file gets mode 0600.
    static func acquire(path: String, freshSeconds: TimeInterval, now: Date = Date()) -> Outcome {
        let folder = (path as NSString).deletingLastPathComponent
        guard (try? PrivateFiles.prepareHome(URL(fileURLWithPath: folder, isDirectory: true))) != nil else { return .busy }
        let fd = open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, PrivateFiles.fileMode)
        guard fd >= 0 else { return .busy }
        var owner = stat()
        guard fstat(fd, &owner) == 0, PrivateFiles.isPlainFileOfYours(owner) else {
            close(fd)
            return .busy
        }
        // A lock an older windfall made with a wider mode, or one the umask cut, gets 0600.
        if owner.st_mode & 0o777 != PrivateFiles.fileMode { fchmod(fd, PrivateFiles.fileMode) }
        _ = PrivateFiles.removeGrantingACL(fd: fd)
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            return .busy
        }
        var info = stat()
        if fstat(fd, &info) == 0, info.st_size > 0 {
            let modified = Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec))
            let age = now.timeIntervalSince(modified)
            if age >= 0, age < freshSeconds {
                close(fd)
                return .fresh(age)
            }
        }
        return .acquired(PrewarmLock(fd: fd))
    }

    /// Do not mark the model as warm on release, for a prewarm that failed.
    func forget() { touchOnRelease = false }

    /// Records the time (when the prewarm worked) and lets go of the lock.
    func release() {
        if touchOnRelease {
            ftruncate(fd, 0)
            let stamp = Array("\(Int(Date().timeIntervalSince1970))\n".utf8)
            _ = stamp.withUnsafeBytes { pwrite(fd, $0.baseAddress, $0.count, 0) }
        }
        flock(fd, LOCK_UN)
        close(fd)
    }
}
