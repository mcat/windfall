import Foundation
import Synchronization
import Testing
import WindfallKit
@testable import WindfallRecall

/// A fresh temp directory per test, removed afterwards.
final class TempDir {
    let url: URL
    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("windfall-recall-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }
    func write(_ name: String, _ text: String) throws {
        try Data(text.utf8).write(to: url.appendingPathComponent(name))
    }
}

/// Collects warnings from the loader.
final class Warnings: Sendable {
    private let lines = Mutex<[String]>([])
    var all: [String] { lines.withLock { $0 } }
    var sink: RecipeStore.Warning { { line in self.lines.withLock { $0.append(line) } } }
}

@Suite struct StoreTests {
    let sample = Recipe(request: "list files", command: "ls -la", tags: ["ls"], risk: .safe)

    @Test func loadsDirectoryAndSkipsBadFiles() throws {
        let dir = try TempDir()
        try dir.write("a.json", #"[{"request":"one","command":"echo 1","tags":[],"risk":"safe"}]"#)
        try dir.write("b.json", "{ not json")
        try dir.write("c.json", #"[{"request":"two","command":"echo 2","tags":["x"],"risk":"caution"}]"#)
        try dir.write("d.json", #"[{"request":"three"}]"#)
        try dir.write("notes.txt", "ignored")
        let warnings = Warnings()
        let recipes = RecipeStore.loadDirectory(dir.url, warn: warnings.sink)
        #expect(recipes.map(\.request) == ["one", "two"])
        #expect(warnings.all.count == 2)
        #expect(warnings.all.contains { $0.contains("b.json") })
        #expect(warnings.all.contains { $0.contains("d.json") })
    }

    @Test func missingDirectoryWarnsAndReturnsEmpty() {
        let warnings = Warnings()
        let url = URL(fileURLWithPath: "/nonexistent/windfall-\(UUID().uuidString)")
        #expect(RecipeStore.loadDirectory(url, warn: warnings.sink).isEmpty)
        #expect(warnings.all.count == 1)
    }

    @Test func environmentOverrideWins() throws {
        let dir = try TempDir()
        try dir.write("x.json", #"[{"request":"from override","command":"true","tags":[],"risk":"safe"}]"#)
        let env = [RecipeStore.overrideEnvironmentKey: dir.url.path]
        #expect(RecipeStore.libraryDirectory(environment: env)?.standardizedFileURL == dir.url.standardizedFileURL)
        let store = RecipeStore.load(history: nil, environment: env, warn: { _ in })
        #expect(store.bundled.map(\.request) == ["from override"])
    }

    @Test func bundledLibraryLoads() {
        #expect(RecipeStore.bundledDirectory != nil)
        let warnings = Warnings()
        _ = RecipeStore.load(history: nil, environment: [:], warn: warnings.sink)
        // Other files may still be in progress; only the folder must be readable.
        #expect(!warnings.all.contains { $0.contains("cannot read recipes directory") })
    }

    @Test func historyLoadToleratesBadLines() throws {
        let dir = try TempDir()
        let line = String(decoding: try JSONEncoder().encode(sample), as: UTF8.self)
        try dir.write("history.jsonl", "\(line)\nnot json\n\n{\"request\":1}\n\(line)\n")
        let warnings = Warnings()
        let log = HistoryLog(fileURL: dir.url.appendingPathComponent("history.jsonl"))
        #expect(log.load(warn: warnings.sink) == [sample, sample])
        #expect(warnings.all.count == 1)
    }

    @Test func missingHistoryIsEmpty() throws {
        let dir = try TempDir()
        let log = HistoryLog(fileURL: dir.url.appendingPathComponent("none/history.jsonl"))
        #expect(log.load(warn: { _ in }).isEmpty)
    }

    @Test func appendCreatesDirectoryAndDedupes() throws {
        let dir = try TempDir()
        let log = HistoryLog(fileURL: dir.url.appendingPathComponent("sub/history.jsonl"))
        let other = Recipe(request: "show disk", command: "df -h", risk: .safe)
        try log.append(sample)
        try log.append(other)
        var again = sample
        again.request = "  List   FILES "
        again.notes = "newer"
        try log.append(again)
        let loaded = log.load(warn: { _ in })
        #expect(loaded.count == 2)
        #expect(loaded.last?.notes == "newer")
        #expect(loaded.first == other)
    }

    @Test func appendCapsAndDropsOldest() throws {
        let dir = try TempDir()
        let log = HistoryLog(fileURL: dir.url.appendingPathComponent("history.jsonl"), maxEntries: 5)
        for i in 0..<8 {
            try log.append(Recipe(request: "r\(i)", command: "echo \(i)", risk: .safe))
        }
        let loaded = log.load(warn: { _ in })
        #expect(loaded.map(\.request) == ["r3", "r4", "r5", "r6", "r7"])
        let text = try String(contentsOf: log.fileURL, encoding: .utf8)
        #expect(text.split(separator: "\n").count == 5)
    }

    @Test func defaultCapIs2000() {
        #expect(HistoryLog(fileURL: URL(fileURLWithPath: "/dev/null")).maxEntries == 2000)
    }

    @Test func storeMergesHistoryAndBoostsIt() throws {
        let dir = try TempDir()
        let lib = dir.url.appendingPathComponent("lib", isDirectory: true)
        try FileManager.default.createDirectory(at: lib, withIntermediateDirectories: true)
        try Data(#"""
        [{"request":"show listening ports","command":"netstat -anv","tags":[],"risk":"safe"},
         {"request":"list files","command":"ls -la","tags":["ls"],"risk":"safe"}]
        """#.utf8).write(to: lib.appendingPathComponent("a.json"))
        let log = HistoryLog(fileURL: dir.url.appendingPathComponent("history.jsonl"))
        try log.append(sample)
        try log.append(Recipe(request: "show listening ports", command: "netstat -an", risk: .safe))

        let store = RecipeStore.load(libraryDirectory: lib, history: log, warn: { _ in })
        #expect(store.bundled.count == 2)
        #expect(store.personal.count == 2)
        // The bundled copy of "list files" is a duplicate of a personal entry.
        #expect(store.entries.count == 3)
        #expect(store.entries.filter { $0.origin == .personal }.count == 2)
        // The recipes themselves say where they came from, for the prompt (untrustedInPrompt).
        #expect(store.entries.map(\.recipe.origin) == [.personal, .personal, nil])
        #expect(store.entries.allSatisfy { ($0.recipe.origin == .personal) == ($0.origin == .personal) })
        let top = store.retriever().search("listening ports", limit: 2)
        #expect(top.first?.entry.origin == .personal)
        #expect(top.first?.entry.recipe.command == "netstat -an")
    }
}
