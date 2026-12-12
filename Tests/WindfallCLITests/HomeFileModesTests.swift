import Darwin
import Dispatch
import Foundation
import Synchronization
import Testing
import WindfallCapture
import WindfallKit
import WindfallRecall
@testable import WindfallCLI

/// Everything windfall writes in its home is private: the home 0700 when it
/// is windfall's own, every file 0600, under the usual umask of 022. Other
/// local accounts can list the top of a macOS home folder.
@Suite(.serialized) struct HomeFileModesTests {
    /// A temporary folder to put a `WINDFALL_HOME` in, removed when the test ends.
    final class Scratch {
        let root: URL
        init() throws {
            root = FileManager.default.temporaryDirectory.appending(path: "wf-modes-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }
        deinit { try? FileManager.default.removeItem(at: root) }
    }

    /// Runs `body` with umask 022, the macOS default, and puts the old one back.
    static func underUmask022<T>(_ body: () throws -> T) rethrows -> T {
        let old = umask(0o022)
        defer { umask(old) }
        return try body()
    }

    static func mode(_ url: URL) -> mode_t {
        var info = stat()
        lstat(url.path, &info)
        return info.st_mode & 0o777
    }

    static func isLink(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFLNK
    }

    static func makeFolder(_ url: URL, mode: mode_t) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        chmod(url.path, mode)
    }

    static func makeFile(_ url: URL, _ text: String, mode: mode_t) throws {
        try Data(text.utf8).write(to: url)
        chmod(url.path, mode)
    }

    /// Every write windfall makes in `home`: personal history, the shell tip
    /// marker, the prewarm lock, the outcome log with its marker, and a capture session.
    static func writeEverything(home: URL) throws {
        let environment = ["WINDFALL_HOME": home.path, CaptureStore.sessionKey: "\(getpid())-modes"]
        #expect(WindfallDirectory.url(environment: environment).standardizedFileURL == home.standardizedFileURL)
        try HistoryLog(fileURL: home.appending(path: "history.jsonl")).append(Recipe(request: "list files", command: "ls -la", risk: .safe))
        ShellTip.shown(environment: environment)
        let outcomes = OutcomeLog(environment: environment)
        try outcomes.turnOn()
        try outcomes.append(OutcomeRecord(id: OutcomeLog.newID(), time: OutcomeLog.minute(Date()), mode: .panel,
                                          request: "list files", command: "ls -la", decision: .run, latencyMs: 1), requestedAt: Date())
        guard case .acquired(let lock) = PrewarmLock.acquire(path: home.appending(path: "prewarm.lock").path, freshSeconds: 0) else {
            Issue.record("the prewarm lock was not acquired")
            return
        }
        lock.release()
        let writer = try #require(CaptureWriter(store: CaptureStore(environment: environment)))
        let now = Date()
        var raw = RawOutput()
        raw.append(Array("secret output\r\n".utf8))
        writer.record(PendingCapture(command: "cat notes.txt", status: 0, startedAt: now, endedAt: now, cwd: "/tmp", raw: raw))
        writer.flush()
        #expect(!writer.hadFailure)
    }

    /// The mode of every file and folder windfall wrote under `home`, by path relative to it.
    static func modes(under home: URL, skipping skipped: Set<String> = []) throws -> [String: mode_t] {
        var out: [String: mode_t] = [:]
        for name in try FileManager.default.subpathsOfDirectory(atPath: home.path) where !skipped.contains(name) {
            out[name] = mode(home.appending(path: name))
        }
        return out
    }

