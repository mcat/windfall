import Foundation
import Testing
import WindfallKit
import WindfallRecall
@testable import WindfallSuites

/// Roadmap item 18's import filters, the contamination attribution and the
/// stored-import checks, on made-up recipes and made-up eval cases.
@Suite struct TldrImportTests {
    static func candidate(_ request: String, _ command: String, page: String = "common/x.md", line: Int) -> TldrCandidate {
        TldrCandidate(request: request, command: command, tags: [], page: page, line: line)
    }

    static func issue(_ message: String, _ severity: ValidationIssue.Severity = .error) -> ValidationIssue {
        ValidationIssue(severity: severity, message: message, fixHint: nil)
    }

    /// A curated library and eval cases whose tags match it, so every gate passes without the import.
    static let curated = RecipeLibrary.assignIDs([recipe("files", "list files sorted by size", "ls -lS")])
    static let files = [
        EvalFile(path: "dev.jsonl", defaultSplit: "dev", cases: [
            EvalRequestLine(id: "m1", request: "print the calendar for this month", split: "dev",
                            slices: ["novel", "unseen", "command-disjoint", "measure"], reference: "cal", acceptAny: ["^cal$"]),
            EvalRequestLine(id: "d1", request: "show disk usage of the src folder", split: "dev",
                            slices: ["novel", "unseen", "command-disjoint"], reference: "du -sh src", acceptAny: ["^du -sh src$"]),
        ]),
        EvalFile(path: "test.jsonl", defaultSplit: "test", cases: [
            EvalRequestLine(id: "t1", request: "keep the mac awake for an hour", split: "test",
                            slices: ["novel", "unseen", "command-disjoint"], reference: "caffeinate -t 3600",
                            acceptAny: ["^caffeinate -t 3600$"]),
        ]),
    ]

    @Test func theFixtureCasesPassWithoutTheImport() {
        let report = ContaminationSuite.run(files: Self.files, library: Self.curated, threshold: 0.6, run: fixtureRun)
        #expect(report.passed)
        #expect(report.tldr == nil)
    }

