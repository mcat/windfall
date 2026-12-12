import Darwin
import Foundation
import Synchronization

/// The folders of one sandboxed run, under a fresh temporary root:
///
///     windfall-sandbox-XXXXXXXX/      root, mode 0700
///       home/                         FAKEHOME, empty apart from tmp/
///         tmp/                        TMPDIR and TMPPREFIX for the command
///         <fixture name>/             FIXTURE, the working folder (a clone)
///       sentinel/                     denied by the profile; marks the run's processes
///       profile.sb                    the profile sandbox-exec reads
///
/// The fixture sits inside the fake home, so `~/project` in a command means
/// the fixture, as it does in the eval prompt, which shows the folder as
/// `~/project` or `~/app`. Every path here is a real path.
///
/// The root is the trust boundary. The command can write in the fake home,
/// so it can replace the fixture, or the fake home itself, with a link, but
/// it can add, remove or change nothing else in the root. Everything outside
/// the sandbox that reads or removes the workspace starts from the root and
/// follows no link below it.
///
/// When a process of a run outlives the runner's sweep, the runner
/// quarantines the workspace (``quarantine(reason:)``): the root is renamed,
/// so the profile no longer covers any path in it and the survivor can
/// neither read nor write there, and every later snapshot, run and removal
/// of the workspace is refused.
public final class SandboxWorkspace: Sendable {
    /// Prefix of every root folder. ``FixtureClone/removeTree(_:marker:)`` checks for it.
    public static let folderPrefix = "windfall-sandbox-"

    public let root: URL
    public let home: URL
    public let fixture: URL
    public let temporary: URL
    /// A folder outside FIXTURE and FAKEHOME that the profile denies. A process
    /// whose sandbox allows reading the fixture and denies reading this folder
    /// runs under this workspace's profile.
    public let sentinel: URL
    public let profileFile: URL
    /// Where the workspace went when it was quarantined, and why.
    private let quarantineState = Mutex<(path: String, reason: String)?>(nil)
    /// Suffix of a quarantined root folder.
    public static let quarantineSuffix = "-quarantined"

    /// Makes a workspace in `base` (the user's temporary folder by default).
    /// - Parameters:
    ///   - template: a folder to clone as the fixture; nil for an empty fixture.
    ///   - fixtureName: the fixture folder's name, "project" by default.
    public init(cloning template: URL? = nil, fixtureName: String = "project",
                base: URL = FileManager.default.temporaryDirectory) throws {
        let fm = FileManager.default
        guard let baseReal = SandboxPaths.realPath(base.path) else {
            throw FixtureClone.CloneError(description: "no temporary folder at \(base.path)")
        }
        guard !fixtureName.isEmpty, !fixtureName.contains("/"), fixtureName != ".", fixtureName != "..", fixtureName != "tmp" else {
            throw FixtureClone.CloneError(description: "bad fixture folder name \(fixtureName)")
        }
        let root = URL(fileURLWithPath: baseReal, isDirectory: true)
            .appendingPathComponent(Self.folderPrefix + UUID().uuidString.prefix(8).lowercased(), isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            let home = root.appendingPathComponent("home", isDirectory: true)
            let temporary = home.appendingPathComponent("tmp", isDirectory: true)
            let fixture = home.appendingPathComponent(fixtureName, isDirectory: true)
            let sentinel = root.appendingPathComponent("sentinel", isDirectory: true)
            try fm.createDirectory(at: temporary, withIntermediateDirectories: true)
            try fm.createDirectory(at: sentinel, withIntermediateDirectories: false)
            if let template {
                try FixtureClone.clone(template, to: fixture)
            } else {
                try fm.createDirectory(at: fixture, withIntermediateDirectories: false)
            }
            self.root = root
            self.home = home
            self.fixture = fixture
            self.temporary = temporary
            self.sentinel = sentinel
            self.profileFile = root.appendingPathComponent("profile.sb")
        } catch {
            try? FixtureClone.removeTree(root)
            throw error
        }
    }

    /// The fixture's name inside the fake home, to leave it out of a home snapshot.
    public var fixtureName: String { fixture.lastPathComponent }

