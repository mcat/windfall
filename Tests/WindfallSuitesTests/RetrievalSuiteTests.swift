import Foundation
import Testing
@testable import WindfallSuites

@Suite("Retrieval suite")
struct RetrievalSuiteTests {
    /// Two pairs share a template (du -h -s, git log --oneline -n); the rest are unique.
    static let library = RecipeLibrary.assignIDs([
        recipe("disk", "how big is the downloads folder", "du -sh ~/Downloads"),
        recipe("disk", "total size of node_modules", "du -sh node_modules"),
        recipe("disk", "free disk space", "df -h"),
        recipe("git", "show the last ten commits", "git log --oneline -n 10"),
        recipe("git", "last five commits in one line each", "git log --oneline -n 5"),
        recipe("git", "what changed in the repo", "git status"),
        recipe("text", "count lines in notes", "wc -l notes.txt"),
    ])

    @Test func leaveOneOutCountsReachableTemplates() async {
        let report = await RetrievalSuite.run(library: Self.library, paraphrases: nil, paraphraseFile: "none", k: 4,
                                              minRecall1: nil, minRecallK: nil, run: fixtureRun)
        let loo = report.leaveOneOut
        #expect(loo.rows.count == 7)
        #expect(loo.template.reachable == 4)
        #expect(loo.rows.first { $0.command == "df -h" }?.sameTemplateElsewhere == 0)
        #expect(loo.rows.first { $0.command == "df -h" }?.templateRank == nil)
        // "total size of node_modules" shares "size"-like words only with the other du recipe's
        // template; the git pair shares "commits".
        let git = loo.rows.filter { $0.category == "git" && $0.sameTemplateElsewhere > 0 }
        #expect(git.allSatisfy { $0.templateRank == 1 })
        #expect(report.gates.isEmpty)
        #expect(loo.categories.map(\.category) == ["disk", "git", "text"])
    }

    @Test func recipeIsNeverItsOwnHit() async {
        let report = await RetrievalSuite.run(library: Self.library, paraphrases: nil, paraphraseFile: "none", k: 4,
                                              minRecall1: nil, minRecallK: nil, run: fixtureRun)
        for row in report.leaveOneOut.rows {
            #expect(!row.top.contains { $0.recipeID == row.id })
        }
    }

    @Test func paraphrasesCheckTargetsAndCopies() async {
        let cases = [
            RetrievalCase(id: "p1", query: "list recent commits compactly", expectedRecipeRequests: ["show the last ten commits"]),
            RetrievalCase(id: "p2", query: "how big is the downloads folder", expectedRecipeRequests: ["how big is the downloads folder"]),
            RetrievalCase(id: "p3", query: "bytes left on disk", expectedRecipeRequests: ["no such recipe"]),
        ]
        let report = await RetrievalSuite.run(library: Self.library, paraphrases: cases, paraphraseFile: "fixture", k: 4,
                                              minRecall1: nil, minRecallK: nil, run: fixtureRun)
        guard let section = report.paraphrase else {
            Issue.record("no paraphrase section")
            return
        }
        #expect(section.rows.first { $0.id == "p1" }?.templateRank != nil)
        #expect(section.exact.cases == 2)
        let gates = Dictionary(uniqueKeysWithValues: report.gates.map { ($0.name, $0) })
        #expect(gates["paraphrase-targets-exist"]?.newFailures == ["p3"])
        #expect(gates["paraphrase-not-copied"]?.newFailures == ["p2"])
    }

    @Test func recallFloorsBecomeAGate() async {
        let report = await RetrievalSuite.run(library: Self.library, paraphrases: nil, paraphraseFile: "none", k: 4,
                                              minRecall1: 0.99, minRecallK: 0.0, run: fixtureRun)
        #expect(report.gates.count == 1)
        #expect(report.gates[0].newFailures == ["template-recall@1"])
    }

    /// The real library and paraphrase file: targets exist, queries are not copies, and the set is big enough.
    @Test(.enabled(if: Repo.has("Evals/suites/retrieval.jsonl"), "Evals/suites/retrieval.jsonl is not there yet"))
    func realParaphraseFileIsUsable() async throws {
        let library = try RecipeLibrary.load(Repo.url("Sources/WindfallRecall/Recipes"))
        let cases = try JSONLines.load(RetrievalCase.self, from: Repo.paths.retrievalCases)
        #expect(cases.count >= 100)
        #expect(Set(cases.map(\.id)).count == cases.count)
        let report = await RetrievalSuite.run(library: library, paraphrases: cases, paraphraseFile: "retrieval.jsonl", k: 4,
                                              minRecall1: nil, minRecallK: nil, run: fixtureRun)
        for gate in report.gates {
            #expect(gate.passed, "\(gate.name): \(gate.newFailures)")
        }
        #expect(report.leaveOneOut.rows.count == library.count)
    }
}