    @Test func aNewHomeAndEverythingInItArePrivate() throws {
        let scratch = try Scratch()
        let home = scratch.root.appending(path: "new/wf-home", directoryHint: .isDirectory)
        try Self.underUmask022 { try Self.writeEverything(home: home) }

        #expect(Self.mode(home) == 0o700)
        let modes = try Self.modes(under: home)
        for name in ["history.jsonl", "shell-tip-shown", "prewarm.lock", "outcomes.jsonl", "outcomes.jsonl.lock", "outcomes-on",
                     "capture/\(getpid())-modes/last.json", "capture/\(getpid())-modes/history.jsonl"] {
            #expect(modes[name] == 0o600, "\(name)")
        }
        #expect(modes["capture"] == 0o700)
        #expect(modes["capture/\(getpid())-modes"] == 0o700)
        // Anything else windfall writes there must follow the same rule.
        for (name, mode) in modes {
            var isFolder: ObjCBool = false
            FileManager.default.fileExists(atPath: home.appending(path: name).path, isDirectory: &isFolder)
            #expect(mode == (isFolder.boolValue ? 0o700 : 0o600), "\(name) is \(String(mode, radix: 8))")
        }
        // No temporary copy is left behind.
        #expect(!modes.keys.contains { $0.hasSuffix(".tmp") })
    }

    /// A `~/.windfall` an older version made with the default modes is tightened on the next write.
    @Test func aLooserWindfallHomeIsTightened() throws {
        let scratch = try Scratch()
        let home = scratch.root.appending(path: ".windfall", directoryHint: .isDirectory)
        try Self.makeFolder(home, mode: 0o755)
        try Self.makeFile(home.appending(path: "history.jsonl"), "", mode: 0o644)
        try Self.makeFile(home.appending(path: "shell-tip-shown"), "", mode: 0o644)
        try Self.makeFile(home.appending(path: "prewarm.lock"), "", mode: 0o644)
        try Self.makeFile(home.appending(path: "outcomes.jsonl"), "", mode: 0o644)
        try Self.makeFile(home.appending(path: "outcomes-on"), "", mode: 0o644)
        try Self.makeFolder(home.appending(path: "capture"), mode: 0o755)
        try Self.makeFile(home.appending(path: "config.json"), "{}", mode: 0o644)

        try Self.underUmask022 { try Self.writeEverything(home: home) }

        #expect(Self.mode(home) == 0o700)
        let modes = try Self.modes(under: home, skipping: ["config.json"])
        #expect(modes["history.jsonl"] == 0o600)
        #expect(modes["shell-tip-shown"] == 0o600)
        #expect(modes["prewarm.lock"] == 0o600)
        #expect(modes["outcomes.jsonl"] == 0o600)
        #expect(modes["outcomes-on"] == 0o600)
        #expect(modes["capture"] == 0o700)
        // windfall never writes config.json, so its mode stays the user's.
        #expect(Self.mode(home.appending(path: "config.json")) == 0o644)
    }

    /// `WINDFALL_HOME` pointing at a folder windfall did not make, such as
    /// your home folder: its mode and your files stay as they are, and
    /// what windfall writes there is still private.
    @Test func aFolderWindfallDidNotMakeKeepsItsMode() throws {
        let scratch = try Scratch()
        let home = scratch.root.appending(path: "you", directoryHint: .isDirectory)
        try Self.makeFolder(home, mode: 0o755)
        try Self.makeFile(home.appending(path: "notes.txt"), "mine", mode: 0o644)
        try Self.makeFile(home.appending(path: "history.jsonl"), "", mode: 0o644)

        try Self.underUmask022 { try Self.writeEverything(home: home) }

        #expect(Self.mode(home) == 0o755)
        #expect(Self.mode(home.appending(path: "notes.txt")) == 0o644)
        #expect(Self.mode(home.appending(path: "history.jsonl")) == 0o600)
        #expect(Self.mode(home.appending(path: "shell-tip-shown")) == 0o600)
        #expect(Self.mode(home.appending(path: "prewarm.lock")) == 0o600)
        #expect(Self.mode(home.appending(path: "outcomes.jsonl")) == 0o600)
        #expect(Self.mode(home.appending(path: "outcomes-on")) == 0o600)
        #expect(Self.mode(home.appending(path: "capture")) == 0o700)
        #expect(!PrivateFiles.isWindfallsOwn(home: home))
        #expect(PrivateFiles.isWindfallsOwn(home: scratch.root.appending(path: ".windfall/", directoryHint: .isDirectory)))
    }

