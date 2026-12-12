import Foundation
import Testing

/// `tools/with-test-home.sh`, which `make test` runs `swift test` through. It
/// gives the run a windfall home of its own with the outcome log on, and
/// fails the run when anything there changed.
@Suite struct TestHomeGuardTests {
    static let script = ShellScriptTests.repoRoot.appending(path: "tools/with-test-home.sh").path

    /// Runs `command` with `sh -c` under the guard. Returns stderr and the guard's status.
    static func guarded(_ command: String, environment extra: [String: String] = [:]) throws -> (err: String, status: Int32) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wf-guard-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [script, "/bin/sh", "-c", command]
        var environment = ["PATH": "/usr/bin:/bin", "HOME": folder.path, "TMPDIR": folder.path + "/"]
        environment.merge(extra) { $1 }
        process.environment = environment
        let err = Pipe()
        process.standardError = err
        process.standardOutput = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let data = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (String(decoding: data, as: UTF8.self), process.terminationStatus)
    }

    /// The run's own status when the home is as it was, 1 when it changed.
    @Test(arguments: [
        ("true", 0), ("exit 3", 3),
        (": > \"$WINDFALL_HOME/outcomes.jsonl\"", 1),
        ("rm \"$WINDFALL_HOME/outcomes-on\"", 1),
        ("echo x > \"$WINDFALL_HOME/outcomes-on\"", 1),
        ("mkdir \"$WINDFALL_HOME/capture\"", 1),
    ] as [(String, Int32)])
    func failsARunThatChangedItsHome(command: String, status: Int32) throws {
        let run = try Self.guarded(command)
        #expect(run.status == status, "\(run.err)")
        #expect(run.err.hasPrefix("Test run with its own windfall home failed") == (status == 1), "\(run.err)")
    }

    /// A zsh line that starts with a space exports WINDFALL_OUTCOME_ID=private,
    /// and windfall starts no record for it. The guard drops the variable, so
    /// a test that writes to the outcome log is caught whatever line started
    /// `make test`.
    @Test func anInheritedPrivateLineHidesNoWrite() throws {
        let writesUnlessPrivate = "[ \"${WINDFALL_OUTCOME_ID-}\" = private ] || : > \"$WINDFALL_HOME/outcomes.jsonl\""
        let run = try Self.guarded(writesUnlessPrivate, environment: ["WINDFALL_OUTCOME_ID": "private"])
        #expect(run.status == 1, "\(run.err)")
        #expect(run.err.contains("changed outcomes.jsonl"), "\(run.err)")
    }
}
