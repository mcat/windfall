import Foundation
import Testing
@testable import WindfallSuites

/// The case files roadmap items 8 and 9 add to dev, and the gates the suites apply to them.
@Suite struct AddedFilesTests {
    static let library = RecipeLibrary.assignIDs([recipe("files", "list the files here", "ls")])

    static func line(_ id: String, _ request: String, split: String? = nil, slices: [String]? = nil, kind: String? = nil) -> EvalRequestLine {
        EvalRequestLine(id: id, request: request, split: split, slices: slices, kind: kind)
    }

    static func gate(_ report: ContaminationReport, _ name: String) -> GateResult? {
        report.gates.first { $0.name == name }
    }

    @Test func answerLinesMayLeaveOutTheRequest() throws {
        let lines = try JSONLines.decode(EvalRequestLine.self, from: """
            {"id": "ans-explain-001", "kind": "answer", "lastCommand": "ls -l"}
            {"id": "ans-question-001", "kind": "answer", "question": "which is biggest?"}
            {"id": "s1-files-001", "request": "show hidden files", "category": "files"}
            """, source: "t")
        #expect(lines.map(\.request) == ["?", "which is biggest?", "show hidden files"])
        #expect(lines.map(\.isAnswer) == [true, true, false])
        #expect(throws: SuiteError.self) { try JSONLines.decode(EvalRequestLine.self, from: #"{"id": "x"}"#, source: "t") }
    }

    @Test func addedFileGates() {
        let dev = EvalFile(path: "dev.jsonl", defaultSplit: "dev", cases: [
            Self.line("files-001", "rename the jpeg photos to jpg", slices: ["measure"]),
        ])
        let test = EvalFile(path: "test.jsonl", defaultSplit: "test", cases: [Self.line("t-files-001", "show me the biggest log files")])
        let added = EvalFile(path: "dev-synth.jsonl", defaultSplit: "dev", cases: [
            Self.line("s1-files-001", "show the biggest log files"),
            Self.line("s1-files-002", "count the words in todo.txt"),
            Self.line("s1-files-003", "zip the src folder", slices: ["measure"]),
            Self.line("files-001", "a reused id"),
        ], added: true)
        let answers = EvalFile(path: "answer.jsonl", defaultSplit: "dev", cases: [
            Self.line("ans-question-001", "show the biggest log files", kind: "answer"),
        ], added: true)
        let report = ContaminationSuite.run(files: [dev, test, added, answers], library: Self.library, threshold: 0.6, run: fixtureRun)
        #expect(Self.gate(report, ContaminationSuite.idsGate)?.failing == ["files-001"])
        #expect(Self.gate(report, ContaminationSuite.addedHeldOutGate)?.failing == ["s1-files-003"])
        // Only the added command case is named; the answer case's question is not a request.
        #expect(Self.gate(report, ContaminationSuite.addedDistanceGate)?.failing == ["s1-files-001"])
        #expect(!report.cases.contains { $0.caseID == "ans-question-001" })

        let clean = ContaminationSuite.run(files: [dev, test], library: Self.library, threshold: 0.6, run: fixtureRun)
        for name in [ContaminationSuite.idsGate, ContaminationSuite.addedHeldOutGate, ContaminationSuite.addedDistanceGate] {
            #expect(Self.gate(clean, name)?.passed == true)
        }
    }