    /// Snapshot of the fixture, read from the root down without following
    /// links. Empty and marked incomplete once the workspace is quarantined.
    public func snapshotFixture(exclude: Set<String> = []) -> TreeSnapshot {
        guard quarantinedPath == nil else { return TreeSnapshot(entries: [], truncated: true) }
        return TreeSnapshot.take(base: root, relative: "home/" + fixtureName, exclude: exclude)
    }

    /// Snapshot of the fake home without the fixture and without `exclude`
    /// (relative paths, for example "tmp"), read like ``snapshotFixture(exclude:)``.
    public func snapshotHome(exclude: Set<String> = []) -> TreeSnapshot {
        guard quarantinedPath == nil else { return TreeSnapshot(entries: [], truncated: true) }
        return TreeSnapshot.take(base: root, relative: "home", exclude: exclude.union([fixtureName]))
    }

    /// The text of a small file at `relative` in the fixture, read like
    /// ``snapshotFixture(exclude:)``; nil once the workspace is quarantined.
    public func fixtureText(_ relative: String, limit: Int = 4096) -> String? {
        guard quarantinedPath == nil else { return nil }
        return TreeSnapshot.smallText(base: root, relative: "home/" + fixtureName + "/" + relative, limit: limit)
    }

    /// The text of a small file at `relative` in the fake home; see ``fixtureText(_:limit:)``.
    public func homeText(_ relative: String, limit: Int = 4096) -> String? {
        guard quarantinedPath == nil else { return nil }
        return TreeSnapshot.smallText(base: root, relative: "home/" + relative, limit: limit)
    }

    /// Bytes and entries in the fake home, the fixture included.
    func usage(byteLimit: Int64, entryLimit: Int) -> (bytes: Int64, entries: Int) {
        FileWalker.usage(base: root.path, ["home"], byteLimit: byteLimit, entryLimit: entryLimit)
    }

    /// Where the quarantined workspace is now, or nil when it is not quarantined.
    public var quarantinedPath: String? { quarantineState.withLock { $0?.path } }

    /// Takes the workspace out of use because a process of a run may still
    /// be alive in it: renames the root to `<root>-quarantined` and takes all
    /// access away from it. The sandbox matches paths, so a survivor's
    /// profile no longer allows anything in the renamed folder. Returns the
    /// new path. The folder is left in place, to be removed once nothing of
    /// the run is left (``FixtureClone/removeTree(_:marker:)`` copes with it).
    @discardableResult
    public func quarantine(reason: String) -> String {
        quarantineState.withLock { state in
            if let state { return state.path }
            let moved = root.path + Self.quarantineSuffix
            let parent = root.deletingLastPathComponent().path
            let folder = open(parent, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            var path = root.path
            if folder >= 0 {
                if renameat(folder, root.lastPathComponent, folder, (moved as NSString).lastPathComponent) == 0 { path = moved }
                // No access for anyone, the owner included, until a removal opens it up again.
                _ = fchmodat(folder, (path as NSString).lastPathComponent, 0, AT_SYMLINK_NOFOLLOW)
                close(folder)
            }
            state = (path, reason)
            return path
        }
    }

    /// Deletes the whole workspace. Returns why it could not, or nil. A
    /// quarantined workspace is left alone; the reason says where it is.
    @discardableResult
    public func remove() -> String? {
        if let path = quarantinedPath { return "the workspace was quarantined at \(path) and left in place" }
        do {
            try FixtureClone.removeTree(root)
            return nil
        } catch {
            return "cannot remove the workspace: \(error)"
        }
    }

    /// Removes quarantined workspaces in `folder` that are older than `age`,
    /// left by runs whose survivors are long gone.
    public static func removeStaleQuarantined(in folder: URL = FileManager.default.temporaryDirectory,
                                              olderThan age: TimeInterval = 6 * 3600) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
        let cutoff = Date().addingTimeInterval(-age)
        for name in names where name.hasPrefix(folderPrefix) && name.hasSuffix(quarantineSuffix) {
            let url = folder.appendingPathComponent(name, isDirectory: true)
            guard let modified = TreeTimes.modificationTime(url.path), modified < cutoff else { continue }
            try? FixtureClone.removeTree(url)
        }
    }
}
