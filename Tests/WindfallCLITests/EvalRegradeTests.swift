import Foundation
import Testing
import WindfallKit
@testable import WindfallCLI

private typealias G = GraderTestSupport

/// `--regrade`: the stored commands of a run file, scored again against the current cases.
@Suite struct EvalRegradeRescoreTests {
    static func result(_ id: String, request: String, command: String?, verdict: EvalVerdict = .pass, run: Int = 0) -> EvalResult {
        var r = EvalResult(id: id, category: "files", request: request, command: command, verdict: verdict, expectedRisk: .safe,
                           actualRisk: .safe, latencySeconds: 0, attempts: 1, escalated: false, tries: [], remainingErrors: [])
        r.run = run
        r.caseSHA256 = "old"
        return r
    }

    @Test func rescoresWithCurrentPatternsAndKeepsWhatItCannot() {
        var stricter = G.testCase("a", reference: "ls -t")
        stricter.request = "list by time"
        stricter.acceptAny = [#"\bls\s+-t"#]
        var moved = G.testCase("b", reference: "ls")
        moved.request = "a new request"
        let runs = [[Self.result("a", request: "list by time", command: "ls"),
                     Self.result("b", request: "the old request", command: "ls"),
                     Self.result("gone", request: "r", command: "ls")]]
        let rescored = EvalRegrade.rescore(runs, cases: ["a": stricter, "b": moved])
        let results = rescored.runs[0]
        #expect(results[0].verdict == .noAcceptMatch && results[0].cause == "rescored")
        #expect(results[0].caseSHA256 == stricter.definitionSHA256)
        #expect(results[1] == runs[0][1] && results[2] == runs[0][2])
        #expect(Array(rescored.gradable.keys) == ["a"] && rescored.changed == ["a"])
        #expect(rescored.kept == ["b: the request changed", "gone: no such case now"])
    }

    @Test func regradedFileHasNewSummaries() {
        let source = EvalRunFile(format: EvalRunFile.currentFormat, createdAt: "then", fingerprint: nil, config: nil, rulesSource: nil,
                                 warnings: nil, summary: EvalSummary(results: [], generator: "on-device"), results: [],
                                 runs: nil, stability: nil, latency: nil, trace: "x.trace.jsonl")
        let runs = [[Self.result("a", request: "r", command: "ls"), Self.result("b", request: "r", command: nil, verdict: .error("none"))]]
        let out = EvalRegrade.regraded(source, runs: runs)
        #expect(out.summary.overall.total == 2 && out.summary.overall.passed == 1)
        #expect(out.trace == "x.trace.jsonl" && out.createdAt != "then")
    }
}

/// `windfall eval --regrade` end to end, in the sandbox.
@Suite("Regrade", .serialized, .enabled(if: GraderTestSupport.sandboxAvailable))
struct EvalRegradeTests {
    @Test(arguments: [GraderChoice.both, .exec])
    func writesARegradedRunFile(choice: GraderChoice) async throws {
        let folder = try G.scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let byTime = G.testCase("t-1", reference: "ls -t") { $0.acceptAny = [#"\bls\b"#] }
        let names = G.testCase("t-2", reference: "sort -u names.txt") {
            $0.acceptAny = ["sort"]
            $0.files = ["names.txt": "bob\nann\nbob\n"]
        }
        let evalFile = folder.appendingPathComponent("cases.jsonl")
        let lines = try [byTime, names].map { String(decoding: try EvalHash.canonicalJSON($0), as: UTF8.self) }
        try (lines.joined(separator: "\n") + "\n").write(to: evalFile, atomically: true, encoding: .utf8)

        let results = [EvalRegradeRescoreTests.result("t-1", request: byTime.request, command: "ls -t ."),
                       EvalRegradeRescoreTests.result("t-2", request: names.request, command: "sort names.txt"),
                       EvalRegradeRescoreTests.result("t-9", request: "gone", command: "ls")]
        let source = EvalRunFile(format: EvalRunFile.currentFormat, createdAt: "2026-11-01T00:00:00Z", fingerprint: nil, config: nil,
                                 rulesSource: nil, warnings: nil, summary: EvalSummary(results: results, generator: "on-device"),
                                 results: results, runs: nil, stability: nil, latency: nil, trace: nil)
        let sourceURL = folder.appendingPathComponent("source.json")
        try source.encoded().write(to: sourceURL)

        var options = EvalOptions(file: evalFile.path)
        options.grader = choice
        options.json = true
        #expect(await EvalRegrade.run(source: sourceURL.path, options: options) == 0)

        let written = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix("regrade-\(choice.rawValue).json") }
        #expect(written.count == 1)
        let file = try EvalRunFile.load(folder.appendingPathComponent(written[0]))
        #expect(file.grading?.regradeOf?.hasSuffix("source.json") == true)
        #expect(file.grading?.regradeSourceCreatedAt == "2026-11-01T00:00:00Z")
        #expect(file.grading?.keptResults == ["t-9: no such case now"])
        #expect(file.results.map { $0.exec?.outcome } == [.pass, .fail, nil])
        #expect(file.grading?.agreement.regexPassExecFail == 1)
        // With both the regex verdict stays the verdict; with exec the mismatch decides.
        #expect(file.summary.overall.passed == (choice == .both ? 3 : 2))
    }
}
