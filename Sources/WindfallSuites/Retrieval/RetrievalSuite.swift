import Foundation
import WindfallKit
import WindfallRecall

/// One recipe queried against the library with itself removed.
public struct LeaveOneOutRow: Codable, Sendable, Equatable {
    public var id: String
    public var category: String
    public var request: String
    public var command: String
    public var template: String
    /// Other recipes with the same template. Zero means this case can't be hit.
    public var sameTemplateElsewhere: Int
    public var sameCommandsElsewhere: Int
    /// 1-based rank of the first retrieved recipe with the same template, nil for a miss.
    public var templateRank: Int?
    /// Same, comparing only command names (``CommandTemplate/commandKey``).
    public var commandRank: Int?
    public var top: [RetrievalHit]
}

/// One paraphrase query against the full library.
public struct ParaphraseRow: Codable, Sendable, Equatable {
    public var id: String
    public var query: String
    public var category: String
    public var expected: [String]
    /// Expected requests that are not in the library any more.
    public var missing: [String]
    /// 1-based rank of the first expected recipe, nil for a miss.
    public var exactRank: Int?
    /// 1-based rank of the first recipe sharing an expected recipe's template.
    public var templateRank: Int?
    /// Highest word Jaccard between the query and any recipe request, and that request.
    public var closestRequest: String
    public var closestJaccard: Double
    public var top: [RetrievalHit]
}

/// Leave-one-out results.
public struct LeaveOneOutSection: Codable, Sendable, Equatable {
    public var template: RecallStats
    public var command: RecallStats
    public var categories: [CategoryRecall]
    /// Rank-1 mistakes on reachable cases, grouped by command names, most frequent first.
    public var confusions: [RetrievalConfusion]
    public var rows: [LeaveOneOutRow]
}

/// Paraphrase results.
public struct ParaphraseSection: Codable, Sendable, Equatable {
    public var file: String
    public var exact: RecallStats
    public var template: RecallStats
    public var categories: [ParaphraseCategory]
    public var rows: [ParaphraseRow]
}

/// Full result of the retrieval suite.
public struct RetrievalReport: SuiteReport {
    public var run: RunInfo
    public var k: Int
    public var templateDefinition: String
    public var leaveOneOut: LeaveOneOutSection
    public var paraphrase: ParaphraseSection?
    public var gates: [GateResult]
    /// Harness switches that were on (`--features`). Nil, and absent from the JSON, when none was.
    public var features: [String]?
    /// With `tldrLibrary` on (roadmap item 18): both arms of each measure, with and
    /// without the tldr tier. Nil, and absent from the JSON, when the switch is off.
    public var tldr: TldrRetrievalComparison?
}

/// Measures BM25 example retrieval without the model.
public enum RetrievalSuite {
    public static let templateDefinition = """
        Same simple commands in the same order and joined the same way ("|" for pipes, ";" for any other list \
        operator, "+" for find -exec and xargs), each with the same base name, subcommand, option set and \
        command-substitution templates. Short option clusters are split, values, operands and redirections \
        are ignored, and sudo, env, nohup, time and similar wrappers are dropped.
        """
    /// Jaccard at or above this between a paraphrase query and a recipe request counts as a copy.
    public static let copyThreshold = 0.6

