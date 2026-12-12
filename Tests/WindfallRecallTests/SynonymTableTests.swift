import Foundation
import Testing
import WindfallKit
@testable import WindfallRecall

@Suite struct SynonymTableTests {
    @Test func standardIsTheCompiledTable() {
        let table = SynonymTable.standard
        #expect(table.groups == Synonyms.groups)
        #expect(table.phrases == Synonyms.phrases.map { [$0.0, $0.1] })
        for (stem, related) in Synonyms.expansions {
            #expect(table.related(to: stem) == related)
        }
        #expect(table.related(to: Stemmer.stem("delete")).contains("rm"))
        #expect(table.related(to: Stemmer.stem("huge")).contains(Stemmer.stem("large")))
        #expect(Synonyms.rewritePhrases(Tokenizer.words("how many files"))
            == table.rewritePhrases(Tokenizer.words("how many files")))
    }

    @Test func customGroupsDriveExpansion() {
        let recipes = [
            Recipe(request: "delete files", command: "rm file", risk: .safe),
            Recipe(request: "list files", command: "ls", risk: .safe),
        ]
        var parameters = BM25Retriever.Parameters()
        parameters.synonymTable = SynonymTable(groups: [["delete", "obliterate"]])
        let hits = BM25Retriever(recipes: recipes, parameters: parameters).top(2, for: "obliterate")
        #expect(hits.first?.recipe.command == "rm file")
        #expect(BM25Retriever(recipes: recipes).top(2, for: "obliterate").isEmpty)
    }

    @Test func customPhrasesDriveRewriting() {
        let recipes = [
            Recipe(request: "delete files", command: "rm file", risk: .safe),
            Recipe(request: "list files", command: "ls", risk: .safe),
        ]
        var parameters = BM25Retriever.Parameters()
        parameters.synonymTable = SynonymTable(phrases: [["vanish", "delete"]])
        let hits = BM25Retriever(recipes: recipes, parameters: parameters).top(2, for: "vanish")
        #expect(hits.first?.recipe.command == "rm file")
        #expect(BM25Retriever(recipes: recipes).top(2, for: "vanish").isEmpty)
    }

    @Test func splitGroupsUseTheCustomGroups() {
        let table = SynonymTable(groups: [["kill", "quit", "force", "end"]])
        // The compiled senses split "end" away and keep "quit" graceful.
        #expect(table.related(to: Stemmer.stem("quit"), splitGroups: true).contains(Stemmer.stem("kill")) == false)
        #expect(table.related(to: Stemmer.stem("quit"), splitGroups: false).contains(Stemmer.stem("kill")))
    }

    @Test func decodingRejectsMalformedTables() {
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(SynonymTable.self, from: Data(#"{"phrases":[["a","b","c"]]}"#.utf8))
        }
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(SynonymTable.self, from: Data(#"{"groups":[[]]}"#.utf8))
        }
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(SynonymTable.self, from: Data(#"{"groups":[["ok",""]}]}"#.utf8))
        }
    }
}