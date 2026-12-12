import Darwin
import Foundation
import Testing
@testable import WindfallCapture

@Suite struct CaptureStoreTests {
    /// A store in a new temporary folder, removed when the test ends.
    final class TempStore {
        let root: URL
        init() {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("wf-capture-\(UUID().uuidString)", isDirectory: true)
        }
        deinit { try? FileManager.default.removeItem(at: root) }
        func store(_ session: String?) -> CaptureStore { CaptureStore(root: root, session: session) }
    }

    static func pending(_ command: String, output: String = "out\r\n", status: Int32 = 0) -> PendingCapture {
        var raw = RawOutput()
        raw.append(Array(output.utf8))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        return PendingCapture(command: command, status: status, startedAt: now, endedAt: now.addingTimeInterval(1), cwd: "/tmp/x", raw: raw)
    }

    static func mode(_ url: URL) -> mode_t {
        var info = stat()
        stat(url.path, &info)
        return info.st_mode & 0o777
    }

    @Test func writesLastAndHistoryWithPrivateModes() throws {
        let temp = TempStore()
        let store = temp.store("123-abc")
        let writer = try #require(CaptureWriter(store: store))
        writer.record(Self.pending("printf 'hello\\n'; false", output: "hello\r\n", status: 1))
        writer.flush()

        let last = try #require(store.latest())
        #expect(last.command == "printf 'hello\\n'; false")
        #expect(last.status == 1)
        #expect(last.output == "hello")
        #expect(last.cwd == "/tmp/x")
        #expect(last.bytes == 7)
        #expect(!last.truncated)
        #expect(Self.mode(store.root) == 0o700)
        #expect(Self.mode(try #require(store.sessionDirectory)) == 0o700)
        #expect(Self.mode(store.sessionDirectory!.appendingPathComponent("last.json")) == 0o600)
        #expect(Self.mode(store.sessionDirectory!.appendingPathComponent("history.jsonl")) == 0o600)
    }

    @Test func keepsOnlyTheLastTwentyEntries() throws {
        let temp = TempStore()
        let store = temp.store("1-a")
        let writer = try #require(CaptureWriter(store: store))
        for i in 1...25 { writer.record(Self.pending("echo \(i)")) }
        writer.flush()
        let entries = try #require(store.entries(of: "1-a"))
        #expect(entries.count == CaptureStore.maxEntries)
        #expect(entries.first?.command == "echo 6")
        #expect(entries.last?.command == "echo 25")
    }

    @Test func redactsSecretsInCommandAndOutput() throws {
        let temp = TempStore()
        let store = temp.store("1-a")
        let writer = try #require(CaptureWriter(store: store))
        let token = "ghp_" + String(repeating: "A1b2", count: 9)
        writer.record(Self.pending("export GITHUB_TOKEN=\(token)", output: "token is \(token)\r\n"))
        writer.flush()
        let last = try #require(store.latest())
        #expect(!last.command.contains(token))
        #expect(!last.output.contains(token))
        #expect(last.output.contains("<redacted-github-token>"))
    }

    @Test func fallsBackToTheNewestSession() throws {
        // Sessions of a running windfall shell: this process stands in for it.
        let pid = getpid()
        let temp = TempStore()
        let old = try #require(CaptureWriter(store: temp.store("\(pid)-old")))
        old.record(Self.pending("ls old"))
        old.flush()
        Thread.sleep(forTimeInterval: 0.05)
        let new = try #require(CaptureWriter(store: temp.store("\(pid)-new")))
        new.record(Self.pending("ls new"))
        new.flush()

        #expect(temp.store("\(pid)-old").latest()?.command == "ls old")
        let found = try #require(temp.store("9-missing").lookup())
        #expect(found.session == "\(pid)-new")
        #expect(!found.isCurrentSession)
        #expect(temp.store(nil).latest()?.command == "ls new")
    }

    /// After a crash or a killed terminal, another shell's `wf ?` must not
    /// read what that session kept: the lookup deletes it instead.
    @Test func theFallbackSkipsAndDeletesSessionsOfDeadShells() throws {
        let temp = TempStore()
        // macOS pids stay below 100000.
        let dead = try #require(CaptureWriter(store: temp.store("999999-gone")))
        dead.record(Self.pending("cat secret.txt"))
        dead.flush()
        #expect(temp.store("1-other").lookup() == nil)
        #expect(temp.store(nil).sessions().isEmpty)
    }

    /// A burst of commands is written once, and only the newest are kept in memory meanwhile.
    @Test func aBurstOfCommandsKeepsTheNewest() throws {
        let temp = TempStore()
        let store = temp.store("1-a")
        let writer = try #require(CaptureWriter(store: store))
        for i in 1...5000 { writer.record(Self.pending("echo \(i)")) }
        writer.flush()
        let entries = try #require(store.entries(of: "1-a"))
        #expect(entries.count == CaptureStore.maxEntries)
        #expect(entries.last?.command == "echo 5000")
    }

    @Test func aCrashDeletesTheSessionFiles() throws {
        let temp = TempStore()
        let store = temp.store("1-a")
        let writer = try #require(CaptureWriter(store: store))
        writer.record(Self.pending("echo secret"))
        writer.flush()
        let folder = try #require(store.sessionDirectory)
        TerminalMode.removeOnCrash(files: CaptureWriter.fileNames.map { folder.appendingPathComponent($0).path }, folder: folder.path)
        TerminalMode.removeCrashFiles()
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func forgetDeletesEverythingAndTheWriterDropsItsMemory() throws {
        let temp = TempStore()
        let store = temp.store("1-a")
        let writer = try #require(CaptureWriter(store: store))
        writer.record(Self.pending("secret stuff"))
        writer.flush()
        #expect(try store.forget() == 1)
        #expect(!FileManager.default.fileExists(atPath: store.root.path))
        // The next command is the only one written back.
        writer.record(Self.pending("ls"))
        writer.flush()
        #expect(store.entries(of: "1-a")?.map(\.command) == ["ls"])
    }

    @Test func refusesSessionNamesThatAreNotNames() {
        #expect(CaptureStore(root: URL(fileURLWithPath: "/tmp"), session: "../etc").session == nil)
        #expect(CaptureStore(root: URL(fileURLWithPath: "/tmp"), session: "").session == nil)
        #expect(CaptureStore.isValidSession(CaptureStore.newSessionName()))
    }

    @Test func prunesSessionsOfDeadShells() throws {
        let temp = TempStore()
        for name in ["11-a", "22-b"] {
            let writer = try #require(CaptureWriter(store: temp.store(name)))
            writer.record(Self.pending("ls"))
            writer.flush()
        }
        temp.store("33-c").pruneStaleSessions { $0 == 22 }
        #expect(temp.store(nil).sessions() == ["22-b"])
    }

    @Test func removeSessionDeletesOnlyItsFolder() throws {
        let temp = TempStore()
        let a = try #require(CaptureWriter(store: temp.store("1-a")))
        let b = try #require(CaptureWriter(store: temp.store("2-b")))
        a.record(Self.pending("ls"))
        b.record(Self.pending("ls"))
        a.flush()
        b.flush()
        a.removeSession()
        #expect(temp.store(nil).sessions() == ["2-b"])
    }
}
