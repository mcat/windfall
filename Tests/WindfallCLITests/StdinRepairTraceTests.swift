import Foundation
import Testing
import WindfallKit
@testable import WindfallCLI

/// The trace and run file under `stdinRepair` (Evals/experiments/stdin-mechanism.md):
/// a repair that was used makes the repaired command the one lint, scoring
/// and the final flag see, a repair with an error is traced as not used, and
/// with no repair the fields are absent. The case is made up for the test.
@Suite struct StdinRepairTraceTests {
    typealias S = EvalTestSupport

    static let pipedCase: EvalCase = {
        var c = EvalCase(id: "x-text-001", category: "text", request: "put these lines in reverse order", cwdFixture: "plain",
                         acceptAny: [#"^sort -f$"#], rejectAll: [], expectedRisk: .safe)
        c.files = ["inbox.txt": "x"]
        c.stdin = "plums\napricot\n"
        return c
    }()

    static func runner(_ fixtures: EvalFixtures, _ commands: [String], repair: Bool) throws -> EvalCaseRunner {
        let settings = try S.settings { $0.features.stdinRepair = repair }
        return EvalCaseRunner(factory: S.factory(settings, responder: ScriptedResponder(commands)), fixtures: fixtures)
    }

    @Test func aUsedRepairIsTracedScoredAndFinal() async throws {
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        let (result, records) = try await Self.runner(fixtures, ["sort -f inbox.txt"], repair: true)
            .run(Self.pipedCase, perturbation: .pinned(.init()))
        #expect(result.command == "sort -f")
        #expect(result.passed)
        #expect(result.pipedInputRepair == ["inbox.txt"])
        #expect(result.tries == ["sort -f inbox.txt", "sort -f"])
        #expect(records.count == 1)
        #expect(records[0].final)
        #expect(records[0].passed)
        #expect(records[0].command == "sort -f inbox.txt")
        #expect(records[0].pipedInputRepair == TracedPipedInputRepair(command: "sort -f", removed: ["inbox.txt"], applied: true, lintIssues: []))
    }

    @Test func aRepairWithAnErrorIsTracedAsNotUsed() async throws {
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        // The fake linter reports "bad", which the repair keeps as grep's pattern.
        let (result, records) = try await Self.runner(fixtures, ["grep bad inbox.txt"], repair: true)
            .run(Self.pipedCase, perturbation: .pinned(.init()))
        #expect(result.command == "grep bad inbox.txt")
        #expect(result.pipedInputRepair == nil)
        #expect(result.tries == ["grep bad inbox.txt", "grep bad inbox.txt"])
        #expect(records.map(\.final) == [false, true])
        #expect(records[0].pipedInputRepair == nil)
        let repair = try #require(records[1].pipedInputRepair)
        #expect(repair.command == "grep bad" && !repair.applied)
        #expect(repair.lintIssues.map(\.message) == ["bad flag"])
        #expect(records[1].lintIssues.map(\.message) == ["bad flag"])
    }

    @Test func switchOffLeavesTheTraceAsBefore() async throws {
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        let (result, records) = try await Self.runner(fixtures, ["sort -f inbox.txt"], repair: false)
            .run(Self.pipedCase, perturbation: .pinned(.init()))
        #expect(result.command == "sort -f inbox.txt")
        #expect(result.pipedInputRepair == nil)
        #expect(records.map(\.final) == [true])
        let line = String(decoding: try TraceWriter.data(records), as: UTF8.self)
        #expect(!line.contains("pipedInputRepair"))
        let row = String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
        #expect(!row.contains("pipedInputRepair"))
    }
}
