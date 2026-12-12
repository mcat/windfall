import Foundation
import Testing
import WindfallKit
import WindfallRecall
import WindfallSuites

/// `windfall suite retrieval --features`: the one flag added to the suites for roadmap item 13.
@Suite struct SuiteFeaturesFlagTests {
    @Test func parsesNamesAndRejectsUnknownOnes() throws {
        let allowed: Set<String> = ["--features"]
        #expect(try SuiteArgumentParser.parse([], allowed: allowed).features == .baseline)
        let both = try SuiteArgumentParser.parse(["--features", "splitSynonymGroups,fileFolderRanking"], allowed: allowed).features
        #expect(both.splitSynonymGroups && both.fileFolderRanking)
        #expect(both.enabled == ["splitSynonymGroups", "fileFolderRanking"])
        #expect(try SuiteArgumentParser.parse(["--features=splitSynonymGroups"], allowed: allowed).features.enabled == ["splitSynonymGroups"])
        #expect(throws: SuiteError.self) { try SuiteArgumentParser.parse(["--features", "nope"], allowed: allowed) }
        #expect(throws: SuiteError.self) { try SuiteArgumentParser.parse(["--features", "x"], allowed: ["--json"]) }
    }

    @Test func onlyRetrievalTakesIt() async {
        let status = await SuiteCommand.run(arguments: ["risk", "--features", "splitSynonymGroups"]) { _, _ in }
        #expect(status == 2)
    }

    @Test func reportNamesTheSwitchesOnlyWhenOn() async throws {
        let library = RecipeLibrary.assignIDs([
            LibraryRecipe(id: "", category: "processes", recipe: Recipe(request: "quit Slack", command: #"osascript -e 'quit app "Slack"'"#, risk: .caution)),
            LibraryRecipe(id: "", category: "processes", recipe: Recipe(request: "quit Mail", command: #"osascript -e 'quit app "Mail"'"#, risk: .caution)),
            LibraryRecipe(id: "", category: "processes", recipe: Recipe(request: "force kill pid 4321", command: "kill -9 4321", risk: .destructive)),
        ])
        let info = RunInfo(suite: "retrieval", inputs: [])
        let off = await RetrievalSuite.run(library: library, paraphrases: nil, paraphraseFile: "none", k: 4,
                                           minRecall1: nil, minRecallK: nil, run: info)
        #expect(off.features == nil)
        #expect(!(try SuiteFormat.json(off)).contains("\"features\""))
        var features = HarnessFeatures.baseline
        features.splitSynonymGroups = true
        let on = await RetrievalSuite.run(library: library, paraphrases: nil, paraphraseFile: "none", k: 4,
                                          minRecall1: nil, minRecallK: nil, run: info, features: features)
        #expect(on.features == ["splitSynonymGroups"])
        #expect(on.summary(verbose: false).contains("features on: splitSynonymGroups"))
    }
}
