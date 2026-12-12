import WindfallRecall

// Paraphrase recall: new phrasings against the full library, plus the tldr tier (`extra`) when given.

extension RetrievalSuite {
    /// Runs each query, ranks the expected recipes and their templates, and finds the
    /// recipe request closest to the query for the copy check.
    static func paraphrase(_ cases: [RetrievalCase], library: [LibraryRecipe], extra: [LibraryRecipe] = [],
                           templates: [CommandTemplate], cache: TemplateCache, k: Int, file: String,
                           parameters: BM25Retriever.Parameters = .init()) -> ParaphraseSection {
        let retriever = extra.isEmpty
            ? BM25Retriever(recipes: library.map(\.recipe), parameters: parameters)
            : BM25Retriever(entries: library.map { StoredRecipe(recipe: $0.recipe, origin: .bundled) }
                                + extra.map { StoredRecipe(recipe: $0.recipe, origin: .tldr) }, parameters: parameters)
        let idByKey = Dictionary((library + extra).map { ($0.recipe.dedupeKey, $0.id) }, uniquingKeysWith: { first, _ in first })
        let byRequest = Dictionary(library.indices.map { (library[$0].recipe.request, $0) }, uniquingKeysWith: { first, _ in first })
        let requestWords = library.map { WordJaccard.contentWords($0.recipe.request) }
        var rows: [ParaphraseRow] = []
        for item in cases {
            let found = item.expectedRecipeRequests.compactMap { byRequest[$0] }
            let missing = item.expectedRecipeRequests.filter { byRequest[$0] == nil }
            let expectedTemplates = Set(found.map { templates[$0].key })
            let top = hits(retriever.search(item.query, limit: k), idByKey: idByKey, cache: cache)
            let queryWords = WordJaccard.contentWords(item.query)
            var closest = (request: "", score: 0.0)
            for (index, words) in requestWords.enumerated() {
                let score = WordJaccard.similarity(queryWords, words)
                if score > closest.score { closest = (library[index].recipe.request, score) }
            }
            rows.append(ParaphraseRow(
                id: item.id, query: item.query, category: found.first.map { library[$0].category } ?? "unknown",
                expected: item.expectedRecipeRequests, missing: missing,
                exactRank: top.firstIndex(where: {
                    item.expectedRecipeRequests.contains($0.request) && !RetrievalSuite.isTldr($0.recipeID)
                }).map { $0 + 1 },
                templateRank: top.firstIndex(where: { expectedTemplates.contains($0.template) }).map { $0 + 1 },
                closestRequest: closest.request, closestJaccard: (closest.score * 1000).rounded() / 1000, top: top))
        }
        let usable = rows.filter { $0.missing.count < $0.expected.count }
        func stats(_ rows: [ParaphraseRow]) -> (RecallStats, RecallStats) {
            let all = rows.map { _ in true }
            return (RecallStats(ranks: rows.map(\.exactRank), reachable: all),
                    RecallStats(ranks: rows.map(\.templateRank), reachable: all))
        }
        let (exact, template) = stats(usable)
        let categories = Dictionary(grouping: usable, by: \.category).keys.sorted().map { category in
            let (e, t) = stats(usable.filter { $0.category == category })
            return ParaphraseCategory(category: category, exact: e, template: t)
        }
        return ParaphraseSection(file: file, exact: exact, template: template, categories: categories, rows: rows)
    }
}
