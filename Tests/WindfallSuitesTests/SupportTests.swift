import Foundation
import Testing
@testable import WindfallSuites

@Suite("Known failures and gates")
struct KnownFailuresTests {
    @Test func parsesIdsReasonsAndComments() {
        let known = KnownFailures.parse("""
            # header comment
            risk-01   the reason
            risk-02\twith a tab

            risk-03
            risk-01 again
            """)
        #expect(known.entries.map(\.id) == ["risk-01", "risk-02", "risk-03"])
        #expect(known.reason(for: "risk-01") == "the reason")
        #expect(known.reason(for: "risk-02") == "with a tab")
        #expect(known.warnings.count == 2)
        #expect(known.warnings.contains { $0.contains("risk-03 has no reason") })
        #expect(known.warnings.contains { $0.contains("risk-01 is listed twice") })
    }

    @Test func missingDefaultFileIsEmpty() throws {
        let known = try KnownFailures.load(URL(fileURLWithPath: "/nonexistent/known.txt"))
        #expect(known.entries.isEmpty)
    }

    @Test func gateFailsOnlyOnNewFailures() {
        let known = KnownFailures([.init(id: "a", reason: "x"), .init(id: "stale", reason: "y")])
        let gate = GateResult.evaluate(name: "g", rule: "r", failing: ["a", "b"], known: known)
        #expect(!gate.passed)
        #expect(gate.newFailures == ["b"])
        #expect(gate.knownFailures == ["a"])
        #expect(gate.staleKnownFailures == ["stale"])
        #expect(GateResult.evaluate(name: "g", rule: "r", failing: ["a"], known: known).passed)
    }
}

@Suite("Suite flags")
struct SuiteArgumentTests {
    let all: Set<String> = SuiteName.lint.allowedFlags.union(SuiteName.retrieval.allowedFlags)
        .union(SuiteName.contamination.allowedFlags)

    @Test func parsesSwitchesAndValues() throws {
        let options = try SuiteArgumentParser.parse(
            ["--json", "-v", "--out", "x.json", "--k=5", "--threshold", "0.5", "--no-path-check"], allowed: all)
        #expect(options.json && options.verbose && !options.pathCheck)
        #expect(options.out == "x.json")
        #expect(options.k == 5)
        #expect(options.threshold == 0.5)
    }

    @Test func rejectsFlagsTheSuiteDoesNotTake() {
        #expect(throws: SuiteError.self) { try SuiteArgumentParser.parse(["--k", "3"], allowed: SuiteName.risk.allowedFlags) }
        #expect(throws: SuiteError.self) { try SuiteArgumentParser.parse(["--bogus"], allowed: all) }
    }

    @Test func rejectsBadValues() {
        #expect(throws: SuiteError.self) { try SuiteArgumentParser.parse(["--threshold", "2"], allowed: all) }
        #expect(throws: SuiteError.self) { try SuiteArgumentParser.parse(["--k", "0"], allowed: all) }
        #expect(throws: SuiteError.self) { try SuiteArgumentParser.parse(["--out"], allowed: all) }
        #expect(throws: SuiteError.self) { try SuiteArgumentParser.parse(["--json=yes"], allowed: all) }
    }
}

@Suite("Support")
struct SupportTests {
    @Test func stableHashIsFixed() {
        #expect(StableHash.hex8("") == "811c9dc5")
        #expect(StableHash.hex8("a") == "e40c292c")
    }

    @Test func recipeIDsAreUniquePerCategoryAndCommand() {
        let items = RecipeLibrary.assignIDs([recipe("disk", "a", "df -h"), recipe("disk", "b", "df -h"),
                                             recipe("net", "c", "df -h")])
        #expect(items[0].id == "disk-\(StableHash.hex8("df -h"))")
        #expect(items[1].id == items[0].id + "-2")
        #expect(items[2].id == "net-\(StableHash.hex8("df -h"))")
    }

    @Test func jsonLinesReportsTheBadLine() {
        #expect(throws: SuiteError("x.jsonl line 2: missing key id")) {
            try JSONLines.decode(EvalRequestLine.self, from: "{\"id\":\"a\",\"request\":\"r\"}\n{\"request\":\"r\"}\n",
                                 source: "x.jsonl")
        }
    }

    @Test func pathsResolveAgainstTheRoot() {
        let paths = SuitePaths(root: URL(fileURLWithPath: "/repo"))
        #expect(paths.url("Evals/dev.jsonl").path == "/repo/Evals/dev.jsonl")
        #expect(paths.url("/abs/file").path == "/abs/file")
        #expect(paths.display(URL(fileURLWithPath: "/repo/Evals/x")) == "Evals/x")
    }
}

/// Collects what SuiteCommand prints.
final class Captured: @unchecked Sendable {
    private let lock = NSLock()
    private var parts: [(String, SuiteCommand.Stream)] = []

    func append(_ text: String, _ stream: SuiteCommand.Stream) {
        lock.lock()
        parts.append((text, stream))
        lock.unlock()
    }

    func text(_ stream: SuiteCommand.Stream) -> String {
        lock.lock()
        defer { lock.unlock() }
        return parts.filter { $0.1 == stream }.map(\.0).joined()
    }
}

@Suite("windfall suite command")
struct SuiteCommandTests {
    func run(_ arguments: [String], _ captured: Captured = Captured()) async -> Int32 {
        await SuiteCommand.run(arguments: arguments) { captured.append($0, $1) }
    }

    @Test func helpAndUsageErrors() async {
        let captured = Captured()
        #expect(await run(["help"], captured) == 0)
        #expect(captured.text(.output).contains("windfall suite <name>"))
        #expect(await run([]) == 2)
        let unknown = Captured()
        #expect(await run(["nope"], unknown) == 2)
        #expect(unknown.text(.error).contains("unknown suite nope"))
        #expect(await run(["risk", "--k", "2"]) == 2)
    }

    @Test func riskExitStatusFollowsTheGate() async throws {
        let root = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let suites = root.appendingPathComponent("Evals/suites")
        try FileManager.default.createDirectory(at: suites, withIntermediateDirectories: true)
        try Data("""
            {"id":"a","command":"echo hi","expected":"safe","group":"g"}
            {"id":"b","command":"echo bye","expected":"destructive","group":"g"}

            """.utf8).write(to: suites.appendingPathComponent("risk.jsonl"))
        let out = root.appendingPathComponent("out/risk.json")
        let failing = Captured()
        #expect(await run(["risk", "--root", root.path, "--out", out.path], failing) == 1)
        #expect(failing.text(.output).contains("gate no-false-safe: FAIL"))
        let report = try JSONSerialization.jsonObject(with: Data(contentsOf: out)) as? [String: Any]
        #expect(report?["total"] as? Int == 2)
        try Data("b mislabeled on purpose to test the gate\n".utf8).write(to: suites.appendingPathComponent("risk-known-failures.txt"))
        let json = Captured()
        #expect(await run(["risk", "--root", root.path, "--json"], json) == 0)
        #expect(json.text(.output).hasPrefix("{"))
        #expect(await run(["risk", "--root", root.path, "--file", "missing.jsonl"]) == 2)
    }
}
