import Foundation
import Testing
@testable import WindfallCLI

@Suite struct McNemarTests {
    @Test func matchesHandComputedExactValues() {
        // Thresholds from the research report: 6/0, 10/2 and 13/4 are the
        // smallest patterns that reach p < 0.05 at n=96.
        #expect(McNemar.exactPValue(better: 6, worse: 0) == 0.03125)
        #expect(abs(McNemar.exactPValue(better: 10, worse: 2) - 2.0 * 79 / 4096) < 1e-15)
        #expect(abs(McNemar.exactPValue(better: 13, worse: 4) - 2.0 * 3214 / 131_072) < 1e-15)
        #expect(McNemar.exactPValue(better: 5, worse: 0) == 0.0625)
        #expect(McNemar.exactPValue(better: 9, worse: 2) > 0.05)
        #expect(McNemar.exactPValue(better: 12, worse: 4) > 0.05)
    }

    @Test func isSymmetricAndCapped() {
        #expect(McNemar.exactPValue(better: 0, worse: 0) == 1)
        #expect(McNemar.exactPValue(better: 3, worse: 3) == 1)
        #expect(McNemar.exactPValue(better: 1, worse: 0) == 1)
        #expect(McNemar.exactPValue(better: 2, worse: 7) == McNemar.exactPValue(better: 7, worse: 2))
    }

    @Test func largeCountsStayFinite() {
        let p = McNemar.exactPValue(better: 700, worse: 600)
        #expect(p > 0 && p < 0.01)
        #expect(McNemar.exactPValue(better: 650, worse: 650) == 1)
    }
}

@Suite struct EvalStabilityTests {
    typealias S = EvalTestSupport

    @Test func countsPassAtOneRangeAndStatus() {
        let runs: [[EvalResult]] = [
            [S.result("a", pass: true), S.result("b", pass: true), S.result("c", pass: false), S.result("d", pass: true, command: "x")],
            [S.result("a", pass: true), S.result("b", pass: false), S.result("c", pass: false), S.result("d", pass: true, command: "y")],
            [S.result("a", pass: true), S.result("b", pass: true), S.result("c", pass: false), S.result("d", pass: true, command: "x")],
        ]
        let report = StabilityReport(runs: runs)
        #expect(report.passCounts == [3, 2, 3])
        #expect(abs(report.passAt1Mean - 8.0 / 3) < 1e-12)
        #expect(report.passAt1Min == 2 && report.passAt1Max == 3)
        #expect(report.passAllRuns == 2)
        #expect(report.stablePass == 2 && report.stableFail == 1 && report.flaky == 1)
        #expect(report.verdictChanged == 1)
        // b changes command with its verdict, d changes command but keeps passing.
        #expect(report.commandChanged == 2)
        #expect(report.perCase.first { $0.id == "b" }?.status == "flaky")
        #expect(report.text().contains("do not add cases"))
    }
}

@Suite struct EvalCompareTests {
    typealias S = EvalTestSupport

    @Test func singleRunsGiveFlipsAndMcNemar() {
        let a = S.runFile([[S.result("a", pass: true), S.result("b", pass: true), S.result("c", pass: false), S.result("d", pass: true)]])
        let b = S.runFile([[S.result("a", pass: true), S.result("b", pass: false), S.result("c", pass: true, command: "new"), S.result("d", pass: true)]])
        let c = EvalComparison(baseline: a, at: "A", candidate: b, at: "B")
        #expect(c.commonCases == 4)
        #expect(c.worse.map(\.id) == ["b"])
        #expect(c.better.map(\.id) == ["c"])
        #expect(c.mcnemar.better == 1 && c.mcnemar.worse == 1 && c.mcnemar.pValue == 1)
        #expect(c.changedCommands.map(\.id) == ["b", "c"])
        #expect(c.stableRegressions.map(\.id) == ["b"])
        #expect(c.notes.contains { $0.contains("One run") })
        #expect(c.text().contains("exact McNemar"))
        #expect(c.text().contains("lower pass rate, 1"))
        #expect(!c.gatePassed)
    }

    @Test func stableRuleIgnoresFlakyCases() {
        let pass = { (id: String) in S.result(id, pass: true) }
        let fail = { (id: String) in S.result(id, pass: false) }
        let baseline = S.runFile([
            [pass("stable"), pass("flaky"), fail("broken")],
            [pass("stable"), fail("flaky"), fail("broken")],
            [pass("stable"), pass("flaky"), fail("broken")],
        ])
        let candidate = S.runFile([
            [fail("stable"), fail("flaky"), pass("broken")],
            [fail("stable"), fail("flaky"), pass("broken")],
            [fail("stable"), fail("flaky"), pass("broken")],
        ])
        let c = EvalComparison(baseline: baseline, at: "A", candidate: candidate, at: "B")
        #expect(c.stableRegressions.map(\.id) == ["stable"])
        #expect(c.stableImprovements.map(\.id) == ["broken"])
        // flaky went from 2/3 to 0/3: worse, but not a stable-case regression.
        #expect(c.worse.map(\.id) == ["stable", "flaky"])
        #expect(c.worse.first { $0.id == "flaky" }?.baseline == "2/3")
        #expect(!c.notes.contains { $0.contains("One run") })
    }

