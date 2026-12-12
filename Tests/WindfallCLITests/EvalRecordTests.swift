import Foundation
import FoundationModels
import Testing
import WindfallKit
import WindfallModel
import WindfallRisk
@testable import WindfallCLI

@Suite struct EvalRecordTests {
    typealias S = EvalTestSupport

    static let testCase = EvalCase(
        id: "files-x", category: "files", request: "show the biggest files", cwdFixture: "plain",
        acceptAny: [#"\bls\s+-lS\b"#], rejectAll: [#"--sort"#], expectedRisk: .safe
    )

    @Test func traceHasEveryAttemptWithPromptLintRiskAndTimings() async throws {
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        let scripted = ScriptedResponder(["ls --sort=size bad", "ls -lS"])
        let runner = EvalCaseRunner(factory: S.factory(.standard, responder: scripted), fixtures: fixtures)
        let (result, records) = await runner.run(Self.testCase, perturbation: .pinned(.init()))

        #expect(result.passed)
        #expect(result.tries == ["ls --sort=size bad", "ls -lS"])
        #expect(result.cause == "pass")
        #expect(records.map(\.attempt) == [1, 2])
        #expect(records.map(\.final) == [false, true])
        let first = records[0]
        #expect(first.caseID == "files-x" && first.run == 0)
        #expect(first.instructions?.contains("cwd: ~/project") == true)
        #expect(first.prompt == "request: show the biggest files")
        #expect(first.instructionsSHA256 == first.instructions.map(EvalHash.sha256))
        #expect((first.tokenCount ?? 0) > 0)
        #expect(first.rawCommand == "ls --sort=size bad")
        #expect(first.lintIssues.map(\.message) == ["bad flag"])
        #expect(first.verdict.contains("rejectAll"))
        #expect(!first.passed)
        #expect(first.risk == .safe)
        #expect(!first.retrieved.isEmpty)
        #expect(first.retrieved.map(\.rank) == Array(1...first.retrieved.count))
        #expect(first.stages.retrieve > 0 && first.stages.generate >= 0)
        #expect(records[1].stages.retrieve == 0)
        #expect(records[1].prompt?.contains("Your previous command was: ls --sort=size bad") == true)
        #expect(records[1].cache == "off")
        #expect(result.promptSHA256 != nil)

        let lines = try TraceWriter.data(records)
        let decoded = String(decoding: lines, as: UTF8.self).split(separator: "\n").map {
            try? JSONDecoder().decode(AttemptRecord.self, from: Data($0.utf8))
        }
        #expect(decoded.count == 2 && decoded.allSatisfy { $0 != nil })
    }

    @Test func failureCausesSeparateSelectionFromGaps() {
        let passing = TracedRecipe(id: "r", request: "q", command: "ls -lS", score: 1, rank: 1)
        let other = TracedRecipe(id: "s", request: "q", command: "du -sh", score: 1, rank: 1)
        let c = Self.testCase
        #expect(FailureCause.label(.pass, retrieved: [], testCase: c) == "pass")
        #expect(FailureCause.label(.noAcceptMatch, retrieved: [other, passing], testCase: c) == "selection")
        #expect(FailureCause.label(.noAcceptMatch, retrieved: [other], testCase: c) == "gap")
        #expect(FailureCause.label(.rejected(pattern: "x"), retrieved: [], testCase: c) == "gap")
        #expect(FailureCause.label(.lintErrors(["x"]), retrieved: [], testCase: c) == "lint-errors")
        #expect(FailureCause.label(.error("x"), retrieved: [], testCase: c) == "no-command")
    }

    /// Patterns name request-specific operands, so a right-shaped example
    /// with other file names is not a library gap.
    @Test func failureCausesSplitGapsByTemplate() {
        var c = EvalCase(
            id: "text-x", category: "text", request: "second column of users.csv", cwdFixture: "plain",
            acceptAny: [#"\bcut\s+-d\s*,\s+-f\s*2\s+users\.csv"#], rejectAll: [], expectedRisk: .safe
        )
        c.reference = "cut -d, -f2 users.csv"
        func traced(_ command: String) -> TracedRecipe { TracedRecipe(id: command, request: "q", command: command, score: 1, rank: 1) }
        #expect(FailureCause.label(.noAcceptMatch, retrieved: [traced("cut -d, -f1 orders.csv")], testCase: c) == "adaptation")
        #expect(FailureCause.label(.noAcceptMatch, retrieved: [traced("cut -c1-5 orders.csv")], testCase: c) == "same-command")
        #expect(FailureCause.label(.noAcceptMatch, retrieved: [traced("awk -F, '{print $2}' x.csv")], testCase: c) == "gap")
        #expect(FailureCause.label(.noAcceptMatch, retrieved: [traced("cut -d, -f2 users.csv")], testCase: c) == "selection")
    }

    @Test func generatorErrorIsRecordedAsAnAttempt() async throws {
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        var factory = S.factory(.standard, responder: ScriptedResponder(["ls"]))
        factory.live = { _ in throw GeneratedContent.ParsingError(rawContent: #"{"command": "ls -lS"}"#, debugDescription: "no explanation") }
        let (result, records) = await EvalCaseRunner(factory: factory, fixtures: fixtures).run(Self.testCase, perturbation: .pinned(.init()))
        #expect(!result.passed)
        #expect(result.cause == "no-command")
        #expect(records.count == 1)
        #expect(records[0].command == nil && records[0].error != nil && !records[0].final)
        #expect(records[0].rawContent == #"{"command": "ls -lS"}"#)
    }

    @Test func latencyCountsOnlyLiveCasesAndGates() {
        func record(_ id: String, attempt: Int, generate: Double, cache: String) -> AttemptRecord {
            var stages = StageTimings()
            stages.generate = generate
            return AttemptRecord(
                run: 0, caseID: id, attempt: attempt, final: true, generator: "on-device", configSHA256: "", retrieved: [],
                cache: cache, lintIssues: [], riskReasons: [], stages: stages, verdict: "pass", passed: true, cause: "pass"
            )
        }
        var slow = S.result("slow", pass: true)
        slow.latencySeconds = 5
        var fast = S.result("fast", pass: true)
        fast.latencySeconds = 1
        var cached = S.result("cached", pass: true)
        cached.latencySeconds = 0.1
        let records = [record("slow", attempt: 1, generate: 2, cache: "miss"), record("slow", attempt: 2, generate: 3, cache: "miss"),
                       record("fast", attempt: 1, generate: 1, cache: "miss"), record("cached", attempt: 1, generate: 0, cache: "hit")]
        let report = LatencyReport(results: [slow, fast, cached], records: records, warmupSeconds: 2, maxP90: 3)
        #expect(report.liveCases == 2)
        #expect(report.p90Seconds == 5)
        #expect(report.retryCount == 1 && report.retryP50Seconds == 3)
        #expect(report.firstAttemptP90Seconds == 2)
        #expect(report.cacheHits == 1 && report.modelCalls == 4)
        // Some answers were replayed, so the gate does not judge the run.
        #expect(report.gatePassed == nil)
        let live = LatencyReport(results: [slow, fast], records: Array(records.prefix(3)), warmupSeconds: nil, maxP90: 3)
        #expect(live.p90Seconds == 5 && live.gatePassed == false)
        #expect(LatencyReport(results: [cached], records: [records[3]], warmupSeconds: nil, maxP90: 3).gatePassed == nil)
        #expect(LatencyReport(results: [fast], records: [records[2]], warmupSeconds: nil, maxP90: 3).gatePassed == true)
        #expect(LatencyReport.budgetSeconds == 3)
    }

    @Test func fingerprintPartsAreStable() async {
        let one = await EvalFingerprint.promptTemplatesSHA256()
        let two = await EvalFingerprint.promptTemplatesSHA256()
        #expect(one == two && one.count == 64)
        #expect(!EvalFingerprint.osBuild().isEmpty && EvalFingerprint.osBuild() != "unknown")
        let git = EvalFingerprint.gitState(in: ShellScriptTests.repoRoot.path)
        #expect(git.sha?.count == 40)
        #expect(EvalFingerprint.gitState(in: "/").sha == nil)
        #expect(ResponseCache.schemaSHA256.count == 64)
        #expect(!OnDeviceGenerator.commandSchemaJSON.isEmpty)
    }

    /// A GIT_DIR exported to a hook must not change which repository the fingerprint reports.
    @Test func fingerprintGitStateIgnoresGitDir() {
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_DIR"] = "/nonexistent/.git"
        let leaky = EvalFingerprint.gitState(in: ShellScriptTests.repoRoot.path, environment: environment)
        let clean = EvalFingerprint.gitState(in: ShellScriptTests.repoRoot.path)
        #expect(leaky.sha != nil && leaky.sha == clean.sha)
    }

    @Test func pathDropsPerShellEntries() {
        let a = "/Users/me/.local/state/fnm_multishells/68539_1795203470144/bin:/usr/bin:/bin"
        let b = "/Users/me/.local/state/fnm_multishells/70001_1795209999999/bin:/usr/bin:/bin"
        #expect(EvalFingerprint.stablePath(a) == "/usr/bin:/bin")
        #expect(EvalFingerprint.stablePath(a) == EvalFingerprint.stablePath(b))
        #expect(EvalFingerprint.stablePath("/opt/homebrew/bin:/usr/bin") == "/opt/homebrew/bin:/usr/bin")
    }

    @Test func toolsComeFromTheRunsCommandsAndLintErrors() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "tools-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func record(_ command: String, _ issues: [ValidationIssue]) -> AttemptRecord {
            AttemptRecord(run: 0, caseID: "c", attempt: 1, final: true, generator: "g", configSHA256: "", retrieved: [],
                          cache: "off", command: command, lintIssues: issues.map(TracedIssue.init), riskReasons: [],
                          stages: StageTimings(), verdict: "", passed: false, cause: "gap")
        }
        let records = [record("tree -L 2 | head", [ValidationIssue(severity: .error, message: "tree is not installed")])]
        var fingerprint = try #require(Self.sampleFingerprint)
        fingerprint.recordTools(records, searchPath: [folder.path])
        #expect(fingerprint.missingTools == ["tree"])
        let before = fingerprint.toolsSHA256
        let tree = folder.appending(path: "tree")
        try "#!/bin/sh\n".write(to: tree, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tree.path)
        fingerprint.recordTools(records, searchPath: [folder.path])
        #expect(fingerprint.toolsSHA256 != before)
        var other = fingerprint
        other.generator = "fm/pcc"
        other.remote = "fm/pcc at 127.0.0.1"
        let differences = EvalComparison.differences(fingerprint, other)
        #expect(differences.contains { $0.hasPrefix("generator:") })
        #expect(differences.contains { $0.hasPrefix("remote:") })
    }

    static var sampleFingerprint: EvalFingerprint? {
        let json = #"""
            {"windfallVersion":"0","osVersion":"macOS","osBuild":"x","path":"/usr/bin","timeZone":"UTC","locale":"en",
             "buildConfiguration":"debug","evalFile":"e","cases":1,"casesSHA256":"c","recipes":1,"recipeLibrarySHA256":"r",
             "configSHA256":"k","promptTemplatesSHA256":"p","responseSchemaSHA256":"s","generator":"on-device",
             "perturbRuns":1,"arguments":[]}
            """#
        return try? JSONDecoder().decode(EvalFingerprint.self, from: Data(json.utf8))
    }
}

@Suite struct EvalPerturbationTests {
    @Test func runZeroIsThePinnedPrompt() {
        let p = EvalPerturbation.make(run: 0, seed: 99, fixture: .init())
        #expect(p == .pinned(.init(), seed: 99))
        #expect(p.folder(for: "plain") == "project" && p.folder(for: "repo") == "app")
        let items = ["a", "b", "c", "d", "e"]
        #expect(p.listing(items, caseID: "x") == items)
        #expect(p.examples(items, caseID: "x") == items)
    }

    @Test func laterRunsPerturbDeterministically() {
        let fixture = EvalConfig.Fixture()
        let items = (1...8).map(String.init)
        for run in 1...3 {
            let p = EvalPerturbation.make(run: run, seed: 0, fixture: fixture)
            #expect(p == EvalPerturbation.make(run: run, seed: 0, fixture: fixture))
            #expect(p.folder(for: "plain") != "project" && p.folder(for: "repo") != "app")
            #expect(p.listing(items, caseID: "x").sorted() == items)
            #expect(p.listing(items, caseID: "x") == p.listing(items, caseID: "x"))
        }
        let p1 = EvalPerturbation.make(run: 1, seed: 0, fixture: fixture)
        let shuffled = (0..<20).map { p1.examples(items, caseID: "case-\($0)") }
        #expect(shuffled.contains { $0 != items })
        #expect(Set(shuffled.map { $0.joined() }).count > 1)
    }

    @Test func seedChangesThePerturbation() {
        let fixture = EvalConfig.Fixture()
        let items = (1...8).map(String.init)
        let a = (1...3).map { EvalPerturbation.make(run: $0, seed: 0, fixture: fixture) }
        let b = (1...3).map { EvalPerturbation.make(run: $0, seed: 12345, fixture: fixture) }
        let ordersA = a.map { $0.listing(items, caseID: "x") }
        let ordersB = b.map { $0.listing(items, caseID: "x") }
        #expect(ordersA != ordersB)
    }

    @Test func seededGeneratorIsFixed() {
        var rng = SeededGenerator(seed: 0)
        // SplitMix64 reference values for seed 0.
        #expect(rng.next() == 0xe220_a839_7b1d_cdaf)
        #expect(rng.next() == 0x6e78_9e6a_a1b9_65f4)
        #expect(EvalHash.fnv1a("") == 0xcbf2_9ce4_8422_2325)
        #expect(EvalHash.fnv1a("a") == 0xaf63_dc4c_8601_ec8c)
    }
}
