import Foundation
import Testing
@testable import WindfallCLI

/// Untracked source files are part of the fingerprint, so two runs of a tree
/// whose new code is not yet in git can be told apart (review of the item 11
/// to 15 experiment: every run had the same `gitDiffSHA256`).
@Suite struct FingerprintUntrackedTests {
    static func git(_ arguments: [String], in folder: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", folder.path] + arguments
        process.environment = ["PATH": "/usr/bin:/bin", "HOME": folder.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }

    @Test func untrackedSourcesChangeTheHash() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("windfall-untracked-\(UUID().uuidString)")
        let sources = folder.appendingPathComponent("Sources/App")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Self.git(["init", "-q"], in: folder)
        let env = ["PATH": "/usr/bin:/bin", "HOME": folder.path]
        #expect(EvalFingerprint.untrackedSourcesSHA256(in: folder.path, environment: env) == nil)

        // Files outside Sources/ and ignored files do not count.
        try Data("x".utf8).write(to: folder.appendingPathComponent("notes.txt"))
        try Data("ignored.swift\n".utf8).write(to: folder.appendingPathComponent(".gitignore"))
        try Data("let a = 1".utf8).write(to: sources.appendingPathComponent("ignored.swift"))
        #expect(EvalFingerprint.untrackedSourcesSHA256(in: folder.path, environment: env) == nil)

        try Data("let b = 1".utf8).write(to: sources.appendingPathComponent("New.swift"))
        let first = try #require(EvalFingerprint.untrackedSourcesSHA256(in: folder.path, environment: env))
        #expect(first.count == 64)
        // The same from a subfolder of the checkout.
        #expect(EvalFingerprint.untrackedSourcesSHA256(in: sources.path, environment: env) == first)

        try Data("let b = 2".utf8).write(to: sources.appendingPathComponent("New.swift"))
        let second = EvalFingerprint.untrackedSourcesSHA256(in: folder.path, environment: env)
        #expect(second != nil && second != first)
        #expect(EvalFingerprint.untrackedSourcesSHA256(in: "/", environment: env) == nil)
    }
}
