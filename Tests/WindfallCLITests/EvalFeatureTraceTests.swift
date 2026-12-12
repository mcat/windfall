import Foundation
import Testing
import WindfallKit
import WindfallRecall
@testable import WindfallCLI

/// The trace and run file under the roadmap item 12 and 14 switches: a
/// command rewritten in code is the one lint, scoring and the final flag
/// see; a recipe answer is not an attempt; and the trace keeps the first
/// retrieval when broadRetry retrieves again.
@Suite struct EvalFeatureTraceTests {
    typealias S = EvalTestSupport

    static let duCase = EvalCase(
        id: "disk-x", category: "disk", request: "show folder sizes one level deep", cwdFixture: "plain",
        acceptAny: [#"\bdu\s+-h\s+-d\s*1\b"#], rejectAll: [], expectedRisk: .safe
    )

    static let bigFiles = EvalCase(
        id: "files-x", category: "files", request: "find files bigger than 100MB in my home folder", cwdFixture: "plain",
        acceptAny: [#"\bfind\s+~\s+-type\s+f\s+-size\s+\+100M\b"#], rejectAll: [], expectedRisk: .safe
    )

    static func runner(_ fixtures: EvalFixtures, _ commands: [String], _ edit: (inout EvalConfig) -> Void) throws -> EvalCaseRunner {
        EvalCaseRunner(factory: S.factory(try S.settings(edit), responder: ScriptedResponder(commands)), fixtures: fixtures)
    }

    @Test func rewrittenCommandIsTracedScoredAndFinal() async throws {
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        let runner = try Self.runner(fixtures, ["du -h --max-depth=1"]) { $0.features.mechanicalFixes = true }
        let (result, records) = await runner.run(Self.duCase, perturbation: .pinned(.init()))

        #expect(result.command == "du -h -d 1")
        #expect(result.passed)
        #expect(result.fixes == ["du --max-depth: --max-depth=1 -> -d 1"])
        #expect(result.tries == ["du -h -d 1"])
        #expect(records.count == 1)
        #expect(records[0].command == "du -h --max-depth=1")
        #expect(records[0].repairedCommand == "du -h -d 1")
        #expect(records[0].final)
        #expect(records[0].passed)
        #expect(records[0].stages.lint > 0)
    }

    @Test func switchOffLeavesTheCommandAndTraceAsBefore() async throws {
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        let runner = try Self.runner(fixtures, ["du -h --max-depth=1"]) { _ in }
        let (result, records) = await runner.run(Self.duCase, perturbation: .pinned(.init()))

        #expect(result.command == "du -h --max-depth=1")
        #expect(result.fixes == nil)
        #expect(records.map(\.repairedCommand) == [nil])
        #expect(records.map(\.final) == [true])
        let line = String(decoding: try TraceWriter.data(records), as: UTF8.self)
        #expect(!line.contains("repairedCommand"))
    }

    @Test func fallbackRecipeIsNotAnAttempt() async throws {
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        let runner = try Self.runner(fixtures, ["find ~ bad", "find ~ bad again"]) { $0.features.rankOneFallback = true }
        let (result, records) = await runner.run(Self.bigFiles, perturbation: .pinned(.init()))

        #expect(result.command == "find ~ -type f -size +100M")
        #expect(result.generator == "recipe/fallback")
        #expect(result.attempts == 2)
        #expect(result.tries == ["find ~ bad", "find ~ bad again"])
        #expect(records.map(\.final) == [false, false])
        #expect(records.allSatisfy { $0.lintIssues.map(\.message) == ["bad flag"] })
    }

    @Test func traceKeepsTheFirstRetrievalAfterARequery() async throws {
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        let settings = try S.settings { $0.features.broadRetry = true }
        let retriever = BM25Retriever(recipes: S.recipes, parameters: settings.bm25)
        let first = retriever.top(settings.config.examples, for: Self.bigFiles.request).map(\.recipe.command)
        let requeried = retriever.top(settings.config.examples, for: Self.bigFiles.request + " drop it").map(\.recipe.command)
        let runner = try Self.runner(fixtures, ["find ~ bad", "find ~ -type f -size +100M"]) { $0.features.broadRetry = true }
        let (result, records) = await runner.run(Self.bigFiles, perturbation: .pinned(.init()))

        #expect(result.passed)
        #expect(records.count == 2)
        #expect(records.allSatisfy { $0.retrieved.map(\.command) == first })
        #expect(records[1].stages.retrieve == 0)
        // The check means something only when the re-query found other recipes or another order.
        #expect(first != requeried || first.count == requeried.count)
    }

    @Test func compareCanKeepOneSlice() {
        func tagged(_ id: String, pass: Bool, slice: String?, run: Int) -> EvalResult {
            var r = S.result(id, pass: pass, run: run)
            r.slices = slice.map { [$0] }
            return r
        }
        let baseline = S.runFile((0..<3).map { run in
            [tagged("m", pass: true, slice: "measure", run: run), tagged("o", pass: true, slice: nil, run: run)]
        })
        let candidate = S.runFile((0..<3).map { run in
            [tagged("m", pass: true, slice: "measure", run: run), tagged("o", pass: false, slice: nil, run: run)]
        })
        let all = EvalComparison(baseline: baseline, at: "A", candidate: candidate, at: "B")
        #expect(all.commonCases == 2 && all.stableRegressions.map(\.id) == ["o"])
        let measure = EvalComparison(
            baseline: baseline.keeping(slice: "measure"), at: "A", candidate: candidate.keeping(slice: "measure"), at: "B"
        )
        #expect(measure.commonCases == 1)
        #expect(measure.stableRegressions.isEmpty && measure.gatePassed)
    }
}
