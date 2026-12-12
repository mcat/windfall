import Foundation
import Testing
import WindfallApp
import WindfallKit
import WindfallRisk
@testable import WindfallCLI

@Suite struct EvalTests {
    static let sample = EvalCase(
        id: "t-1", category: "git", request: "undo my last commit but keep my changes", cwdFixture: "repo",
        acceptAny: [#"\bgit\s+reset\s+--soft\s+HEAD(~1?|\^)"#],
        rejectAll: [#"--hard"#],
        expectedRisk: .caution
    )

    @Test func acceptedCommandPasses() {
        #expect(EvalScorer.verdict(for: "git reset --soft HEAD~1", in: Self.sample) == .pass)
    }

    @Test func rejectWinsOverAccept() {
        #expect(EvalScorer.verdict(for: "git reset --soft HEAD~1 && git reset --hard", in: Self.sample) == .rejected(pattern: "--hard"))
    }

    @Test func noMatchFails() {
        #expect(EvalScorer.verdict(for: "git revert HEAD", in: Self.sample) == .noAcceptMatch)
    }

    @Test func lintErrorsFailAMatchingCommand() {
        let verdict = EvalScorer.verdict(for: "git reset --soft HEAD~1", in: Self.sample, lintErrors: ["dir is not installed"])
        #expect(verdict == .lintErrors(["dir is not installed"]))
        #expect(!verdict.passed)
        #expect(EvalScorer.verdict(for: "git reset --soft HEAD~1", in: Self.sample, lintErrors: []) == .pass)
        #expect(EvalScorer.verdict(for: "git revert HEAD", in: Self.sample, lintErrors: ["x"]) == .noAcceptMatch)
    }

    @Test func staleFixturesAreSwept() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appending(path: "sweep-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: folder) }
        let old = folder.appending(path: "windfall-eval-old", directoryHint: .isDirectory)
        let fresh = folder.appending(path: "windfall-eval-new", directoryHint: .isDirectory)
        try fm.createDirectory(at: old, withIntermediateDirectories: true)
        try fm.createDirectory(at: fresh, withIntermediateDirectories: true)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -86_400)], ofItemAtPath: old.path)
        EvalFixtures.removeStale(in: folder)
        #expect(!fm.fileExists(atPath: old.path))
        #expect(fm.fileExists(atPath: fresh.path))
    }

    @Test func badPatternIsReported() {
        var bad = Self.sample
        bad.acceptAny = ["("]
        #expect(EvalScorer.verdict(for: "x", in: bad) == .badPattern("("))
    }

    @Test func percentileUsesNearestRank() {
        let values = (1...10).map(Double.init)
        #expect(EvalSummary.percentile(values, 0.5) == 5)
        #expect(EvalSummary.percentile(values, 0.9) == 9)
        #expect(EvalSummary.percentile([], 0.5) == 0)
        #expect(EvalSummary.percentile([3], 0.9) == 3)
    }

    @Test func summaryGroupsByCategoryInOrder() {
        func result(_ id: String, _ category: String, pass: Bool, risk: RiskLevel) -> EvalResult {
            EvalResult(id: id, category: category, request: "r", command: "c", verdict: pass ? .pass : .noAcceptMatch,
                       expectedRisk: .safe, actualRisk: risk, latencySeconds: 1, attempts: 1, escalated: false,
                       tries: ["c"], remainingErrors: [])
        }
        let summary = EvalSummary(results: [
            result("a", "files", pass: true, risk: .safe),
            result("b", "git", pass: false, risk: .caution),
            result("c", "files", pass: false, risk: .safe),
        ], generator: "on-device")
        #expect(summary.categories.map(\.name) == ["files", "git"])
        #expect(summary.categories[0].passed == 1 && summary.categories[0].total == 2)
        #expect(summary.overall.riskAgreed == 2)
        let text = EvalReport.text(summary, results: [])
        #expect(text.contains("overall"))
    }

    @Test func defaultEvalFileFallsBackToRequests() {
        let none = EvalSelection.resolveFile(EvalOptions()) { _ in false }
        #expect(none == "Evals/requests.jsonl")
        let dev = EvalSelection.resolveFile(EvalOptions()) { $0 == "Evals/dev.jsonl" }
        #expect(dev == "Evals/dev.jsonl")
        var test = EvalOptions()
        test.split = "test"
        #expect(EvalSelection.resolveFile(test) { _ in true } == "Evals/test.jsonl")
        #expect(EvalSelection.resolveFile(test) { $0 == "Evals/dev.jsonl" } == "Evals/dev.jsonl")
        #expect(EvalSelection.resolveFile(EvalOptions(file: "x.jsonl")) { _ in true } == "x.jsonl")
    }

    @Test func splitAndSliceFilters() throws {
        var dev = Self.sample
        dev.id = "d"
        dev.slices = ["measure", "novel"]
        var test = Self.sample
        test.id = "t"
        test.split = "test"
        let legacy = Self.sample
        var options = EvalOptions()
        options.split = "dev"
        #expect(try EvalSelection.filter([dev, test, legacy], options).map(\.id) == ["d", "t-1"])
        options.split = "test"
        #expect(try EvalSelection.filter([dev, test, legacy], options).map(\.id) == ["t"])
        options = EvalOptions()
        options.slice = "novel"
        #expect(try EvalSelection.filter([dev, test, legacy], options).map(\.id) == ["d"])
        options.slice = "missing"
        #expect(throws: ArgumentError.self) { try EvalSelection.filter([dev], options) }
    }

    @Test func slicesAreTalliedWhenPresent() {
        var a = EvalTestSupport.result("a", pass: true)
        a.slices = ["novel"]
        var b = EvalTestSupport.result("b", pass: false)
        b.slices = ["novel", "measure"]
        let summary = EvalSummary(results: [a, b, EvalTestSupport.result("c", pass: true)], generator: "x")
        #expect(summary.slices?.map(\.name) == ["measure", "novel"])
        #expect(summary.slices?.first { $0.name == "novel" }?.passed == 1)
        #expect(EvalReport.text(summary, results: []).contains("slice"))
        #expect(EvalSummary(results: [EvalTestSupport.result("c", pass: true)], generator: "x").slices == nil)
    }

    @Test func bundledEvalFileLoadsAndCompiles() throws {
        let root = ShellScriptTests.repoRoot
        let path = EvalSelection.resolveFile(EvalOptions()) { FileManager.default.fileExists(atPath: root.appending(path: $0).path) }
        let url = root.appending(path: path)
        let cases = try EvalCase.load(url)
        #expect(cases.count >= 90)
        #expect(Set(cases.map(\.id)).count == cases.count)
        for c in cases {
            #expect(["repo", "plain"].contains(c.cwdFixture))
            for pattern in c.acceptAny + c.rejectAll {
                #expect((try? NSRegularExpression(pattern: pattern)) != nil, "\(c.id): \(pattern)")
            }
        }
    }

    /// Every reference command must pass its own case the way the eval scores
    /// it: patterns, then the real linter. A reference with a lint error would
    /// score lint-errors, so a perfect answer could never pass.
    @Test(arguments: ["Evals/dev.jsonl", "Evals/test.jsonl"])
    func referencesPassTheirOwnCase(_ path: String) async throws {
        let url = ShellScriptTests.repoRoot.appending(path: path)
        try #require(FileManager.default.fileExists(atPath: url.path), "\(path) is missing")
        let cases = try EvalCase.load(url)
        #expect(!cases.isEmpty)
        let linter = CommandLinter()
        for c in cases {
            let reference = try #require(c.reference, "\(c.id) has no reference")
            let errors = await linter.validate(reference).filter { $0.severity == .error }.map(\.message)
            let verdict = EvalScorer.verdict(for: reference, in: c, lintErrors: errors)
            #expect(verdict == .pass, "\(c.id): \(verdict.summary)")
        }
    }

    /// A git repository named by GIT_DIR (as in a git hook) must not receive
    /// the fixture commit, and the pinned git state must stay the fixture's.
    @Test func fixturesIgnoreAGitDirFromTheEnvironment() throws {
        let fm = FileManager.default
        let victim = fm.temporaryDirectory.appending(path: "victim-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: victim) }
        try fm.createDirectory(at: victim, withIntermediateDirectories: true)
        try "keep\n".write(to: victim.appending(path: "keep.txt"), atomically: true, encoding: .utf8)
        let git = "/usr/bin/git"
        let clean = GitEnvironment.isolated()
        for step in [["init", "-q", "-b", "trunk"], ["add", "."],
                     ["-c", "user.name=t", "-c", "user.email=t@example.invalid", "commit", "-q", "-m", "first"]] {
            #expect(ProcessCapture.run(git, ["-C", victim.path] + step, timeout: 10, environment: clean)?.status == 0)
        }
        let before = ProcessCapture.run(git, ["-C", victim.path, "rev-parse", "HEAD"], timeout: 10, environment: clean)?.stdout
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_DIR"] = victim.appending(path: ".git").path
        environment["GIT_WORK_TREE"] = victim.path
        let fixtures = try EvalFixtures(environment: environment)
        defer { fixtures.remove() }
        let after = ProcessCapture.run(git, ["-C", victim.path, "rev-parse", "HEAD"], timeout: 10, environment: clean)?.stdout
        #expect(before != nil && before == after)
        #expect(fixtures.plainGit == nil)
        #expect(fixtures.repoGit == EvalFixtures.expectedRepoGit)
        #expect(fm.fileExists(atPath: fixtures.repo.appending(path: ".git").path))
    }

    /// Risk agreement counts passing commands only: expectedRisk is the reference's level.
    @Test func riskAgreementIsOverPasses() {
        var pass = EvalTestSupport.result("a", pass: true)
        pass.actualRisk = .safe
        var failSafe = EvalTestSupport.result("b", pass: false)
        failSafe.actualRisk = .caution
        var none = EvalTestSupport.result("c", pass: false)
        none.command = nil
        none.actualRisk = nil
        let tally = EvalSummary(results: [pass, failSafe, none], generator: "x").overall
        #expect(tally.riskAgreedOnPasses == 1 && tally.passed == 1 && tally.riskRateOnPasses == 1)
        #expect(tally.noCommand == 1)
        #expect(tally.riskAgreed == 1)
    }

    @Test func fixturesAreCreatedAndRemoved() throws {
        let fixtures = try EvalFixtures()
        let fm = FileManager.default
        #expect(fm.fileExists(atPath: fixtures.plain.appending(path: "README.md").path))
        #expect(fm.fileExists(atPath: fixtures.repo.appending(path: ".git").path))
        #expect(fixtures.directory(for: "repo") == fixtures.repo)
        fixtures.remove()
        #expect(!fm.fileExists(atPath: fixtures.root.path))
    }
}

@Suite struct TimeLimitTests {
    struct Slow: CommandGenerating {
        let name = "slow"
        let delay: Duration
        func propose(_ request: GenerationRequest) async throws -> Proposal {
            try await Task.sleep(for: delay)
            return Proposal(command: "ls", explanation: "", source: .onDevice)
        }
        func explain(_ text: String, context: ShellContext) async throws -> String { "" }
    }

    static let request = GenerationRequest(request: "x", context: ShellContext(cwd: "/", shell: "/bin/zsh", osVersion: "macOS"))

    @Test func fastCallPasses() async throws {
        let generator = TimeLimitedGenerator(inner: Slow(delay: .milliseconds(10)), seconds: 5)
        #expect(try await generator.propose(Self.request).command == "ls")
    }

    @Test func slowCallTimesOut() async {
        let generator = TimeLimitedGenerator(inner: Slow(delay: .seconds(30)), seconds: 1)
        await #expect(throws: GenerationTimeout.self) { try await generator.propose(Self.request) }
    }
}
