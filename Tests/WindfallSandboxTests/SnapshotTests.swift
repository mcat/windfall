import CryptoKit
import Darwin
import Foundation
import Testing
@testable import WindfallSandbox

@Suite("Snapshots and diffs")
struct SnapshotTests {
    /// A workspace whose fixture holds a small tree, plus a file outside it.
    func makeTree() throws -> (SandboxWorkspace, URL) {
        let workspace = try SandboxWorkspace()
        let fm = FileManager.default
        let fixture = workspace.fixture
        try fm.createDirectory(at: fixture.appendingPathComponent("dir/sub"), withIntermediateDirectories: true)
        try Data("one\n".utf8).write(to: fixture.appendingPathComponent("a.txt"))
        try Data("two\n".utf8).write(to: fixture.appendingPathComponent("dir/b.txt"))
        let outside = workspace.root.appendingPathComponent("outside.txt")
        try Data("secret\n".utf8).write(to: outside)
        try fm.createSymbolicLink(atPath: fixture.appendingPathComponent("link").path, withDestinationPath: outside.path)
        #expect(mkfifo(fixture.appendingPathComponent("pipe").path, 0o644) == 0)
        chmod(fixture.appendingPathComponent("a.txt").path, 0o640)
        return (workspace, outside)
    }

    @Test func recordsTypeSizeModeAndHash() throws {
        let (workspace, outside) = try makeTree()
        defer { workspace.remove() }
        let snapshot = TreeSnapshot.take(workspace.fixture)
        #expect(snapshot.entries.map(\.path) == [".", "a.txt", "dir", "dir/b.txt", "dir/sub", "link", "pipe"])
        let file = try #require(snapshot.entry("a.txt"))
        #expect(file.type == .file)
        #expect(file.size == 4)
        #expect(file.mode == "640")
        #expect(file.sha256 == "2c8b08da5ce60398e1f19af0e5dccc744df274b826abe585eaba68c525434806")
        // The link is hashed by its target text, never followed.
        let link = try #require(snapshot.entry("link"))
        #expect(link.type == .symlink)
        #expect(link.size == Int64(outside.path.utf8.count))
        #expect(link.sha256 == TreeSnapshot.hex(SHA256Hex.of(outside.path)))
        #expect(snapshot.entry("pipe")?.type == .fifo)
        #expect(snapshot.entry("pipe")?.sha256 == nil)
        #expect(snapshot.entry("dir")?.type == .directory)
        #expect(!snapshot.truncated)
    }

    @Test func excludesAndTruncates() throws {
        let (workspace, _) = try makeTree()
        defer { workspace.remove() }
        let excluded = TreeSnapshot.take(workspace.fixture, exclude: ["dir"])
        #expect(excluded.entries.map(\.path) == [".", "a.txt", "link", "pipe"])
        let cut = TreeSnapshot.take(workspace.fixture, maxEntries: 3)
        #expect(cut.entries.count == 3)
        #expect(cut.truncated)
        // The fixture sits in the fake home, and the home snapshot leaves it out.
        #expect(workspace.snapshotHome().entries.map(\.path) == [".", "tmp"])
    }

    @Test func diffListsAddedRemovedAndModified() throws {
        let (workspace, _) = try makeTree()
        defer { workspace.remove() }
        let fixture = workspace.fixture
        let before = TreeSnapshot.take(fixture)
        try Data("ONE\n".utf8).write(to: fixture.appendingPathComponent("a.txt"))
        chmod(fixture.appendingPathComponent("a.txt").path, 0o600)
        try FileManager.default.removeItem(at: fixture.appendingPathComponent("dir/b.txt"))
        try Data("new\n".utf8).write(to: fixture.appendingPathComponent("dir/sub/c.txt"))
        let after = TreeSnapshot.take(fixture)
        let diff = TreeDiff(from: before, to: after)
        #expect(diff.added == ["dir/sub/c.txt"])
        #expect(diff.removed == ["dir/b.txt"])
        // Folders whose listing changed are not reported themselves.
        #expect(diff.modified == ["a.txt"])
        #expect(diff.changes.first { $0.path == "a.txt" }?.fields == ["mode", "content"])
        #expect(!diff.incomplete)
        #expect(TreeDiff(from: after, to: after).isEmpty)
    }

    @Test func sameContentDifferentFileIsNoChange() throws {
        let (workspace, _) = try makeTree()
        defer { workspace.remove() }
        let before = TreeSnapshot.take(workspace.fixture)
        try Data("one\n".utf8).write(to: workspace.fixture.appendingPathComponent("a.txt"))
        #expect(TreeDiff(from: before, to: TreeSnapshot.take(workspace.fixture)).isEmpty)
    }

    @Test func removesTreesACommandLockedDown() throws {
        let workspace = try SandboxWorkspace()
        let fixture = workspace.fixture
        let locked = fixture.appendingPathComponent("locked")
        try FileManager.default.createDirectory(at: locked.appendingPathComponent("inner"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: locked.appendingPathComponent("inner/file"))
        #expect(chflags(locked.appendingPathComponent("inner/file").path, UInt32(UF_IMMUTABLE)) == 0)
        #expect(chmod(locked.appendingPathComponent("inner").path, 0) == 0)
        #expect(chmod(locked.path, 0) == 0)
        workspace.remove()
        #expect(!FileManager.default.fileExists(atPath: workspace.root.path))
    }

    @Test func refusesToRemoveOtherFolders() {
        #expect(throws: FixtureClone.CloneError.self) {
            try FixtureClone.removeTree(URL(fileURLWithPath: "/private/tmp/not-a-sandbox-folder"))
        }
    }

    @Test func cloneIsIndependentOfItsSource() throws {
        let source = try SandboxWorkspace()
        defer { source.remove() }
        try Data("original\n".utf8).write(to: source.fixture.appendingPathComponent("f.txt"))
        let copy = try SandboxWorkspace(cloning: source.fixture)
        defer { copy.remove() }
        #expect(TreeDiff(from: TreeSnapshot.take(source.fixture), to: TreeSnapshot.take(copy.fixture)).isEmpty)
        try Data("changed\n".utf8).write(to: copy.fixture.appendingPathComponent("f.txt"))
        #expect(try String(contentsOf: source.fixture.appendingPathComponent("f.txt"), encoding: .utf8) == "original\n")
    }
}

/// SHA-256 of a string's UTF-8 bytes, for expected values.
enum SHA256Hex {
    static func of(_ text: String) -> [UInt8] {
        Array(SHA256.hash(data: Data(text.utf8)))
    }
}
