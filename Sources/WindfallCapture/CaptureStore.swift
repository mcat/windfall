import Darwin
import Foundation
import WindfallKit

/// Where `windfall shell` keeps captured output, and how to read it back.
///
/// Layout, under `$WINDFALL_HOME` (default `~/.windfall`):
///
///     capture/                 0700
///       <session>/             0700, one per running `windfall shell`
///         last.json            0600, the newest entry
///         history.jsonl        0600, the last `maxEntries` entries, oldest first
///
/// `<session>` is `WINDFALL_PTY_SESSION`, which `windfall shell` sets for its shell.
public struct CaptureStore: Sendable {
    /// Entries kept per session.
    public static let maxEntries = 20
    /// The environment variable that names the session.
    public static let sessionKey = "WINDFALL_PTY_SESSION"
    /// Set to 1 inside `windfall shell`.
    public static let insideKey = "WINDFALL_PTY"

    public let root: URL
    public let session: String?

    public init(root: URL, session: String?) {
        self.root = root
        self.session = session.flatMap { Self.isValidSession($0) ? $0 : nil }
    }

    /// The store for this process: the folder from `WindfallDirectory` and
    /// the session from `WINDFALL_PTY_SESSION`.
    public init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.init(root: Self.rootURL(environment: environment), session: environment[Self.sessionKey])
    }

    /// `<windfall folder>/capture`.
    public static func rootURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        WindfallDirectory.url(environment: environment).appendingPathComponent("capture", isDirectory: true)
    }

    /// Session names are made by `windfall shell`; anything else, such as a
    /// path, is refused so a variable cannot point the store elsewhere.
    public static func isValidSession(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 64 && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    public func directory(for session: String) -> URL {
        root.appendingPathComponent(session, isDirectory: true)
    }

    public var sessionDirectory: URL? { session.map(directory(for:)) }

    /// Makes `root` ready for a write: the windfall home above it by the
    /// rule in `PrivateFiles.prepareHome`, then `root` itself with mode 0700.
    ///
    /// In a home that is not called `.windfall`, such as your home folder,
    /// an existing `capture/` may be yours: unless it holds only session
    /// folders (`isSessionFolder`), it is refused and left as it is.
    public func prepareRoot() throws {
        let home = root.deletingLastPathComponent()
        try PrivateFiles.prepareHome(home)
        if !PrivateFiles.isWindfallsOwn(home: home), FileManager.default.fileExists(atPath: root.path),
           !holdsOnlySessions() {
            throw PrivateFileError.notWindfalls(root.path)
        }
        try PrivateFiles.makeFolder(root)
    }

    /// True when `root` is a real folder and everything in it is a session folder.
    func holdsOnlySessions() -> Bool {
        var info = stat()
        guard lstat(root.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return false }
        return names.allSatisfy(isSessionFolder)
    }

    /// True when `name` in `root` is a session folder windfall could have
    /// written: a valid session name, a real folder (not a link), and
    /// nothing in it but the files `CaptureWriter` writes.
    public func isSessionFolder(_ name: String) -> Bool {
        guard Self.isValidSession(name) else { return false }
        let path = directory(for: name).path
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { return false }
        return names.allSatisfy(CaptureWriter.isSessionFile)
    }

    // MARK: - Reading

    /// What a lookup found: the session it came from and that session's entries.
    public struct Found: Sendable, Hashable {
        public var session: String
        /// True when this is the session named in the environment.
        public var isCurrentSession: Bool
        /// The session's entries, oldest first. The last is `last.json`.
        public var entries: [CaptureEntry]
        public var latest: CaptureEntry? { entries.last }
    }

    /// The last entry of the current session, else of the session written most recently.
    public func latest() -> CaptureEntry? { lookup()?.latest }

    /// The current session's entries, else those of the session written most
    /// recently whose `windfall shell` still runs. Sessions left behind by
    /// one that is gone (a crash, a killed terminal) are deleted on the way.
    public func lookup() -> Found? {
        if let session, let entries = entries(of: session), !entries.isEmpty {
            return Found(session: session, isCurrentSession: true, entries: entries)
        }
        pruneStaleSessions()
        guard let newest = newestSession(), let entries = entries(of: newest), !entries.isEmpty else { return nil }
        return Found(session: newest, isCurrentSession: newest == session, entries: entries)
    }

    /// A session's entries, oldest first: history.jsonl, with last.json as the
    /// last entry when the history lacks it. Nil when the session has neither.
    public func entries(of session: String) -> [CaptureEntry]? {
        let folder = directory(for: session)
        let decoder = CaptureEntry.decoder()
        var entries: [CaptureEntry] = []
        if let data = try? Data(contentsOf: folder.appendingPathComponent("history.jsonl")) {
            for line in data.split(separator: 0x0A) where !line.isEmpty {
                if let entry = try? decoder.decode(CaptureEntry.self, from: Data(line)) { entries.append(entry) }
            }
        }
        if let data = try? Data(contentsOf: folder.appendingPathComponent("last.json")),
           let last = try? decoder.decode(CaptureEntry.self, from: data), last != entries.last {
            entries.append(last)
        }
        return entries.isEmpty ? nil : Array(entries.suffix(Self.maxEntries))
    }

    /// The session folder whose last.json changed most recently.
    public func newestSession() -> String? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        var best: (String, Date)?
        for name in names where Self.isValidSession(name) {
            let path = directory(for: name).appendingPathComponent("last.json").path
            guard let date = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date else { continue }
            if best == nil || date > best!.1 { best = (name, date) }
        }
        return best?.0
    }

    /// Session folder names, for status and pruning.
    public func sessions() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).filter(Self.isValidSession).sorted()
    }

    // MARK: - Deleting

    /// Deletes every captured output of every session. Returns how many entries there were.
    ///
    /// Only what windfall wrote goes: the files `CaptureWriter` writes in
    /// each session folder (`isSessionFolder`), then those folders and
    /// `capture/` once they are empty. Anything else in `capture/` stays,
    /// and so does a folder that holds it. A `capture/` that is a link is
    /// not followed.
    @discardableResult
    public func forget() throws -> Int {
        var info = stat()
        guard lstat(root.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return 0 }
        let names = sessions().filter(isSessionFolder)
        let count = names.reduce(0) { $0 + (entries(of: $1)?.count ?? 0) }
        for name in names { try removeSessionFolder(name) }
        rmdir(root.path)
        return count
    }

    /// Deletes the folders of sessions whose `windfall shell` is gone, as
    /// after a crash or a closed window. A session name starts with its pid.
    /// Only session folders (`isSessionFolder`) are swept, and only of
    /// windfall's files: a folder such as `2019-holiday` that holds anything
    /// else stays.
    public func pruneStaleSessions(isAlive: (pid_t) -> Bool = CaptureStore.processIsAlive) {
        var info = stat()
        guard lstat(root.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return }
        for name in sessions() where name != session {
            guard let pid = name.split(separator: "-").first.flatMap({ pid_t($0) }), !isAlive(pid),
                  isSessionFolder(name) else { continue }
            try? removeSessionFolder(name)
        }
    }

    /// Unlinks the files `CaptureWriter` writes in the session folder `name`,
    /// never following a link, then removes the folder if it is empty.
    func removeSessionFolder(_ name: String) throws {
        let path = directory(for: name).path
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return }
        defer { close(fd) }
        // A write may finish between the unlink and the rmdir; one more pass catches it.
        for _ in 0..<2 {
            for file in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] where CaptureWriter.isSessionFile(file) {
                if unlinkat(fd, file, 0) != 0, errno != ENOENT {
                    throw PrivateFileError.cannotWrite(path + "/" + file, String(cString: strerror(errno)))
                }
            }
            if rmdir(path) == 0 || errno != ENOTEMPTY { return }
        }
    }

    /// True when a process with this pid exists.
    public static func processIsAlive(_ pid: pid_t) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    /// A new session name: this process's pid and a random part.
    public static func newSessionName(pid: pid_t = getpid()) -> String {
        "\(pid)-" + String(UInt32.random(in: 0...UInt32.max), radix: 16)
    }
}