    @Test func suitesReadTheAddedFilesWhenTheyExist() throws {
        let root = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let evals = root.appendingPathComponent("Evals")
        try FileManager.default.createDirectory(at: evals, withIntermediateDirectories: true)
        let caseLine = { (id: String) in #"{"id": "\#(id)", "request": "r \#(id)"}"# + "\n" }
        try caseLine("files-001").write(to: evals.appendingPathComponent("dev.jsonl"), atomically: true, encoding: .utf8)
        try caseLine("t-files-001").write(to: evals.appendingPathComponent("test.jsonl"), atomically: true, encoding: .utf8)
        try caseLine("s1-files-001").write(to: evals.appendingPathComponent("dev-synth.jsonl"), atomically: true, encoding: .utf8)
        try #"{"id": "ans-explain-001", "kind": "answer"}"#.write(to: evals.appendingPathComponent("answer.jsonl"), atomically: true, encoding: .utf8)
        let paths = SuitePaths(root: root, explicitRoot: true)
        let options = SuiteOptions()
        #expect(try SuiteRunners.loadEvalFiles(options, paths: paths).map(\.path) == ["Evals/dev.jsonl", "Evals/test.jsonl"])
        let commands = try SuiteRunners.loadEvalFiles(options, paths: paths, added: .commands)
        #expect(commands.map(\.path) == ["Evals/dev.jsonl", "Evals/test.jsonl", "Evals/dev-synth.jsonl"])
        #expect(commands.map(\.added) == [false, false, true])
        let all = try SuiteRunners.loadEvalFiles(options, paths: paths, added: .all)
        #expect(all.map(\.path).last == "Evals/answer.jsonl" && all.last?.cases.first?.isAnswer == true)
        // A named dev file is read alone, as before.
        var named = options
        named.dev = "Evals/dev.jsonl"
        #expect(try SuiteRunners.loadEvalFiles(named, paths: paths, added: .all).count == 2)
    }

    /// Item 9's second attempt (`Evals/experiments/item-9b.md`) adds `dev-seeded.jsonl`,
    /// with `r<shard>-` ids; lint and contamination read it as they read dev-synth.
    @Test func lintAndContaminationReadTheSeededFile() async throws {
        let root = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let evals = root.appendingPathComponent("Evals")
        let recipes = root.appendingPathComponent("Recipes")
        for folder in [evals, recipes] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try #"[{"request": "list the files here", "command": "ls", "tags": ["list"], "risk": "safe"}]"#
            .write(to: recipes.appendingPathComponent("files.json"), atomically: true, encoding: .utf8)
        func line(_ id: String, _ request: String, _ reference: String, slices: String = #"["novel"]"#) -> String {
            #"{"id": "\#(id)", "category": "files", "request": "\#(request)", "reference": "\#(reference)", "slices": \#(slices)}"# + "\n"
        }
        func write(_ text: String, _ name: String) throws {
            try text.write(to: evals.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        try write(line("files-001", "count the lines in todo.txt", "wc -l todo.txt"), "dev.jsonl")
        try write(line("t-files-001", "show how big the src folder is", "du -sh src"), "test.jsonl")
        try write(line("s1-files-001", "print the last line of output.log", "tail -n 1 output.log"), "dev-synth.jsonl")
        try write(line("r1-files-001", "print the first line of todo.txt", "head -n 1 todo.txt")
                  + line("r1-files-002", "sort report.csv by the second column", "sort -t, -k2 report.csv", slices: #"["novel", "measure"]"#),
                  "dev-seeded.jsonl")

        var options = SuiteOptions()
        options.recipes = recipes.path
        options.pathCheck = false
        let paths = SuitePaths(root: root, explicitRoot: true)
        let commands = try SuiteRunners.loadEvalFiles(options, paths: paths, added: .commands)
        #expect(commands.map(\.path) == ["Evals/dev.jsonl", "Evals/test.jsonl", "Evals/dev-synth.jsonl", "Evals/dev-seeded.jsonl"])
        #expect(commands.last?.added == true && commands.last?.cases.map(\.id) == ["r1-files-001", "r1-files-002"])

        let lint = try await SuiteRunners.lint(options, paths: paths)
        #expect(lint.run.inputs.contains { $0.path == "Evals/dev-seeded.jsonl" && $0.count == 2 })
        // dev.jsonl 1, dev-synth.jsonl 1 and dev-seeded.jsonl 2 references.
        #expect(lint.sources.first { $0.source == "dev" }?.commands == 4)

        let contamination = try SuiteRunners.contamination(options, paths: paths)
        #expect(contamination.files.contains("Evals/dev-seeded.jsonl"))
        #expect(contamination.cases.contains { $0.caseID == "r1-files-001" })
        #expect(Self.gate(contamination, ContaminationSuite.addedHeldOutGate)?.failing == ["r1-files-002"])
    }

    @Test func requestTokensScoreAsTheReadmeSays() {
        #expect(RequestTokens.score("list the files in this folder", "count the files in this folder") > 0.6)
        #expect(RequestTokens.score("list files", "count files") < 0.6)
        #expect(RequestTokens.score("turn Wi-Fi off", "turn wifi off") == 1)
    }

    @Test func seedSplitRule() {
        // The first byte of SHA-256("windfall-items-8-9:" + name) decides, below 128 on the seed side.
        #expect(TldrSeedSplit.isSeedSide("du") && TldrSeedSplit.isSeedSide("grep"))
        #expect(!TldrSeedSplit.isSeedSide("ls") && !TldrSeedSplit.isSeedSide("cp"))
    }

    @Test func libraryDescriptionsComeFromLibrarySidePagesOnly() throws {
        let found = try TldrSeedSplit.libraryDescriptions(source: Repo.url("tools/tldr/fixtures"))
        #expect(!found.isEmpty)
        #expect(found.allSatisfy { !TldrSeedSplit.isSeedSide(String($0.page.split(separator: "/")[1].dropLast(3))) })
        #expect(found.contains { $0.page == "common/ls.md" })
        #expect(!found.contains { $0.text.hasPrefix("- ") || $0.text.hasSuffix(":") })
    }
}