    /// A significant drop gates even when every lost case still passes one run.
    @Test func significantDropsGateWithoutStableRegressions() {
        let ids = (0..<20).map { "c\($0)" }
        let baseline = S.runFile((0..<3).map { _ in ids.map { S.result($0, pass: true) } })
        let candidate = S.runFile((0..<3).map { run in ids.map { S.result($0, pass: run == 0) } })
        let c = EvalComparison(baseline: baseline, at: "A", candidate: candidate, at: "B")
        #expect(c.stableRegressions.isEmpty)
        #expect(c.worse.count == 20 && c.mcnemar.pValue < 0.05)
        #expect(!c.gatePassed)
        #expect(c.needsReview.count == 20)
        #expect(c.gateFailures.contains { $0.contains("McNemar") })
    }

    /// With different K only the shared run indices count, so baseline flakiness
    /// does not turn into spurious changes against a single run.
    @Test func differentKComparesSharedRuns() {
        let flaky = [S.result("a", pass: true), S.result("b", pass: true)]
        let baseline = S.runFile([flaky, [S.result("a", pass: false), S.result("b", pass: true)], flaky])
        let single = S.runFile([flaky])
        let c = EvalComparison(baseline: baseline, at: "A", candidate: single, at: "B")
        #expect(c.runsCompared == 1)
        #expect(c.worse.isEmpty && c.better.isEmpty)
        #expect(c.notes.contains { $0.contains("only runs 0 to 0") })
        #expect(c.baseline.runs == 3)
    }

    @Test func missingCasesGateUnlessAllowed() {
        let baseline = S.runFile([[S.result("a", pass: true), S.result("b", pass: true)]])
        let candidate = S.runFile([[S.result("a", pass: true)]])
        #expect(!EvalComparison(baseline: baseline, at: "A", candidate: candidate, at: "B").gatePassed)
        #expect(EvalComparison(baseline: baseline, at: "A", candidate: candidate, at: "B", allowSubset: true).gatePassed)
    }

    @Test func disjointFilesAreAnError() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "cmp-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = folder.appending(path: "a.json"), b = folder.appending(path: "b.json")
        try S.runFile([[S.result("a", pass: true)]]).encoded().write(to: a)
        try S.runFile([[S.result("z", pass: true)]]).encoded().write(to: b)
        #expect(EvalComparison.run(baseline: a.path, candidate: b.path, json: true) == 1)
    }

    @Test func changedCaseDefinitionsAreNoted() {
        var x = S.result("a", pass: true)
        x.caseSHA256 = "one"
        var y = S.result("a", pass: true)
        y.caseSHA256 = "two"
        let c = EvalComparison(baseline: S.runFile([[x]]), at: "A", candidate: S.runFile([[y]]), at: "B")
        #expect(c.caseDefinitionChanged == ["a"])
        #expect(c.notes.contains { $0.contains("not comparable") })
    }

    @Test func identicalRunsShowNoChange() {
        let runs = [[S.result("a", pass: true), S.result("b", pass: false)], [S.result("a", pass: true), S.result("b", pass: false)]]
        let c = EvalComparison(baseline: S.runFile(runs), at: "A", candidate: S.runFile(runs), at: "B")
        #expect(c.worse.isEmpty && c.better.isEmpty && c.changedCommands.isEmpty && c.stableRegressions.isEmpty)
        #expect(c.mcnemar.pValue == 1)
    }

    @Test func runFileRoundTripsAndOlderFilesLoad() throws {
        let file = S.runFile([[S.result("a", pass: true)], [S.result("a", pass: false)]])
        let decoded = try JSONDecoder().decode(EvalRunFile.self, from: try file.encoded())
        #expect(decoded.allRuns.count == 2)
        #expect(decoded.allRuns[1][0].passed == false)

        // The research runs were written before run files existed.
        let evidence = ShellScriptTests.repoRoot.appending(path: "docs/research/harness-evidence")
        let one = try EvalRunFile.load(evidence.appending(path: "eval1.json"))
        let two = try EvalRunFile.load(evidence.appending(path: "eval2.json"))
        #expect(one.allRuns.count == 1)
        #expect(one.summary.overall.passed == 78)
        let c = EvalComparison(baseline: one, at: "eval1", candidate: two, at: "eval2")
        #expect(c.commonCases == 96)
        #expect(c.worse.count + c.better.count >= 1)
        #expect(c.promptChangedCases == nil)
    }

    @Test func runFileNamesCarryTimeShaAndLabel() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "runs-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let url = EvalRunFile.newURL(in: folder, sha: "37b7dcf6a291", dirty: true, label: "k 0", now: date)
        #expect(url.lastPathComponent.hasSuffix("-37b7dcf-dirty-k-0.json"))
        try Data().write(to: url)
        let next = EvalRunFile.newURL(in: folder, sha: "37b7dcf6a291", dirty: true, label: "k 0", now: date)
        #expect(next != url && next.lastPathComponent.hasSuffix("-2.json"))
        #expect(EvalRunFile.traceURL(for: url).lastPathComponent.hasSuffix("k-0.trace.jsonl"))
    }
}
