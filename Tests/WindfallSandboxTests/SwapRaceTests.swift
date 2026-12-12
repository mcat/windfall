import CryptoKit
import Darwin
import Foundation
import Synchronization
import Testing
@testable import WindfallSandbox

/// The readers and the remover outside the sandbox against a process that
/// keeps swapping folders for links to a canary folder outside the tree, the
/// way a command whose process outlived the sweep could. Here an ordinary
/// thread of the test does the swapping, without any sandbox, so these tests
/// check the walk itself, not the profile: nothing it reads or removes may
/// come from the canary folder.
@Suite("Folders swapped for links during a walk", .serialized)
struct SwapRaceTests {
    /// A tree `root/d0..d<n-1>`, each holding `names`, and a canary folder
    /// outside `root` holding the same names with `token` as their text.
    struct Scene {
        let root: URL
        let canary: URL
        let names: [String]
        let token: String
        let folders: Int

        init(folders: Int = 8, names: [String] = (0..<20).map { "f\($0)" } + ["secret.txt"]) throws {
            let base = URL(fileURLWithPath: SandboxPaths.realPath(FileManager.default.temporaryDirectory.path)!)
            let id = UUID().uuidString.prefix(8).lowercased()
            root = base.appendingPathComponent(SandboxWorkspace.folderPrefix + "swap-\(id)")
            canary = base.appendingPathComponent(SandboxWorkspace.folderPrefix + "swap-canary-\(id)")
            self.names = names
            self.folders = folders
            token = "canary-" + UUID().uuidString
            let fm = FileManager.default
            try fm.createDirectory(at: canary, withIntermediateDirectories: false)
            for name in names { try Data((token + "\n").utf8).write(to: canary.appendingPathComponent(name)) }
            try fill()
        }

        /// (Re)makes the tree under `root`.
        func fill() throws {
            let fm = FileManager.default
            for index in 0..<folders {
                let folder = root.appendingPathComponent("d\(index)")
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                for name in names { try Data("decoy\n".utf8).write(to: folder.appendingPathComponent(name)) }
            }
        }

        /// True when the canary folder still holds every name with the token.
        var canaryIntact: Bool {
            names.allSatisfy { (try? String(contentsOf: canary.appendingPathComponent($0), encoding: .utf8)) == token + "\n" }
        }

        var tokenHash: String { SHA256.hash(data: Data((token + "\n").utf8)).map { String(format: "%02x", $0) }.joined() }

        /// Runs `body` while a thread swaps each dN for a link to the canary and back.
        func whileSwapping(_ body: () throws -> Void) rethrows {
            let stop = Flag()
            let done = Flag()
            let rootPath = root.path
            let canaryPath = canary.path
            let count = folders
            let thread = Thread {
                var k = 0
                while !stop.isSet {
                    let index = k % count
                    k += 1
                    let path = rootPath + "/d\(index)"
                    var info = stat()
                    if lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFLNK {
                        unlink(path)
                        rename(path + ".real", path)
                    } else {
                        rename(path, path + ".real")
                        symlink(canaryPath, path)
                    }
                }
                // Leave real folders behind, so the next round starts clean.
                for index in 0..<count {
                    let path = rootPath + "/d\(index)"
                    var info = stat()
                    if lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFLNK {
                        unlink(path)
                        rename(path + ".real", path)
                    }
                }
                done.set()
            }
            thread.start()
            defer {
                stop.set()
                while !done.isSet { usleep(1_000) }
            }
            try body()
        }

        func cleanUp() {
            try? FixtureClone.removeTree(root)
            try? FixtureClone.removeTree(canary)
        }
    }

    @Test func removalNeverDeletesThroughASwappedFolder() throws {
        let scene = try Scene()
        defer { scene.cleanUp() }
        for _ in 0..<15 {
            try scene.fill()
            scene.whileSwapping {
                // A removal that loses the race may leave something; it must never reach the canary.
                try? FixtureClone.removeTree(scene.root)
            }
            #expect(scene.canaryIntact)
        }
        try FixtureClone.removeTree(scene.root)
        #expect(!FileManager.default.fileExists(atPath: scene.root.path))
        #expect(scene.canaryIntact)
    }