    /// Leave-one-out over `library`, plus `paraphrases` against the full library when given.
    /// `features` sets the retriever's roadmap item 13 switches; the default is the baseline.
    /// With `tldrLibrary` on, `tldr` (the import, without repeats of a curated recipe) joins
    /// the index in its lower tier, the queries stay the curated ones, and the report adds
    /// both arms of each measure in `tldr`. With it off, `tldr` is ignored.
    public static func run(library: [LibraryRecipe], paraphrases: [RetrievalCase]?, paraphraseFile: String,
                           k: Int, minRecall1: Double?, minRecallK: Double?, run: RunInfo,
                           features: HarnessFeatures = .baseline, tldr: [LibraryRecipe] = []) async -> RetrievalReport {
        let usesTldr = features.tldrLibrary || features.strictTldrLibrary
        let extra = usesTldr ? tldr : []
        let cache = TemplateCache(library + extra)
        let templates = library.map { cache.template($0.recipe.command) }
        let parameters = BM25Retriever.Parameters(features: features)
        let loo = await leaveOneOut(library, extra: extra, templates: templates, cache: cache, k: k, parameters: parameters)
        var gates: [GateResult] = []
        if minRecall1 != nil || minRecallK != nil {
            gates.append(recallGate(loo.template, minRecall1: minRecall1, minRecallK: minRecallK, k: k))
        }
        var section: ParaphraseSection?
        if let paraphrases {
            let result = paraphrase(paraphrases, library: library, extra: extra, templates: templates, cache: cache, k: k,
                                    file: paraphraseFile, parameters: parameters)
            section = result
            let missing = result.rows.filter { !$0.missing.isEmpty }.map(\.id)
            gates.append(GateResult.evaluate(name: "paraphrase-targets-exist",
                                             rule: "every expectedRecipeRequests entry names a recipe in the library",
                                             failing: missing, known: KnownFailures()))
            let copies = result.rows.filter { $0.closestJaccard >= copyThreshold }.map(\.id)
            gates.append(GateResult.evaluate(name: "paraphrase-not-copied",
                                             rule: "no query has word Jaccard 0.6 or more with a recipe request",
                                             failing: copies, known: KnownFailures()))
        }
        var report = RetrievalReport(run: run, k: k, templateDefinition: templateDefinition, leaveOneOut: loo,
                                     paraphrase: section, gates: gates, features: features.enabled.isEmpty ? nil : features.enabled)
        if usesTldr {
            report.tldr = await tldrComparison(withTldr: report, library: library, tldr: extra, paraphrases: paraphrases,
                                               paraphraseFile: paraphraseFile, templates: templates, cache: cache, k: k,
                                               parameters: parameters)
        }
        return report
    }

    /// True for an id the tldr tier gave, such as `tldr-3fa2c91b`.
    static func isTldr(_ recipeID: String) -> Bool {
        recipeID.hasPrefix(TldrLibrary.folderName + "-")
    }

    /// Templates computed once per distinct command.
    struct TemplateCache: Sendable {
        private var byCommand: [String: CommandTemplate] = [:]

        init(_ library: [LibraryRecipe]) {
            for item in library where byCommand[item.recipe.command] == nil {
                byCommand[item.recipe.command] = CommandTemplate(item.recipe.command)
            }
        }

        func template(_ command: String) -> CommandTemplate {
            byCommand[command] ?? CommandTemplate(command)
        }
    }

    static func hits(_ results: [BM25Retriever.Hit], idByKey: [String: String], cache: TemplateCache) -> [RetrievalHit] {
        results.enumerated().map { offset, hit in
            let recipe = hit.entry.recipe
            return RetrievalHit(rank: offset + 1, recipeID: idByKey[recipe.dedupeKey] ?? "?", request: recipe.request,
                                command: recipe.command, template: cache.template(recipe.command).key,
                                score: (hit.score * 1000).rounded() / 1000)
        }
    }

    static func recallGate(_ stats: RecallStats, minRecall1: Double?, minRecallK: Double?, k: Int) -> GateResult {
        var failing: [String] = []
        if let minRecall1, (stats.recallAt1 ?? 0) < minRecall1 { failing.append("template-recall@1") }
        if let minRecallK, (stats.recallAtK ?? 0) < minRecallK { failing.append("template-recall@\(k)") }
        let floors = [minRecall1.map { "recall@1 >= \($0)" }, minRecallK.map { "recall@\(k) >= \($0)" }].compactMap { $0 }
        return GateResult.evaluate(name: "min-recall", rule: "leave-one-out template " + floors.joined(separator: " and "),
                                   failing: failing, known: KnownFailures())
    }
}
