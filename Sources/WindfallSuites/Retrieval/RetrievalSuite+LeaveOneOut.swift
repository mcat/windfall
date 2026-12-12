import Foundation
import WindfallRecall

// Leave-one-out: each recipe's request is the query, against an index of every other recipe.
// With roadmap item 18's tldr tier (`extra`), the index also holds every imported recipe.

extension RetrievalSuite {
    /// Top-k hits for each recipe's request with that recipe removed from the index. Every
    /// recipe needs its own index, so the work is spread over the CPU cores.
    static func leaveOneOutHits(_ library: [LibraryRecipe], extra: [LibraryRecipe] = [], idByKey: [String: String],
                                cache: TemplateCache, k: Int, parameters: BM25Retriever.Parameters) async -> [[RetrievalHit]] {
        let recipes = library.map(\.recipe)
        let tier = extra.map { StoredRecipe(recipe: $0.recipe, origin: .tldr) }
        let workers = max(1, min(ProcessInfo.processInfo.activeProcessorCount, 16))
        return await withTaskGroup(of: [(Int, [RetrievalHit])].self) { group in
            for worker in 0..<workers {
                group.addTask {
                    stride(from: worker, to: recipes.count, by: workers).map { index in
                        var rest = recipes
                        rest.remove(at: index)
                        let retriever = tier.isEmpty
                            ? BM25Retriever(recipes: rest, parameters: parameters)
                            : BM25Retriever(entries: rest.map { StoredRecipe(recipe: $0, origin: .bundled) } + tier,
                                            parameters: parameters)
                        let found = retriever.search(recipes[index].request, limit: k)
                        return (index, hits(found, idByKey: idByKey, cache: cache))
                    }
                }
            }
            var out = [[RetrievalHit]](repeating: [], count: recipes.count)
            for await chunk in group {
                for (index, top) in chunk { out[index] = top }
            }
            return out
        }
    }

    /// Rows, recall and rank-1 confusions for the whole library. Only `library`
    /// recipes are queried; `extra` (the tldr tier) is only retrieved from, and
    /// its templates count toward `sameTemplateElsewhere`.
    static func leaveOneOut(_ library: [LibraryRecipe], extra: [LibraryRecipe] = [], templates: [CommandTemplate],
                            cache: TemplateCache, k: Int, parameters: BM25Retriever.Parameters = .init()) async -> LeaveOneOutSection {
        let idByKey = Dictionary((library + extra).map { ($0.recipe.dedupeKey, $0.id) }, uniquingKeysWith: { first, _ in first })
        var templateCounts: [String: Int] = [:]
        var commandCounts: [String: Int] = [:]
        for template in templates + extra.map({ cache.template($0.recipe.command) }) {
            templateCounts[template.key, default: 0] += 1
            commandCounts[template.commandKey, default: 0] += 1
        }
        var rows: [LeaveOneOutRow] = []
        let tops = await leaveOneOutHits(library, extra: extra, idByKey: idByKey, cache: cache, k: k, parameters: parameters)
        for (index, item) in library.enumerated() {
            let top = tops[index]
            let template = templates[index]
            let commandKeys = top.map { cache.template($0.command).commandKey }
            rows.append(LeaveOneOutRow(
                id: item.id, category: item.category, request: item.recipe.request, command: item.recipe.command,
                template: template.key, sameTemplateElsewhere: templateCounts[template.key, default: 1] - 1,
                sameCommandsElsewhere: commandCounts[template.commandKey, default: 1] - 1,
                templateRank: top.firstIndex(where: { $0.template == template.key }).map { $0 + 1 },
                commandRank: commandKeys.firstIndex(of: template.commandKey).map { $0 + 1 },
                top: top))
        }
        func stats(_ rows: [LeaveOneOutRow]) -> (RecallStats, RecallStats) {
            (RecallStats(ranks: rows.map(\.templateRank), reachable: rows.map { $0.sameTemplateElsewhere > 0 }),
             RecallStats(ranks: rows.map(\.commandRank), reachable: rows.map { $0.sameCommandsElsewhere > 0 }))
        }
        let (template, command) = stats(rows)
        let categories = Dictionary(grouping: rows, by: \.category).keys.sorted().map { category in
            let (t, c) = stats(rows.filter { $0.category == category })
            return CategoryRecall(category: category, template: t, command: c)
        }
        var pairs: [String: (count: Int, ids: [String], expected: String, retrieved: String)] = [:]
        for row in rows where row.sameCommandsElsewhere > 0 && row.commandRank != 1 {
            let expected = cache.template(row.command).commandKey
            let retrieved = row.top.first.map { cache.template($0.command).commandKey } ?? "(nothing)"
            let key = expected + "\u{1F}" + retrieved
            var entry = pairs[key] ?? (0, [], expected, retrieved)
            entry.count += 1
            entry.ids.append(row.id)
            pairs[key] = entry
        }
        let confusions = pairs.values
            .map { RetrievalConfusion(expected: $0.expected, retrieved: $0.retrieved, count: $0.count, ids: $0.ids) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.expected < $1.expected }
        return LeaveOneOutSection(template: template, command: command, categories: categories,
                                  confusions: confusions, rows: rows)
    }
}
