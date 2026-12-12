import Foundation

/// One line of Evals/suites/retrieval.jsonl: a request in new words and the
/// recipes that answer it.
///
/// Queries are written without copying recipe requests, so they measure
/// recall on phrasings the library has not seen. `expectedRecipeRequests`
/// holds the exact `request` text of every recipe that would be a good
/// example; the suite checks that each one still exists in the library.
public struct RetrievalCase: Codable, Sendable, Hashable {
    public var id: String
    public var query: String
    public var expectedRecipeRequests: [String]
    public var notes: String?

    public init(id: String, query: String, expectedRecipeRequests: [String], notes: String? = nil) {
        self.id = id
        self.query = query
        self.expectedRecipeRequests = expectedRecipeRequests
        self.notes = notes
    }
}

/// One retrieved recipe.
public struct RetrievalHit: Codable, Sendable, Hashable {
    public var rank: Int
    public var recipeID: String
    public var request: String
    public var command: String
    public var template: String
    public var score: Double
}

/// Recall counts for one slice of cases.
public struct RecallStats: Codable, Sendable, Equatable {
    public var cases: Int
    /// Cases that can be hit at all, e.g. whose template another recipe shares.
    public var reachable: Int
    public var hitsAt1: Int
    public var hitsAtK: Int
    /// Hits over all cases.
    public var recallAt1: Double?
    public var recallAtK: Double?
    /// Hits over reachable cases.
    public var reachableRecallAt1: Double?
    public var reachableRecallAtK: Double?

    /// Counts from first-hit ranks (nil for a miss); `reachable` says which cases could hit.
    public init(ranks: [Int?], reachable: [Bool]) {
        cases = ranks.count
        self.reachable = reachable.filter { $0 }.count
        hitsAt1 = ranks.filter { $0 == 1 }.count
        hitsAtK = ranks.filter { $0 != nil }.count
        recallAt1 = SuiteFormat.ratio(hitsAt1, cases)
        recallAtK = SuiteFormat.ratio(hitsAtK, cases)
        reachableRecallAt1 = SuiteFormat.ratio(hitsAt1, self.reachable)
        reachableRecallAtK = SuiteFormat.ratio(hitsAtK, self.reachable)
    }

    /// "r@1 41.2% r@k 70.1% (of 300 reachable: 48.0% / 81.7%)".
    func line(k: Int) -> String {
        var text = "recall@1 \(SuiteFormat.percent(recallAt1)), recall@\(k) \(SuiteFormat.percent(recallAtK))"
        if reachable != cases {
            text += " (reachable \(reachable): \(SuiteFormat.percent(reachableRecallAt1)) / \(SuiteFormat.percent(reachableRecallAtK)))"
        }
        return text
    }
}

/// A recall breakdown row.
public struct CategoryRecall: Codable, Sendable, Equatable {
    public var category: String
    public var template: RecallStats
    public var command: RecallStats
}

/// Paraphrase recall for one category.
public struct ParaphraseCategory: Codable, Sendable, Equatable {
    public var category: String
    /// An expected recipe itself was retrieved.
    public var exact: RecallStats
    /// A recipe with an expected recipe's template was retrieved.
    public var template: RecallStats
}

/// How often one expected command shape came back as another at rank 1.
public struct RetrievalConfusion: Codable, Sendable, Equatable {
    public var expected: String
    public var retrieved: String
    public var count: Int
    public var ids: [String]
}