    @Test func lintIssuesMapToTheFirstFailingStep() {
        #expect(TldrImport.lintStep([]) == nil)
        #expect(TldrImport.lintStep([Self.issue("zsh can't parse this: parse error near `|'")]) == .syntax)
        #expect(TldrImport.lintStep([Self.issue("apt is not installed")]) == .path)
        #expect(TldrImport.lintStep([Self.issue("ls has no --bogus option, according to its man page")]) == .flagTable)
        #expect(TldrImport.lintStep([Self.issue("du --max-depth does not work on macOS")]) == .otherLint)
        #expect(TldrImport.lintStep([Self.issue("<file> looks like a placeholder", .warning)]) == .otherLint)
        #expect(TldrImport.lintStep([Self.issue("something minor", .warning)]) == nil)
        // A command with several problems is dropped at the earliest step.
        #expect(TldrImport.lintStep([Self.issue("ls has no --bogus option, according to its man page"),
                                     Self.issue("apt is not installed")]) == .path)
    }

    @Test func everyStepDropsWhatItShould() async {
        let candidates = [
            Self.candidate("count lines in a file", "wc -l notes.txt", line: 1),
            Self.candidate("count lines in a file", "wc -l notes.txt", line: 2),        // repeat
            Self.candidate("broken", "echo (", line: 3),                                   // syntax
            Self.candidate("install a package", "apt install jq", line: 4),               // path
            Self.candidate("list with a bad flag", "ls --bogus", line: 5),                 // flag table
            Self.candidate("GNU du", "du --max-depth 1", line: 6),                         // other lint
            Self.candidate("delete everything", "rm -rf src", line: 7),                    // risk
            Self.candidate("list files sorted by size", "ls -lS", line: 8),                // curated repeat
            Self.candidate("print this month's calendar", "cal", line: 9),                 // answers a measure case
            Self.candidate("keep the Mac awake for an hour", "caffeinate -u -t 3600", line: 10), // near a test request
            Self.candidate("summarize disk usage", "du -s .", line: 11),                   // base command of a disjoint case
            Self.candidate("show the date", "date", line: 12),
        ]
        let validator = FixedValidator(issues: [
            "echo (": [Self.issue("zsh can't parse this: parse error")],
            "apt install jq": [Self.issue("apt is not installed")],
            "ls --bogus": [Self.issue("ls has no --bogus option, according to its man page")],
            "du --max-depth 1": [Self.issue("du --max-depth does not work on macOS")],
        ])
        let classifier = FixedClassifier(levels: ["rm -rf src": .destructive, "wc -l notes.txt": .safe, "date": .safe,
                                                  "cal": .safe, "du -s .": .safe, "caffeinate -u -t 3600": .safe])
        let (kept, result) = await TldrImport.filter(candidates, curated: Self.curated, files: Self.files, known: KnownFailures(),
                                                     threshold: 0.6, linter: validator, classifier: classifier)
        #expect(kept.map(\.command) == ["wc -l notes.txt", "date"])
        #expect(kept.allSatisfy { $0.risk == .safe && $0.origin == "tldr" && $0.page == "common/x.md" })
        #expect(result.steps.map(\.step) == TldrImport.Step.allCases.map(\.rawValue))
        #expect(result.steps.map(\.survivors) == [11, 10, 9, 8, 7, 6, 5, 2])
        #expect(result.steps.map(\.dropped) == [1, 1, 1, 1, 1, 1, 1, 3])
        #expect(result.drops.map(\.source) == ["common/x.md:3", "common/x.md:4", "common/x.md:5", "common/x.md:6", "common/x.md:7"])
        #expect(result.contaminationDrops == [ContaminationSuite.measureGate: 1, ContaminationSuite.testGate: 1,
                                              ContaminationSuite.slicesGate: 1])
        #expect(result.unexplained == 0)
        #expect(result.contaminationGatesPass)
        #expect(TldrSuite.filterGate(result).passed)
        #expect(result.risk == ["safe": 2])
        #expect(result.platforms == ["common": 2])
    }

    @Test func gitSubcommandsThisGitLacksFailThePathStep() async {
        let known: Set<String> = ["status", "log", "stash"]
        #expect(GitCommands.missing(in: "git status && git lfs pull", known: known) == ["lfs"])
        #expect(GitCommands.missing(in: "echo $(git changelog) | git log", known: known) == ["changelog"])
        #expect(GitCommands.missing(in: "git lfs fetch; git lfs pull", known: known) == ["lfs"])
        #expect(GitCommands.missing(in: "git --version", known: known).isEmpty)
        #expect(GitCommands.missing(in: "git -C src status", known: known).isEmpty)
        #expect(GitCommands.missing(in: "git stash pop", known: known).isEmpty)
        #expect(GitCommands.missing(in: "ls -la", known: []).isEmpty)

        let candidates = [Self.candidate("show the working tree status", "git status", line: 1),
                          Self.candidate("pull the large files", "git lfs pull", line: 2)]
        let (kept, result) = await TldrImport.filter(candidates, curated: Self.curated, files: Self.files, known: KnownFailures(),
                                                     threshold: 0.6, linter: FixedValidator(issues: [:]),
                                                     classifier: FixedClassifier(levels: [:]), gitCommands: known)
        #expect(kept.map(\.command) == ["git status"])
        #expect(result.drops.map(\.step) == ["path"])
        #expect(result.drops.map(\.message) == ["git lfs is not installed"])
        // Without a set, nothing is checked.
        let (all, _) = await TldrImport.filter(candidates, curated: Self.curated, files: Self.files, known: KnownFailures(),
                                               threshold: 0.6, linter: FixedValidator(issues: [:]),
                                               classifier: FixedClassifier(levels: [:]), gitCommands: nil)
        #expect(all.count == 2)
    }

    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: "/usr/bin/git")))
    func thisMacsGitListsItsOwnCommandsOnly() {
        #expect(GitCommands.installed.isSuperset(of: ["status", "log", "commit", "stash", "worktree"]))
        // git-extras and git-lfs are add-ons; the system git has neither.
        #expect(!GitCommands.installed.contains("changelog"))
        #expect(!GitCommands.installed.contains("lfs"))
    }

    @Test func attributionNamesRecipesNotCases() throws {
        let tier = TldrImport.tier([
            TldrLibrary.Record(request: "print this month's calendar", command: "cal", tags: [], risk: .safe, page: "common/cal.md", line: 3),
            TldrLibrary.Record(request: "show the date", command: "date", tags: [], risk: .safe, page: "common/date.md", line: 3),
        ])
        let report = ContaminationSuite.run(files: Self.files, library: Self.curated, threshold: 0.6, run: fixtureRun, tldr: tier)
        #expect(!report.passed)
        let section = try #require(report.tldr)
        #expect(section.recipes == 2)
        #expect(section.implicatedIDs == [tier[0].id])
        #expect(section.implicated[ContaminationSuite.measureGate] == [tier[0].id])
        #expect(section.unexplained == 0)
        #expect(section.implicatedIDs.allSatisfy { $0.hasPrefix("tldr-") })
        #expect(report.summary(verbose: false).contains("tldr import: 2 recipes included; 1 implicated"))
    }

    @Test func checkFlagsEachKindOfBadRecord() async {
        let good = TldrLibrary.Record(request: "show the date", command: "date", tags: [], risk: .safe, page: "common/date.md", line: 3)
        var unlinted = good
        (unlinted.command, unlinted.line) = ("ls --bogus", 4)
        var mislabelled = good
        (mislabelled.command, mislabelled.risk, mislabelled.line) = ("touch notes.txt", .safe, 5)
        var unsourced = good
        (unsourced.command, unsourced.page) = ("uptime", "linux/uptime.md")
        var curatedRepeat = good
        (curatedRepeat.request, curatedRepeat.command, curatedRepeat.line) = ("list files sorted by size", "ls -lS", 6)
        var contaminating = good
        (contaminating.request, contaminating.command, contaminating.page) = ("print this month's calendar", "cal", "common/cal.md")
        let validator = FixedValidator(issues: ["ls --bogus": [Self.issue("ls has no --bogus option, according to its man page")]])
        let classifier = FixedClassifier(levels: ["date": .safe, "ls --bogus": .safe, "touch notes.txt": .caution, "uptime": .safe,
                                                  "ls -lS": .safe, "cal": .safe])
        let gates = await TldrSuite.check([good, unlinted, mislabelled, unsourced, curatedRepeat, contaminating],
                                          curated: Self.curated, files: Self.files, known: KnownFailures(), threshold: 0.6,
                                          linter: validator, classifier: classifier)
        let failing = Dictionary(uniqueKeysWithValues: gates.map { ($0.name, $0.failing) })
        #expect(failing[TldrSuite.lintGate] == ["common/date.md:4"])
        #expect(failing[TldrSuite.riskGate] == ["common/date.md:5"])
        #expect(failing[TldrSuite.provenanceGate] == ["linux/uptime.md:3"])
        #expect(failing[TldrSuite.curatedGate] == ["common/date.md:6"])
        #expect(failing[TldrSuite.contaminationGate] == ["common/cal.md:3"])

        let clean = await TldrSuite.check([good], curated: Self.curated, files: Self.files, known: KnownFailures(), threshold: 0.6,
                                          linter: validator, classifier: classifier)
        #expect(clean.allSatisfy { $0.passed })
    }

    @Test func writesOneSortedRecordPerLineAndReadsItBack() throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let records = [
            TldrLibrary.Record(request: "show the date", command: "date", tags: ["date"], risk: .safe, page: "common/date.md", line: 3),
            TldrLibrary.Record(request: "keep the Mac awake", command: "caffeinate -d", tags: ["caffeinate"], risk: .safe,
                               page: "osx/caffeinate.md", line: 7),
        ]
        let target = folder.appendingPathComponent("tldr")
        let written = try TldrSuite.write(records, to: target)
        #expect(written.map(\.lastPathComponent) == ["common.json", "osx.json"])
        let common = try String(contentsOf: target.appendingPathComponent("common.json"), encoding: .utf8)
        #expect(common == #"""
            [
            {"command":"date","line":3,"origin":"tldr","page":"common/date.md","request":"show the date","risk":"safe","tags":["date"]}
            ]

            """#)
        #expect(try RecipeLibrary.loadTldrRecords(folder) == records)

        // A second write replaces both files; an unknown recipe file stops it.
        _ = try TldrSuite.write(Array(records.prefix(1)), to: target)
        #expect(try String(contentsOf: target.appendingPathComponent("osx.json"), encoding: .utf8) == "[]\n")
        try Data("[]".utf8).write(to: target.appendingPathComponent("extra.json"))
        #expect(throws: SuiteError.self) { try TldrSuite.write(records, to: target) }
        var linux = records[0]
        linux.page = "linux/date.md"
        try FileManager.default.removeItem(at: target.appendingPathComponent("extra.json"))
        #expect(throws: SuiteError.self) { try TldrSuite.write([linux], to: target) }
    }

    @Test func loadTldrLeavesOutCuratedRepeats() throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try TldrSuite.write([
            TldrLibrary.Record(request: "list files sorted by size", command: "ls -lS", tags: [], risk: .safe, page: "common/ls.md", line: 3),
            TldrLibrary.Record(request: "show the date", command: "date", tags: [], risk: .safe, page: "common/date.md", line: 3),
        ], to: folder.appendingPathComponent("tldr"))
        let tier = try RecipeLibrary.loadTldr(folder, excluding: Self.curated)
        #expect(tier.map(\.recipe.command) == ["date"])
        #expect(tier.map(\.category) == ["tldr"])
        #expect(tier.allSatisfy { RetrievalSuite.isTldr($0.id) })
        #expect(try RecipeLibrary.loadTldr(folder.appendingPathComponent("none"), excluding: []).isEmpty)
    }
}

@Suite struct TldrRetrievalTests {
    /// Two curated recipes per template for some templates, and one template only the tldr tier has twice.
    static let curated = RecipeLibrary.assignIDs([
        recipe("disk", "show free disk space", "df -h"),
        recipe("disk", "how much space is left on my drives", "df -h /"),
        recipe("misc", "keep the mac awake for an hour", "caffeinate -t 3600"),
        recipe("files", "list files by size", "ls -lS"),
    ])
    static let tldr = RecipeLibrary.assignIDs([
        recipe("tldr", "prevent the mac from sleeping for a while", "caffeinate -t 600"),
        recipe("tldr", "print the date in UTC", "date -u"),
    ])

    @Test func bothArmsArePairedWithExactMcNemar() async throws {
        var features = HarnessFeatures.baseline
        features.tldrLibrary = true
        let report = await RetrievalSuite.run(library: Self.curated, paraphrases: nil, paraphraseFile: "", k: 4,
                                              minRecall1: nil, minRecallK: nil, run: fixtureRun, features: features, tldr: Self.tldr)
        let comparison = try #require(report.tldr)
        #expect(comparison.tldrRecipes == 2)
        #expect(comparison.leaveOneOutAtK.cases == 4)
        // The caffeinate recipe has no curated twin; the tldr tier supplies its template.
        #expect(comparison.leaveOneOutAtK.gained == 1)
        #expect(comparison.leaveOneOutAtK.lost == 0)
        #expect(comparison.leaveOneOutAtK.mcnemarP == 1)
        #expect(comparison.leaveOneOutHitsFromTldr == 1)
        #expect(report.leaveOneOut.rows.first { $0.command == "caffeinate -t 3600" }?.sameTemplateElsewhere == 1)
        #expect(report.summary(verbose: false).contains("tldr tier: 2 imported recipes"))
    }

    @Test func theSwitchOffIgnoresTheTier() async throws {
        let plain = await RetrievalSuite.run(library: Self.curated, paraphrases: nil, paraphraseFile: "", k: 4,
                                             minRecall1: nil, minRecallK: nil, run: fixtureRun)
        let ignored = await RetrievalSuite.run(library: Self.curated, paraphrases: nil, paraphraseFile: "", k: 4,
                                               minRecall1: nil, minRecallK: nil, run: fixtureRun, tldr: Self.tldr)
        #expect(ignored.tldr == nil)
        let ignoredJSON = try SuiteFormat.json(ignored)
        let plainJSON = try SuiteFormat.json(plain)
        #expect(ignoredJSON == plainJSON)
    }

    @Test func exactMcNemarMatchesTheBinomial() {
        #expect(ExactMcNemar.pValue(gained: 0, lost: 0) == 1)
        #expect(ExactMcNemar.pValue(gained: 6, lost: 0) == 0.03125)
        #expect(abs(ExactMcNemar.pValue(gained: 10, lost: 2) - 2 * 79.0 / 4096) < 1e-15)
        #expect(ExactMcNemar.pValue(gained: 3, lost: 3) == 1)
        let paired = PairedRecall(without: [true, false, false, true], with: [true, true, false, false])
        #expect((paired.hitsWithout, paired.hitsWith, paired.gained, paired.lost) == (2, 2, 1, 1))
        #expect(paired.recallWith == 0.5)
    }
}