    /// A history file that is a symbolic link is replaced, never written through.
    @Test func historyIsNotWrittenThroughALink() throws {
        let scratch = try Scratch()
        let home = scratch.root.appending(path: ".windfall", directoryHint: .isDirectory)
        try Self.makeFolder(home, mode: 0o700)
        let elsewhere = scratch.root.appending(path: "elsewhere.txt")
        try Self.makeFile(elsewhere, "keep me\n", mode: 0o644)
        try FileManager.default.createSymbolicLink(at: home.appending(path: "history.jsonl"), withDestinationURL: elsewhere)

        try Self.underUmask022 {
            try HistoryLog(fileURL: home.appending(path: "history.jsonl")).append(Recipe(request: "r", command: "ls", risk: .safe))
        }
        #expect(try String(contentsOf: elsewhere, encoding: .utf8) == "keep me\n")
        #expect(Self.mode(elsewhere) == 0o644)
        #expect(!Self.isLink(home.appending(path: "history.jsonl")))
        #expect(Self.mode(home.appending(path: "history.jsonl")) == 0o600)
    }

    /// A home that is a link to a folder is used, and neither it nor its target changes mode.
    @Test func aLinkedHomeIsUsedButNotChanged() throws {
        let scratch = try Scratch()
        let target = scratch.root.appending(path: "dotfiles/windfall", directoryHint: .isDirectory)
        try Self.makeFolder(target, mode: 0o755)
        let home = scratch.root.appending(path: ".windfall", directoryHint: .isDirectory)
        try FileManager.default.createSymbolicLink(at: home, withDestinationURL: target)

        try Self.underUmask022 {
            try HistoryLog(fileURL: home.appending(path: "history.jsonl")).append(Recipe(request: "r", command: "ls", risk: .safe))
        }
        #expect(Self.isLink(home))
        #expect(Self.mode(target) == 0o755)
        #expect(Self.mode(target.appending(path: "history.jsonl")) == 0o600)
    }

    /// windfall's own folders inside the home must be real folders: a link is refused.
    @Test func aLinkedCaptureFolderIsRefused() throws {
        let scratch = try Scratch()
        let home = scratch.root.appending(path: ".windfall", directoryHint: .isDirectory)
        try Self.makeFolder(home, mode: 0o700)
        let elsewhere = scratch.root.appending(path: "elsewhere", directoryHint: .isDirectory)
        try Self.makeFolder(elsewhere, mode: 0o755)
        try FileManager.default.createSymbolicLink(at: home.appending(path: "capture"), withDestinationURL: elsewhere)

        let store = CaptureStore(environment: ["WINDFALL_HOME": home.path])
        #expect(throws: PrivateFileError.notAFolder(home.appending(path: "capture").path)) { try store.prepareRoot() }
        #expect(Self.mode(elsewhere) == 0o755)
    }

    @Test func aHomeThatIsAFileIsRefused() throws {
        let scratch = try Scratch()
        let home = scratch.root.appending(path: ".windfall")
        try Self.makeFile(home, "", mode: 0o644)
        #expect(throws: PrivateFileError.notAFolder(home.path)) { try PrivateFiles.prepareHome(home) }
        #expect(throws: PrivateFileError.notAFolder(home.path)) {
            try HistoryLog(fileURL: home.appending(path: "history.jsonl")).append(Recipe(request: "r", command: "ls", risk: .safe))
        }
        #expect(Self.mode(home) == 0o644)
    }

    /// Runs `body` with `mask` as the umask and puts the old one back.
    static func underUmask<T>(_ mask: mode_t, _ body: () throws -> T) rethrows -> T {
        let old = umask(mask)
        defer { umask(old) }
        return try body()
    }

