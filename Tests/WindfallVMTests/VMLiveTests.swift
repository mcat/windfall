import Foundation
import Testing
import WindfallSandbox
@testable import WindfallVM

/// Runs in a real clone of the base VM. Skipped unless WINDFALL_VM_TESTS=1,
/// since it needs Tart, the base VM and its SSH key, and boots a clone.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["WINDFALL_VM_TESTS"] == "1"), .serialized)
struct VMLiveTests {
    static func canary() throws -> URL {
        let built = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/debug/\(VMCanary.fileName)")
        if FileManager.default.isExecutableFile(atPath: built.path) { return built }
        return try VMCanary.locate()
    }

    /// A template tarball: home/project with one file.
    static func template(in folder: URL) throws -> URL {
        let home = folder.appendingPathComponent("t/home/project")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try Data("first line\n".utf8).write(to: home.appendingPathComponent("todo.txt"))
        let tarball = folder.appendingPathComponent("t.tar")
        let made = try HostProcess.runBlocking("/usr/bin/tar", ["-cf", tarball.path, "-C", folder.appendingPathComponent("t").path, "home"],
                                               timeout: 30)
        #expect(made.status == 0)
        return tarball
    }

    @Test func runsACommandWithSetupProbesAndReset() async throws {
        let config = try VMConfig.load()
        let scratch = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("wf-vm-live-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let tarball = try Self.template(in: scratch)
        let pool = VMPool(config: config, canary: try Self.canary(), fingerprintProbes: ["pgrep -l postgres"], maxClones: 1)
        defer { VMRegistry.shared.cleanupAllSync() }
        let request = VMRunRequest(
            templateDigest: "test1", templateTarball: tarball, templateFolder: "project", folder: "project",
            setups: ["wf_listen 5432 postgres -D /usr/local/var/postgres"],
            command: "pgrep -l postgres; echo done > new.txt; curl -s -m 3 https://example.com >/dev/null; print curl=$?",
            probes: ["pgrep -l postgres", "lsof -nP -iTCP:5432 -sTCP:LISTEN"])
        let (result, reach) = try await pool.run(fresh: false) { clone in
            let result = await VMSession.run(request, on: clone)
            return ((result, clone.identity.hostReach), result.restored)
        }
        await pool.shutdown()
        // The init step found out whether the clone reaches the host; either answer is a finding, unknown is not.
        #expect(reach.state != .unknown && VMCommandLines.isAddress(reach.host), "\(reach)")
        #expect(result.failure == nil, "\(result.failure ?? "")")
        #expect(result.status == 0 && !result.timedOut)
        let normalizer = VMNormalizer(pids: result.pids, ip: "", mac: "", commandFile: result.commandFile)
        let stdout = normalizer.normalize(String(decoding: result.stdout, as: UTF8.self))
        #expect(stdout.contains("PID_1 postgres"), "\(stdout)")
        #expect(stdout.contains("curl=") && !stdout.contains("curl=0"), "the VM reached the internet: \(stdout)")
        #expect(normalizer.normalize(result.probes).contains("postgres PID_1"), "\(result.probes)")
        let diff = TreeDiff(from: result.beforeFixture, to: result.afterFixture)
        #expect(diff.added == ["new.txt"])
        #expect(result.restored, "\(result.restoreReport ?? "")")
        #expect(VMRegistry.shared.liveNames.isEmpty)
    }
}
