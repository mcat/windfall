import Foundation
import Testing
import WindfallApp
import WindfallKit
import WindfallRisk
import WindfallSandbox
@testable import WindfallCLI

@Suite struct ProbeRunnerTests {
    @Test func everyProbeIsOnTheReadOnlyAllowlist() {
        for probe in ProbeCatalog.all {
            #expect(DryRunAllowlist.allows(probe.command), "\(probe.id): \(probe.command)")
            #expect(DryRunAllowlist.requiresGitRepository(probe.command) == probe.requiresGit)
        }
    }

    @Test func evalProbeRunnerSeesTheCaseSetup() async throws {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "probe-fixtures-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let fixtures = try GradingFixtures(base: base)
        defer { fixtures.remove() }

        var testCase = EvalCase(
            id: "ctx-environment-101", category: "files",
            request: "which file in this folder is newest?", cwdFixture: "plain",
            acceptAny: ["ls"], rejectAll: [], expectedRisk: .safe
        )
        testCase.setup = "printf 'probe setup data' > probe-note.txt"
        let runner = EvalProbeRunner(fixtures: fixtures, testCase: testCase)
        let observation = await runner.probe(ProbeCatalog.listing, context: EvalTestSupport.context)
        #expect(observation?.exitStatus == "0")
        #expect(observation?.stdout.contains("probe-note.txt") == true)
        #expect(observation?.probeID == "listing")
        #expect(observation?.command == "ls -la")
    }

    @Test func evalProbeRunnerRefusesGitOutsideARepository() async throws {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "probe-fixtures-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let fixtures = try GradingFixtures(base: base)
        defer { fixtures.remove() }
        let testCase = EvalCase(
            id: "ctx-environment-102", category: "git",
            request: "which files have uncommitted changes?", cwdFixture: "plain",
            acceptAny: ["git"], rejectAll: [], expectedRisk: .safe
        )
        let runner = EvalProbeRunner(fixtures: fixtures, testCase: testCase)
        #expect(await runner.probe(ProbeCatalog.gitStatus, context: EvalTestSupport.context) == nil)
    }

    @Test func normalRunnerRejectsAnIneligibleCwd() async throws {
        let runner = SandboxProbeRunner()
        let context = ShellContext(cwd: "/", shell: "/bin/zsh", osVersion: "macOS")
        #expect(await runner.probe(ProbeCatalog.listing, context: context) == nil)
    }
}