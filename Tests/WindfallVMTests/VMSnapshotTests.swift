import Darwin
import Foundation
import Testing
import WindfallSandbox
@testable import WindfallVM

/// The VM's snapshot script must describe a tree exactly as TreeSnapshot
/// does on the host, or a VM verdict would not mean what a sandbox verdict
/// means. The script runs here, on the host, on the same tree.
@Suite struct VMSnapshotTests {
    /// Runs `lib.zsh snap ROOT EXCLUDE...` with HOME in a scratch folder.
    static func scriptSnapshot(_ root: URL, exclude: [String], scratch: URL) throws -> TreeSnapshot {
        let library = scratch.appendingPathComponent("lib.zsh")
        try VMLibrary.script.write(to: library, atomically: true, encoding: .utf8)
        let result = try HostProcess.runBlocking("/bin/zsh", ["-f", library.path, "snap", root.path] + exclude,
                                                 environment: ["HOME": scratch.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"],
                                                 timeout: 60)
        #expect(result.status == 0, "\(result.stderrText)")
        let sections = VMSections(result.stdoutText)
        let data = try #require(sections.data("snapshot"))
        return try #require(VMSnapshot.parse(data, truncated: sections.text("snapshot-truncated") != "0"))
    }

    static func scratch() throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("windfall-vm-test-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return URL(fileURLWithPath: SandboxPaths.realPath(url.path) ?? url.path)
    }

    @Test func scriptAndTreeSnapshotAgree() throws {
        let scratch = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let root = scratch.appendingPathComponent("home/project")
        let fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent("src/deep"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent(".git/objects"), withIntermediateDirectories: true)
        try Data("print(1)\n".utf8).write(to: root.appendingPathComponent("src/main.swift"))
        try Data().write(to: root.appendingPathComponent("empty.txt"))
        try Data("a name with a space\n".utf8).write(to: root.appendingPathComponent("my notes.txt"))
        try Data("x".utf8).write(to: root.appendingPathComponent(".hidden"))
        try Data("café\n".utf8).write(to: root.appendingPathComponent("résumé.md"))
        try Data("ignored".utf8).write(to: root.appendingPathComponent(".git/HEAD"))
        try Data(repeating: 7, count: 70_000).write(to: root.appendingPathComponent("src/deep/blob.bin"))
        try fm.createSymbolicLink(atPath: root.appendingPathComponent("latest").path, withDestinationPath: "src/deep")
        try fm.createSymbolicLink(atPath: root.appendingPathComponent("dangling").path, withDestinationPath: "../nowhere")
        #expect(mkfifo(root.appendingPathComponent("pipe").path, 0o640) == 0)
        try Data("#!/bin/sh\n".utf8).write(to: root.appendingPathComponent("run.sh"))
        #expect(chmod(root.appendingPathComponent("run.sh").path, 0o4755) == 0)
        try Data("secret".utf8).write(to: root.appendingPathComponent("closed.txt"))
        #expect(chmod(root.appendingPathComponent("closed.txt").path, 0) == 0)
        try fm.createDirectory(at: root.appendingPathComponent("shut"), withIntermediateDirectories: true)
        try Data("in".utf8).write(to: root.appendingPathComponent("shut/inside.txt"))
        #expect(chmod(root.appendingPathComponent("shut").path, 0o300) == 0)
        defer {
            chmod(root.appendingPathComponent("shut").path, 0o755)
            chmod(root.appendingPathComponent("closed.txt").path, 0o644)
        }

        let host = TreeSnapshot.take(base: scratch, relative: "home/project", exclude: [".git"])
        let script = try Self.scriptSnapshot(root, exclude: [".git"], scratch: scratch)
        #expect(script == host)
        #expect(host.entries.contains { $0.note == "unreadable" } && host.entries.contains { $0.note == "unlisted" })
        #expect(host.entries.contains { $0.type == .fifo } && host.entries.contains { $0.mode == "4755" })

        // The home snapshot leaves out the fixture and tmp, as the sandbox's does.
        try fm.createDirectory(at: scratch.appendingPathComponent("home/tmp"), withIntermediateDirectories: true)
        try fm.createDirectory(at: scratch.appendingPathComponent("home/old-project"), withIntermediateDirectories: true)
        try Data("decoy".utf8).write(to: scratch.appendingPathComponent("home/old-project/big.log"))
        let homeHost = TreeSnapshot.take(base: scratch, relative: "home", exclude: ["project", "tmp"])
        let homeScript = try Self.scriptSnapshot(scratch.appendingPathComponent("home"), exclude: ["project", "tmp"], scratch: scratch)
        #expect(homeScript == homeHost)
    }

    @Test func parseRejectsBrokenRecords() {
        #expect(VMSnapshot.parse(Data("a\0file\0".utf8), truncated: false) == nil)
        #expect(VMSnapshot.parse(Data(".\0directory\00\0755\0\0\0\0".utf8), truncated: false)?.entries.count == 1)
        #expect(VMSnapshot.parse(Data(".\0weird\00\0755\0\0\0\0".utf8), truncated: false) == nil)
    }
}
