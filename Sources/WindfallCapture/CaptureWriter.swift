import Darwin
import Foundation
import WindfallKit

/// Keeps the last `CaptureStore.maxEntries` commands of one session in memory
/// and writes them to the session folder after each command.
///
/// Cleaning, redaction and writing happen on a background queue, so the
/// shell's output never waits for them. Commands that finish while a write
/// is pending join it: at most `maxEntries` wait, and one write stores them
/// all, so a burst of commands costs one write, not one each. Each write
/// replaces last.json and history.jsonl atomically (a temporary file, then
/// rename) with mode 0600, in folders with mode 0700.
///
/// When the session folder disappears after a write, someone ran
/// `windfall forget`: the entries in memory are dropped too, so they are not
/// written back.
public final class CaptureWriter: @unchecked Sendable {
    public let store: CaptureStore
    private let folder: URL
    private let queue = DispatchQueue(label: "windfall.capture-writer")
    // Commands not handed to the queue yet, and whether a write is scheduled. Under `lock`.
    private let lock = NSLock()
    private var waiting: [PendingCapture] = []
    private var scheduled = false
    // Touched only on `queue`.
    private var entries: [CaptureEntry] = []
    private var wroteOnce = false
    private var failed = false

    /// Nil when the store has no session.
    public init?(store: CaptureStore) {
        guard let folder = store.sessionDirectory else { return nil }
        self.store = store
        self.folder = folder
    }

    /// Cleans and stores a finished command, in the background.
    public func record(_ pending: PendingCapture) {
        let schedule = lock.withLock { () -> Bool in
            waiting.append(pending)
            // Only the newest can be kept anyway.
            if waiting.count > CaptureStore.maxEntries { waiting.removeFirst(waiting.count - CaptureStore.maxEntries) }
            guard !scheduled else { return false }
            scheduled = true
            return true
        }
        if schedule { queue.async { [self] in writeWaiting() } }
    }

    /// Takes every waiting command and writes once. On `queue`.
    private func writeWaiting() {
        let batch = lock.withLock { () -> [PendingCapture] in
            scheduled = false
            defer { waiting.removeAll() }
            return waiting
        }
        guard !batch.isEmpty else { return }
        if wroteOnce, !FileManager.default.fileExists(atPath: folder.path) {
            entries.removeAll()
        }
        entries.append(contentsOf: batch.map { $0.entry() })
        if entries.count > CaptureStore.maxEntries { entries.removeFirst(entries.count - CaptureStore.maxEntries) }
        do {
            try write()
            wroteOnce = true
        } catch {
            // Capture is best effort; the shell must keep working.
            failed = true
        }
    }

    /// Waits until every recorded command is written. For tests and exit.
    public func flush() {
        queue.sync {}
    }

    /// True when a write failed since the start.
    public var hadFailure: Bool { queue.sync { failed } }

    /// Deletes this session's files and then its folder, as when the shell exits.
    public func removeSession() {
        lock.withLock { waiting.removeAll() }
        queue.sync {
            entries.removeAll()
            try? store.removeSessionFolder(folder.lastPathComponent)
        }
    }

    private func write() throws {
        // A crash handler deleting this session's files must not race a write that re-creates them.
        guard CrashGate.shared.beginWrite() else { return }
        defer { CrashGate.shared.endWrite() }
        try store.prepareRoot()
        try PrivateFiles.makeFolder(folder)
        let encoder = CaptureEntry.encoder()
        guard let last = entries.last else { return }
        let history = try entries.map { try encoder.encode($0) + Data([0x0A]) }.reduce(Data(), +)
        try PrivateFiles.write(history, to: folder.appendingPathComponent("history.jsonl"))
        try PrivateFiles.write(try encoder.encode(last) + Data([0x0A]), to: folder.appendingPathComponent("last.json"))
    }

    /// Every file a session folder can hold, for deleting them after a crash:
    /// the two files and this process's temporary copies of them.
    public static var fileNames: [String] {
        ["history.jsonl", "last.json"].flatMap { [$0, PrivateFiles.temporaryName(for: $0)] }
    }

    /// True for a file windfall writes in a session folder: `history.jsonl`,
    /// `last.json`, or a temporary copy of either from any process
    /// (`.last.json.<pid>.tmp`).
    public static func isSessionFile(_ name: String) -> Bool {
        let files = ["history.jsonl", "last.json"]
        if files.contains(name) { return true }
        for file in files {
            let prefix = "." + file + "."
            guard name.hasPrefix(prefix), name.hasSuffix(".tmp") else { continue }
            let pid = name.dropFirst(prefix.count).dropLast(".tmp".count)
            if !pid.isEmpty, pid.allSatisfy({ $0.isASCII && $0.isNumber }) { return true }
        }
        return false
    }
}

/// Why captured output could not be stored.
public typealias CaptureError = PrivateFileError