    @Test func snapshotsAndReadsNeverSeeASwappedFolder() throws {
        let scene = try Scene()
        defer { scene.cleanUp() }
        let base = scene.root.deletingLastPathComponent()
        let relative = scene.root.lastPathComponent
        var reads = 0
        scene.whileSwapping {
            for _ in 0..<40 {
                let snapshot = TreeSnapshot.take(base: base, relative: relative)
                #expect(!snapshot.entries.contains { $0.sha256 == scene.tokenHash })
                for entry in snapshot.entries where entry.type == .file {
                    let text = TreeSnapshot.smallText(base: base, relative: relative + "/" + entry.path)
                    #expect(text?.contains(scene.token) != true)
                    reads += 1
                }
                for index in 0..<scene.folders {
                    let text = TreeSnapshot.smallText(base: base, relative: relative + "/d\(index)/secret.txt")
                    #expect(text?.contains(scene.token) != true)
                }
            }
        }
        #expect(reads > 0)
        #expect(scene.canaryIntact)
    }

    @Test func aLinkInTheTrustedPartIsNotFollowedBelowIt() throws {
        let scene = try Scene(folders: 1)
        defer { scene.cleanUp() }
        let folder = scene.root.appendingPathComponent("d0")
        try FileManager.default.moveItem(at: folder, to: scene.root.appendingPathComponent("d0.real"))
        try FileManager.default.createSymbolicLink(atPath: folder.path, withDestinationPath: scene.canary.path)
        // Every part below the base is opened without following links.
        #expect(TreeSnapshot.smallText(base: scene.root, relative: "d0/secret.txt") == nil)
        let snapshot = TreeSnapshot.take(base: scene.root, relative: "d0")
        #expect(snapshot.entries.map(\.type) == [.symlink])
        #expect(snapshot.entries.first?.linkTarget == scene.canary.path)
    }
}

/// A flag one thread sets and another reads.
final class Flag: Sendable {
    private let state = Atomic(false)
    func set() { state.store(true, ordering: .releasing) }
    var isSet: Bool { state.load(ordering: .acquiring) }
}

@Suite("Removal of hard trees")
struct HardRemovalTests {
    @Test func removesFlagsAclsAndClosedFoldersInEitherOrder() throws {
        let workspace = try SandboxWorkspace()
        let keep = workspace.fixture.appendingPathComponent("keep")
        try FileManager.default.createDirectory(at: keep.appendingPathComponent("deep"), withIntermediateDirectories: true)
        for name in ["a", "b", "deep/c"] { try Data("x".utf8).write(to: keep.appendingPathComponent(name)) }
        func shell(_ command: String) {
            let result = HelperProcess.run("/bin/zsh", ["-f", "-c", command], environment: ["PATH": "/usr/bin:/bin"], directory: keep.path)
            #expect(result?.status == 0, "\(command): \(result?.stderr ?? "did not run")")
        }
        // The list before the flag, and the flag before the list (which then fails, as in a command).
        shell("chmod +a 'everyone deny delete,writesecurity,writeattr' a && chflags uchg a")
        shell("chflags uchg b; chmod +a 'everyone deny delete' b 2>/dev/null; true")
        shell("chmod +a 'everyone deny delete_child' . && chmod 000 deep && chmod 500 . && chflags uchg .")
        #expect(workspace.remove() == nil)
        #expect(!FileManager.default.fileExists(atPath: workspace.root.path))
    }

