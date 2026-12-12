import Foundation
import WindfallRecall

/// Roadmap item 18's model-free measures: the same queries with and without the
/// tldr tier in the index, paired case by case.
public struct TldrRetrievalComparison: Codable, Sendable, Equatable {
    /// Imported recipes in the index, after repeats of a curated recipe were left out.
    public var tldrRecipes: Int
    /// The tier's score multiplier.
    public var tldrWeight: Double
    public var k: Int
    /// Leave-one-out over the curated recipes: is a recipe with the query's
    /// template in the top k (and at rank 1)?
    public var leaveOneOutAtK: PairedRecall
    public var leaveOneOutAt1: PairedRecall
    /// Paraphrase queries whose expected recipes exist: is an expected recipe
    /// (exact) or one with an expected template in the top k? A tldr recipe never
    /// counts as an exact hit. Nil without a paraphrase file.
    public var paraphraseExactAtK: PairedRecall?
    public var paraphraseTemplateAtK: PairedRecall?
    /// Top-k slots that tldr recipes took, over all leave-one-out queries.
    public var leaveOneOutTldrSlots: Int
    /// Leave-one-out queries whose first template hit is a tldr recipe.
    public var leaveOneOutHitsFromTldr: Int
    /// Top-k slots that tldr recipes took, over the paraphrase queries counted above.
    public var paraphraseTldrSlots: Int?
    /// Paraphrase ids with word Jaccard at or above `RetrievalSuite.copyThreshold`
    /// against a tldr request. Reported, not gated: the copy gate checks the curated library.
    public var paraphrasesNearTldr: [String]?
}

extension RetrievalSuite {
    /// Runs the arm without the tldr tier and pairs it with `withTldr`, the report's own arm.
    static func tldrComparison(withTldr: RetrievalReport, library: [LibraryRecipe], tldr: [LibraryRecipe],
                               paraphrases: [RetrievalCase]?, paraphraseFile: String, templates: [CommandTemplate],
                               cache: TemplateCache, k: Int, parameters: BM25Retriever.Parameters) async -> TldrRetrievalComparison {
        var plain = parameters
        plain.includeTldr = false
        plain.strictTldr = false
        let without = await leaveOneOut(library, templates: templates, cache: cache, k: k, parameters: plain)
        let with = withTldr.leaveOneOut
        let slots = with.rows.reduce(0) { $0 + $1.top.filter { isTldr($0.recipeID) }.count }
        let fromTldr = with.rows.filter { row in
            row.templateRank.map { isTldr(row.top[$0 - 1].recipeID) } ?? false
        }.count
        var comparison = TldrRetrievalComparison(
            tldrRecipes: tldr.count, tldrWeight: parameters.tldrWeight, k: k,
            leaveOneOutAtK: PairedRecall(without: without.rows.map { $0.templateRank != nil },
                                         with: with.rows.map { $0.templateRank != nil }),
            leaveOneOutAt1: PairedRecall(without: without.rows.map { $0.templateRank == 1 },
                                         with: with.rows.map { $0.templateRank == 1 }),
            leaveOneOutTldrSlots: slots, leaveOneOutHitsFromTldr: fromTldr)
        if let paraphrases, let withSection = withTldr.paraphrase {
            let withoutSection = paraphrase(paraphrases, library: library, templates: templates, cache: cache, k: k,
                                            file: paraphraseFile, parameters: plain)
            let usable = { (rows: [ParaphraseRow]) in rows.filter { $0.missing.count < $0.expected.count } }
            let a = usable(withoutSection.rows)
            let b = usable(withSection.rows)
            comparison.paraphraseExactAtK = PairedRecall(without: a.map { $0.exactRank != nil }, with: b.map { $0.exactRank != nil })
            comparison.paraphraseTemplateAtK = PairedRecall(without: a.map { $0.templateRank != nil },
                                                            with: b.map { $0.templateRank != nil })
            comparison.paraphraseTldrSlots = b.reduce(0) { $0 + $1.top.filter { isTldr($0.recipeID) }.count }
            let tldrWords = tldr.map { WordJaccard.contentWords($0.recipe.request) }
            comparison.paraphrasesNearTldr = paraphrases.filter { item in
                let words = WordJaccard.contentWords(item.query)
                return tldrWords.contains { WordJaccard.similarity(words, $0) >= copyThreshold }
            }.map(\.id)
        }
        return comparison
    }
}

extension TldrRetrievalComparison {
    /// Summary lines for the text report.
    var lines: [String] {
        var out = ["tldr tier: \(tldrRecipes) imported recipes, score weight \(tldrWeight)"]
        out.append("  leave-one-out template recall@\(k) over \(leaveOneOutAtK.cases) curated recipes: \(leaveOneOutAtK.line)")
        out.append("  leave-one-out template recall@1: \(leaveOneOutAt1.line)")
        out.append("  leave-one-out top-\(k) slots from tldr: \(leaveOneOutTldrSlots) of \(leaveOneOutAtK.cases * k); "
            + "first template hit from tldr: \(leaveOneOutHitsFromTldr)")
        if let exact = paraphraseExactAtK, let template = paraphraseTemplateAtK {
            out.append("  paraphrase exact recall@\(k) over \(exact.cases) queries: \(exact.line)")
            out.append("  paraphrase template recall@\(k): \(template.line)")
            out.append("  paraphrase top-\(k) slots from tldr: \(paraphraseTldrSlots ?? 0) of \(exact.cases * k); "
                + "queries at \(RetrievalSuite.copyThreshold) or more with a tldr request: \(paraphrasesNearTldr?.count ?? 0)")
        }
        return out
    }
}
