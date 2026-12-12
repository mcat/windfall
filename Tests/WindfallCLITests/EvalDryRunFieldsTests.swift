import Foundation
import Testing
import WindfallApp
import WindfallKit
@testable import WindfallCLI

private struct StubDryRunner: DryRunning {
    let calls: Box<Int>
    let observation: DryRunObservation

    func dryRun(_ command: String, context: ShellContext) async -> DryRunObservation? {
        calls.with { $0 += 1 }
        return observation
    }
}

/// The optional run-file fields for roadmap item 19: backward compatible when
/// absent, aggregated in the summary, and shown in the text report.
@Suite struct EvalDryRunFieldsTests {
    private func result(_ id: String, executed: Bool, retried: Bool = false, seconds: Double? = nil, retrySeconds: Double? = nil) -> EvalResult {
        var result = EvalTestSupport.result(id, pass: true)
        if executed { result.dryRunExecuted = true }
        if retried { result.dryRunRetried = true }
        result.dryRunSeconds = seconds
        result.dryRunRetrySeconds = retrySeconds
        return result
    }

    @Test func runFileRoundTripsTheNewFields() throws {
        let results = [
            result("a", executed: true, seconds: 0.1),
            result("b", executed: true, retried: true, seconds: 0.2, retrySeconds: 1.5),
            result("c", executed: false),
        ]
        let summary = EvalSummary(results: results, generator: "test")
        let record = EvalRunRecord(run: 0, perturbation: .pinned(EvalConfig().fixture), summary: summary, results: results)
        let file = EvalRunFile(summary: summary, results: results, runs: [record])
        let decoded = try JSONDecoder().decode(EvalRunFile.self, from: try file.encoded())
        #expect(decoded.results[0].dryRunExecuted == true)
        #expect(decoded.results[0].dryRunSeconds == 0.1)
        #expect(decoded.results[1].dryRunRetried == true)
        #expect(decoded.results[1].dryRunRetrySeconds == 1.5)
        #expect(decoded.results[2].dryRunExecuted == nil)
        #expect(decoded.summary.dryRunExecutions == 2)
        #expect(decoded.summary.dryRunRetries == 1)
        #expect(abs((decoded.summary.dryRunSeconds ?? 0) - 0.3) < 0.0001)
        #expect(decoded.summary.dryRunRetrySeconds == 1.5)
        #expect(decoded.runs?.first?.summary.dryRunExecutions == 2)
    }

    @Test func olderResultsWithoutTheFieldsStillDecode() throws {
        let plain = EvalTestSupport.result("old", pass: true)
        let file = EvalRunFile(summary: EvalSummary(results: [plain], generator: "test"), results: [plain])
        let encoded = try file.encoded()
        let text = String(decoding: encoded, as: UTF8.self)
        #expect(!text.contains("dryRun"))
        let decoded = try EvalRunFile.load(write(encoded))
        #expect(decoded.results[0].dryRunExecuted == nil)
        #expect(decoded.summary.dryRunExecutions == nil)
    }

    @Test func summaryAggregatesAndReportLine() {
        let results = [
            result("a", executed: true, seconds: 0.25),
            result("b", executed: true, retried: true, seconds: 0.75, retrySeconds: 1.25),
        ]
        let summary = EvalSummary(results: results, generator: "test")
        #expect(summary.dryRunExecutions == 2)
        #expect(summary.dryRunRetries == 1)
        #expect(summary.dryRunSeconds == 1.0)
        #expect(summary.dryRunRetrySeconds == 1.25)
        let report = EvalReport.text(summary, results: results)
        #expect(report.contains("dry runs: 2 executions, 1 retries, 1.00 s total (p50 0.25 s, p90 0.75 s), 1.25 s in retries"))
    }

    @Test func evalFactoryOptsInFromItsConfigOnly() async throws {
        var config = EvalConfig()
        config.features.dryRunFeedback = true
        let settings = try EvalSettings(config)
        let responder = ScriptedResponder(["ls -la"])
        let factory = EvalTestSupport.factory(settings, responder: responder)
        let calls = Box(0)
        let runner = StubDryRunner(
            calls: calls,
            observation: DryRunObservation(exitStatus: "0", durationSeconds: 0.01)
        )
        let agent = factory.agent(perturbation: .pinned(settings.config.fixture), caseID: "t", dryRunner: runner)
        let out = try await agent.propose("list", context: EvalTestSupport.context)
        #expect(out.dryRunExecuted)
        #expect(calls.current == 1)

        // The same factory with the switch off neither passes the runner nor
        // opts in, so the dry run cannot happen.
        var off = EvalConfig()
        off.features.dryRunFeedback = false
        let offFactory = EvalTestSupport.factory(try EvalSettings(off), responder: ScriptedResponder(["ls -la"]))
        let offCalls = Box(0)
        let offRunner = StubDryRunner(
            calls: offCalls,
            observation: DryRunObservation(exitStatus: "0", durationSeconds: 0.01)
        )
        let offAgent = offFactory.agent(
            perturbation: .pinned(offFactory.settings.config.fixture), caseID: "t", dryRunner: offRunner
        )
        let offOut = try await offAgent.propose("list", context: EvalTestSupport.context)
        #expect(!offOut.dryRunExecuted)
        #expect(offCalls.current == 0)
    }

    @Test func evalDryRunnerUsesItsFixtureFolder() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "eval-dry-runner-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try "hello".write(to: folder.appending(path: "note.txt"), atomically: true, encoding: .utf8)
        let runner = EvalDryRunner(folder: folder)
        let observation = await runner.dryRun("cat note.txt", context: EvalTestSupport.context)
        #expect(observation?.exitStatus == "0")
        #expect(observation?.stdout == "hello")
        #expect(observation?.stderr == "")
        // The pre-registration requires cwd/.git for git commands.
        #expect(await runner.dryRun("git status --short", context: EvalTestSupport.context) == nil)
    }

    private func write(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "eval-dry-run-\(UUID().uuidString).json")
        try data.write(to: url)
        return url
    }
}