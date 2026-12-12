import Foundation
import Testing
import WindfallKit
import WindfallRisk
@testable import WindfallSuites

@Suite("Lint suite")
struct LintSuiteTests {
    static func issue(_ message: String, _ severity: ValidationIssue.Severity = .error) -> ValidationIssue {
        ValidationIssue(severity: severity, message: message)
    }

    @Test(arguments: [
        ("zsh can't parse this: unmatched \"", "zsh-syntax"),
        ("7z is not installed", "not-installed"),
        ("./run.sh does not exist or is not executable", "missing-path"),
        ("> a.txt empties a.txt before sort reads it", "read-then-truncate"),
        ("<file> looks like a placeholder", "placeholder"),
        ("du on macOS has no --max-depth option", "bsd:du"),
        ("BSD sed -i takes the next word as a backup suffix, so 's/a/b/' is not run as the script", "bsd:sed"),
        ("zip takes the archive name first, then the files to add", "bsd:zip"),
        ("netstat on macOS does not take Linux flags like -tulpn", "bsd:netstat"),
        ("the command is empty", "empty"),
        ("something new", "other"),
    ])
    func namesRules(message: String, rule: String) {
        #expect(LintRule.name(for: Self.issue(message)) == rule)
    }

    static let targets = [
        LintTarget(id: "r1", source: "recipe", label: "a", command: "good"),
        LintTarget(id: "r2", source: "recipe", label: "b", command: "gnu"),
        LintTarget(id: "r3", source: "recipe", label: "c", command: "brew-only"),
        LintTarget(id: "dev:x", source: "dev", label: "d", command: "bad-ref"),
    ]
    static let validator = FixedValidator(issues: [
        "gnu": [issue("du on macOS has no --max-depth option")],
        "brew-only": [issue("7z is not installed"), issue("example.com looks like a placeholder", .warning)],
        "bad-ref": [issue("zsh can't parse this: oops")],
    ])

    @Test func gateCountsRecipeErrorsButNotMissingTools() async {
        let report = await LintSuite.run(targets: Self.targets, validator: Self.validator, known: KnownFailures(),
                                         pathCheck: true, strictPath: false, run: fixtureRun)
        #expect(report.gate.failing == ["r2"])
        #expect(report.errors.count == 3)
        #expect(report.warnings.count == 1)
        #expect(report.missingTools == ["7z": ["r3"]])
        #expect(report.sources.map(\.source) == ["recipe", "dev"])
        #expect(report.sources[0].errorRules == ["bsd:du": 1, "not-installed": 1])
    }

    /// A reference with a lint error scores lint-errors, so its case could never pass.
    @Test func referencesWithLintErrorsFailTheirOwnGate() async {
        let report = await LintSuite.run(targets: Self.targets, validator: Self.validator, known: KnownFailures(),
                                         pathCheck: true, strictPath: false, run: fixtureRun)
        let gate = report.gates.first { $0.name == LintSuite.referenceGateName }
        #expect(gate?.failing == ["dev:x"])
        #expect(!report.passed)
        let known = KnownFailures.parse("dev:x reason\nr2 reason\n")
        let listed = await LintSuite.run(targets: Self.targets, validator: Self.validator, known: known,
                                         pathCheck: true, strictPath: false, run: fixtureRun)
        #expect(listed.passed)
        #expect(listed.gates.allSatisfy { $0.staleKnownFailures.isEmpty })
    }

    @Test func strictPathAndKnownFailures() async {
        let strict = await LintSuite.run(targets: Self.targets, validator: Self.validator, known: KnownFailures(),
                                         pathCheck: true, strictPath: true, run: fixtureRun)
        #expect(strict.gate.failing == ["r2", "r3"])
        let known = KnownFailures.parse("r2 waiting for a recipe fix\n")
        let listed = await LintSuite.run(targets: Self.targets, validator: Self.validator, known: known,
                                         pathCheck: true, strictPath: false, run: fixtureRun)
        #expect(listed.gate.passed)
        #expect(listed.errors.first { $0.id == "r2" }?.knownFailure == "waiting for a recipe fix")
    }