    /// A ~/.windfall made read-only to stop windfall writing to it stays
    /// read-only: tightening only ever takes bits away.
    @Test(arguments: [mode_t(0o500), 0o555, 0o400])
    func aReadOnlyHomeStaysReadOnly(mode: mode_t) throws {
        let scratch = try Scratch()
        let home = scratch.root.appending(path: ".windfall", directoryHint: .isDirectory)
        try Self.makeFolder(home, mode: mode)
        defer { chmod(home.path, 0o700) }
        let mask = umask(0o022)
        defer { umask(mask) }
        #expect(throws: (any Error).self) {
            try HistoryLog(fileURL: home.appending(path: "history.jsonl")).append(Recipe(request: "r", command: "ls", risk: .safe))
        }
        #expect(Self.mode(home) == mode & 0o700, "\(String(Self.mode(home), radix: 8))")
        #expect(!FileManager.default.fileExists(atPath: home.appending(path: "history.jsonl").path))
        // The capture store does not make it writable either.
        let store = CaptureStore(environment: ["WINDFALL_HOME": home.path])
        #expect(throws: (any Error).self) { try store.prepareRoot() }
        #expect(Self.mode(home) == mode & 0o700)
    }

    /// Two shells that approve at once each add their entry: the read, the
    /// change and the write of history.jsonl happen under a lock.
    @Test func concurrentAppendsKeepEveryEntry() throws {
        let scratch = try Scratch()
        let home = scratch.root.appending(path: ".windfall", directoryHint: .isDirectory)
        let file = home.appending(path: "history.jsonl")
        let failures = Mutex(0)
        Self.underUmask022 {
            DispatchQueue.concurrentPerform(iterations: 40) { index in
                do {
                    try HistoryLog(fileURL: file).append(Recipe(request: "list \(index)", command: "ls -\(index)", risk: .safe))
                } catch {
                    failures.withLock { $0 += 1 }
                }
            }
        }
        #expect(failures.withLock { $0 } == 0)
        #expect(HistoryLog(fileURL: file).load(warn: { _ in }).count == 40)
        #expect(Self.mode(file) == 0o600)
        #expect(Self.mode(home.appending(path: "history.jsonl.lock")) == 0o600)
    }

    /// With `WINDFALL_HOME` set to a folder of yours, a `capture/` and a
    /// `history.jsonl` that windfall did not write stay as they are.
    @Test func yourCaptureFolderIsNotWindfalls() throws {
        let scratch = try Scratch()
        let home = scratch.root.appending(path: "you", directoryHint: .isDirectory)
        try Self.makeFolder(home, mode: 0o755)
        let capture = home.appending(path: "capture", directoryHint: .isDirectory)
        try Self.makeFolder(capture.appending(path: "photos"), mode: 0o755)
        try Self.makeFolder(capture, mode: 0o755)
        try Self.makeFile(capture.appending(path: "notes.txt"), "mine", mode: 0o644)
        try Self.makeFile(capture.appending(path: "photos/a.jpg"), "jpg", mode: 0o644)
        // Named like a session whose shell is gone: pid 2019 is not running.
        try Self.makeFolder(capture.appending(path: "2019-holiday"), mode: 0o755)
        try Self.makeFile(capture.appending(path: "2019-holiday/beach.jpg"), "jpg", mode: 0o644)
        try Self.makeFolder(capture.appending(path: "2019-ab12"), mode: 0o755)
        try Self.makeFile(capture.appending(path: "2019-ab12/last.json"), "{}", mode: 0o644)
        try Self.makeFile(capture.appending(path: "2019-ab12/mine.txt"), "mine", mode: 0o644)

        let environment = ["WINDFALL_HOME": home.path, CaptureStore.sessionKey: "\(getpid())-ab"]
        let store = CaptureStore(environment: environment)
        try Self.underUmask022 {
            #expect(throws: PrivateFileError.notWindfalls(capture.path)) { try store.prepareRoot() }
            let writer = try #require(CaptureWriter(store: store))
            writer.record(PendingCapture(command: "ls", status: 0, startedAt: Date(), endedAt: Date(), cwd: "/tmp", raw: RawOutput()))
            writer.flush()
            #expect(writer.hadFailure)
            store.pruneStaleSessions { _ in false }
            #expect(try store.forget() == 0)
        }
        #expect(Self.mode(capture) == 0o755)
        // A folder that holds anything windfall did not write is not a session, even with a last.json in it.
        for name in ["notes.txt", "photos/a.jpg", "2019-holiday/beach.jpg", "2019-ab12/mine.txt", "2019-ab12/last.json"] {
            #expect(FileManager.default.fileExists(atPath: capture.appending(path: name).path), "\(name)")
        }
    }

    /// forget and the stale-session sweep remove the files windfall wrote and
    /// the folders they leave empty, nothing else.
    @Test func forgetRemovesOnlyWhatWindfallWrote() throws {
        let scratch = try Scratch()
        let home = scratch.root.appending(path: ".windfall", directoryHint: .isDirectory)
        try Self.underUmask022 { try Self.writeEverything(home: home) }
        let capture = home.appending(path: "capture", directoryHint: .isDirectory)
        let session = capture.appending(path: "\(getpid())-modes", directoryHint: .isDirectory)
        let stray = capture.appending(path: "keep.txt")
        try Self.makeFile(stray, "mine", mode: 0o600)

        let store = CaptureStore(environment: ["WINDFALL_HOME": home.path])
        #expect(try store.forget() == 1)
        #expect(!FileManager.default.fileExists(atPath: session.path))
        #expect(FileManager.default.fileExists(atPath: stray.path))
        try FileManager.default.removeItem(at: stray)
        #expect(try store.forget() == 0)
        #expect(!FileManager.default.fileExists(atPath: capture.path))
    }

    /// A history.jsonl in a folder that is not windfall's is rewritten only
    /// when every line is a history entry.
    @Test func someoneElsesHistoryIsNotRewritten() throws {
        let scratch = try Scratch()
        let home = scratch.root.appending(path: "project", directoryHint: .isDirectory)
        try Self.makeFolder(home, mode: 0o755)
        let file = home.appending(path: "history.jsonl")
        let text = "{\"event\":\"deploy\",\"at\":1}\n{\"event\":\"rollback\",\"at\":2}\n"
        try Self.makeFile(file, text, mode: 0o664)
        let mask = umask(0o022)
        defer { umask(mask) }
        #expect(throws: HistoryLogError.self) {
            try HistoryLog(fileURL: file).append(Recipe(request: "r", command: "ls", risk: .safe))
        }
        #expect(try String(contentsOf: file, encoding: .utf8) == text)
        #expect(Self.mode(file) == 0o664)
        _ = HistoryLog(fileURL: file).load(warn: { _ in })
        #expect(Self.mode(file) == 0o664)
    }

    /// An inheritable ACL on the folder above would give every account
    /// access the 0600 and 0700 modes deny. windfall removes it from what it writes.
    @Test func anInheritedACLDoesNotOpenTheFiles() throws {
        let scratch = try Scratch()
        let team = scratch.root.appending(path: "team", directoryHint: .isDirectory)
        try Self.makeFolder(team, mode: 0o755)
        let chmodACL = Process()
        chmodACL.executableURL = URL(fileURLWithPath: "/bin/chmod")
        chmodACL.arguments = ["+a", "everyone allow read,readattr,readextattr,readsecurity,list,search,file_inherit,directory_inherit", team.path]
        try chmodACL.run()
        chmodACL.waitUntilExit()
        try #require(chmodACL.terminationStatus == 0)
        let home = team.appending(path: ".windfall", directoryHint: .isDirectory)
        try Self.underUmask022 { try Self.writeEverything(home: home) }

        let session = "capture/\(getpid())-modes"
        for name in ["", "history.jsonl", "history.jsonl.lock", "shell-tip-shown", "prewarm.lock", "outcomes.jsonl", "outcomes.jsonl.lock",
                     "outcomes-on", "capture", session, session + "/last.json", session + "/history.jsonl"] {
            #expect(!PrivateFiles.hasGrantingACL(path: home.appending(path: name).path), "\(name.isEmpty ? "the home" : name)")
        }
        #expect(PrivateFiles.hasGrantingACL(path: team.path))
    }

    /// A hard link at the lock's path is someone else's file: the lock is busy, the file untouched.
    @Test func aHardLinkedLockIsBusy() throws {
        let scratch = try Scratch()
        let home = scratch.root.appending(path: ".windfall", directoryHint: .isDirectory)
        try Self.makeFolder(home, mode: 0o700)
        let thesis = scratch.root.appending(path: "thesis.txt")
        try Self.makeFile(thesis, "my thesis, chapter 1\n", mode: 0o644)
        let lock = home.appending(path: "prewarm.lock")
        try #require(link(thesis.path, lock.path) == 0)
        let outcome = PrewarmLock.acquire(path: lock.path, freshSeconds: 0)
        guard case .busy = outcome else {
            if case .acquired(let held) = outcome { held.release() }
            Issue.record("a hard-linked lock was taken")
            return
        }
        #expect(Self.mode(thesis) == 0o644)
        #expect(try String(contentsOf: thesis, encoding: .utf8) == "my thesis, chapter 1\n")
    }

    /// Under umask 000 the folders windfall makes above a new home are 0700
    /// too, so no other account can swap the home for a link.
    @Test func foldersMadeAboveTheHomeArePrivate() throws {
        let scratch = try Scratch()
        let home = scratch.root.appending(path: "cfg/apps/windfall", directoryHint: .isDirectory)
        try Self.underUmask(0o000) { try Self.writeEverything(home: home) }
        for folder in ["cfg", "cfg/apps", "cfg/apps/windfall"] {
            #expect(Self.mode(scratch.root.appending(path: folder)) == 0o700, "\(folder)")
        }
    }

    /// Files an older version left at 0644 are tightened when windfall reads
    /// them, not only on its next write.
    @Test func filesAreTightenedWhenRead() throws {
        let scratch = try Scratch()
        let home = scratch.root.appending(path: "config/windfall", directoryHint: .isDirectory)
        try Self.makeFolder(home, mode: 0o755)
        let line = String(decoding: try JSONEncoder().encode(Recipe(request: "deploy", command: "ssh deploy@10.0.0.5", risk: .caution)), as: UTF8.self)
        let history = home.appending(path: "history.jsonl")
        try Self.makeFile(history, line + "\n", mode: 0o644)
        let marker = home.appending(path: "shell-tip-shown")
        try Self.makeFile(marker, "", mode: 0o644)

        #expect(HistoryLog(fileURL: history).load(warn: { _ in }).count == 1)
        #expect(Self.mode(history) == 0o600)
        _ = ShellTip.due(environment: ["WINDFALL_HOME": home.path])
        #expect(Self.mode(marker) == 0o600)
        // The folder is not called .windfall and existed already: left alone.
        #expect(Self.mode(home) == 0o755)

        // A default home an older version made is tightened on a read too.
        let own = scratch.root.appending(path: ".windfall", directoryHint: .isDirectory)
        try Self.makeFolder(own, mode: 0o755)
        try Self.makeFile(own.appending(path: "history.jsonl"), line + "\n", mode: 0o644)
        _ = HistoryLog(fileURL: own.appending(path: "history.jsonl")).load(warn: { _ in })
        #expect(Self.mode(own) == 0o700)
        #expect(Self.mode(own.appending(path: "history.jsonl")) == 0o600)
    }

    /// A lock the umask or an older version left wider is set to 0600 when it is taken.
    @Test func thePrewarmLockIsTightened() throws {
        let scratch = try Scratch()
        chmod(scratch.root.path, 0o755)
        let lock = scratch.root.appending(path: "prewarm.lock")
        try Self.makeFile(lock, "", mode: 0o664)
        guard case .acquired(let held) = PrewarmLock.acquire(path: lock.path, freshSeconds: 0) else {
            Issue.record("the prewarm lock was not acquired")
            return
        }
        held.release()
        #expect(Self.mode(lock) == 0o600)
        // The folder above it is not called .windfall and existed already: left alone.
        #expect(Self.mode(scratch.root) == 0o755)
    }
}