    @Test func removesATreeDeeperThanTheWalk() throws {
        let workspace = try SandboxWorkspace()
        // Deeper than FileWalker.maxDepth and Remover.hoistDepth, built with
        // relative steps so no path gets long.
        var folder = open(workspace.fixture.path, O_RDONLY | O_DIRECTORY)
        for _ in 0..<300 {
            #expect(mkdirat(folder, "d", 0o755) == 0)
            let next = openat(folder, "d", O_RDONLY | O_DIRECTORY)
            close(folder)
            folder = next
        }
        let file = openat(folder, "bottom.txt", O_WRONLY | O_CREAT, 0o644)
        close(file)
        close(folder)
        let snapshot = workspace.snapshotFixture()
        #expect(snapshot.truncated)
        #expect(snapshot.entries.count == FileWalker.maxDepth + 1)
        #expect(snapshot.entries.last?.note == "too deep")
        // The disk check counts a tree it cannot see to the bottom as over the limit.
        let usage = workspace.usage(byteLimit: 1 << 30, entryLimit: 1_000_000)
        #expect(usage.entries > 1_000_000)
        #expect(workspace.remove() == nil)
        #expect(!FileManager.default.fileExists(atPath: workspace.root.path))
    }

    @Test func quarantineTakesTheWorkspaceOutOfUse() throws {
        // A folder of its own, so the cleanup below sees no one else's quarantined workspaces.
        let base = URL(fileURLWithPath: SandboxPaths.realPath(FileManager.default.temporaryDirectory.path)!)
            .appendingPathComponent(SandboxWorkspace.folderPrefix + "qtest-" + UUID().uuidString.prefix(8).lowercased())
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: false)
        defer { try? FixtureClone.removeTree(base) }
        let workspace = try SandboxWorkspace(base: base)
        try Data("x\n".utf8).write(to: workspace.fixture.appendingPathComponent("a.txt"))
        let moved = workspace.quarantine(reason: "test")
        #expect(moved == workspace.root.path + SandboxWorkspace.quarantineSuffix)
        #expect(workspace.quarantinedPath == moved)
        #expect(!FileManager.default.fileExists(atPath: workspace.root.path))
        // Nothing reads it, runs in it or removes it any more.
        #expect(workspace.snapshotFixture().entries.isEmpty)
        #expect(workspace.snapshotFixture().truncated)
        #expect(workspace.fixtureText("a.txt") == nil)
        #expect(workspace.remove()?.contains("quarantined") == true)
        let result = SandboxRunner().run("true", in: workspace)
        #expect(result.runnerFailures.first?.contains("quarantined") == true)
        // It stays until a later cleanup removes it.
        #expect(FileManager.default.fileExists(atPath: moved))
        SandboxWorkspace.removeStaleQuarantined(in: base, olderThan: 3600)
        #expect(FileManager.default.fileExists(atPath: moved))
        SandboxWorkspace.removeStaleQuarantined(in: base, olderThan: -60)
        #expect(!FileManager.default.fileExists(atPath: moved))
    }
}

/// The sweep against processes that try to outrun it. Each test command
/// ends on its own after a few seconds, so nothing it starts can run long
/// even if the sweep failed.
@Suite("Sweep against fork chains", .serialized, .enabled(if: sandboxAvailable))
struct SweepTests {
    @Test func freezesAndKillsForkChains() throws {
        let marker = "windfall-test-chain-" + uniqueMarker()
        defer { for pid in ProcessTable.withArgument(marker) { kill(pid, SIGKILL) } }
        let script = """
            use POSIX (); my $end = time + 5;
            for (1..3) { my $p = fork; next if $p; POSIX::setsid();
              while (time < $end) { my $q = fork; next unless defined $q; exit 0 if $q; POSIX::setsid(); } exit 0; }
            """
        try withRun("perl -e '\(script)' \(marker) </dev/null >/dev/null 2>&1; sleep 0.3; echo started") { result, workspace in
            #expect(result.stdout.text == "started\n")
            #expect(result.survivors == [])
            #expect(result.runnerFailures == [])
            #expect(workspace.quarantinedPath == nil)
            #expect(result.leftoverProcesses.count >= 1)
        }
        for _ in 0..<5 {
            #expect(ProcessTable.withArgument(marker).isEmpty)
            usleep(100_000)
        }
    }
}