    @Test func targetsIncludeEvalReferences() {
        let files = [
            EvalFile(path: "dev.jsonl", defaultSplit: "dev", cases: [
                EvalRequestLine(id: "a", request: "r", reference: "ls"),
                EvalRequestLine(id: "b", request: "r"),
            ]),
            EvalFile(path: "test.jsonl", defaultSplit: "test", cases: [EvalRequestLine(id: "c", request: "r", reference: "pwd")]),
        ]
        let library = RecipeLibrary.assignIDs([recipe("disk", "q", "df -h")])
        let targets = LintSuite.targets(library: library, evalFiles: files)
        #expect(targets.map(\.id) == [library[0].id, "dev:a", "test:c"])
        #expect(targets.map(\.source) == ["recipe", "dev", "test"])
    }

    /// The real recipes through the real linter, without the PATH lookup so the result
    /// does not depend on what this machine has installed.
    @Test(.enabled(if: Repo.has("Sources/WindfallRecall/Recipes"), "the recipe folder is missing"))
    func realRecipesAreLintClean() async throws {
        let library = try RecipeLibrary.load(Repo.url("Sources/WindfallRecall/Recipes"))
        let known = try KnownFailures.load(Repo.paths.lintKnownFailures)
        let report = await LintSuite.run(targets: LintSuite.targets(library: library, evalFiles: []),
                                         validator: CommandLinter(checksExistence: false), known: known,
                                         pathCheck: false, strictPath: false, run: fixtureRun)
        #expect(report.gate.newFailures.isEmpty, "recipes with lint errors: \(report.errors.map { "\($0.id) \($0.message)" })")
        #expect(report.gate.staleKnownFailures.isEmpty)
    }

    /// Every dev and test reference through the full linter, PATH lookup included:
    /// a correct reference must not get an error on this machine.
    @Test(.enabled(if: Repo.has("Evals/dev.jsonl") && Repo.has("Evals/test.jsonl"), "no eval files yet"))
    func realReferencesAreLintClean() async throws {
        var files: [EvalFile] = []
        for (path, split) in [("Evals/dev.jsonl", "dev"), ("Evals/test.jsonl", "test")] {
            if let file = try EvalFile.loadIfPresent(Repo.url(path), display: path, defaultSplit: split) { files.append(file) }
        }
        let report = await LintSuite.run(targets: LintSuite.targets(library: [], evalFiles: files), validator: CommandLinter(),
                                         known: KnownFailures(), pathCheck: true, strictPath: true, run: fixtureRun)
        #expect(report.errors.isEmpty, "references with lint errors: \(report.errors.map { "\($0.id) \($0.message)" })")
    }
}

@Suite("Suite inputs")
struct SuiteInputTests {
    func run(_ arguments: [String]) async -> Int32 {
        await SuiteCommand.run(arguments: arguments) { _, _ in }
    }

    @Test func aWrongRootIsAnInputError() async throws {
        let empty = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: empty) }
        #expect(SuitePaths.resolve(root: empty.path).recipesDirectory(nil) == nil)
        for suite in ["lint", "retrieval", "contamination", "risk"] {
            #expect(await run([suite, "--root", empty.path]) == 2, "\(suite)")
        }
        #expect(await run(["all", "--root", empty.path]) == 2)
    }

    @Test func aNamedKnownFailuresFileMustExist() async throws {
        #expect(throws: SuiteError.self) { try KnownFailures.load(URL(fileURLWithPath: "/nonexistent/known.txt"), required: true) }
        #expect(await run(["risk", "--root", Repo.root.path, "--known-failures", "/nonexistent/known.txt"]) == 2)
        #expect(await run(["lint", "--root", Repo.root.path, "--known-failures", "/nonexistent/known.txt", "--no-path-check"]) == 2)
    }

    @Test func lintNeedsTheEvalFilesUnlessRecipesOnly() async throws {
        let root = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let recipes = root.appendingPathComponent("Sources/WindfallRecall/Recipes")
        try FileManager.default.createDirectory(at: recipes, withIntermediateDirectories: true)
        try Data(#"[{"request": "list files", "command": "ls", "tags": [], "risk": "safe"}]"#.utf8)
            .write(to: recipes.appendingPathComponent("files.json"))
        #expect(await run(["lint", "--root", root.path, "--no-path-check"]) == 2)
        #expect(await run(["lint", "--root", root.path, "--no-path-check", "--recipes-only"]) == 0)
    }
}
