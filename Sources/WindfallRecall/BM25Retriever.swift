import Foundation
import WindfallKit

/// BM25 retrieval over recipe request text, tags and command tokens, with
/// synonym expansion on the query side.
///
/// Fields are weighted into one term frequency per document (a simple
/// BM25F): request and tags count fully, command tokens count a little.
/// Expanded synonym terms get a reduced query weight. Personal recipes get
/// a small score boost. Ties fall back to personal first, then load order.
///
/// Two roadmap item 13 switches change ranking and are off by default:
/// `splitSynonymGroups` expands with `Synonyms.splitExpansions`, and
/// `fileFolderRanking` demotes recipes about folders for requests about
/// files, and the reverse (``FileFolderKind``). With both off, results are
/// what they were before the switches existed.
///
/// Roadmap item 18's `includeTldr` indexes entries whose origin is `.tldr`
/// (recipes imported from tldr-pages) in a lower tier: their scores are
/// multiplied by `tldrWeight`, below 1, so a curated recipe wins a tie. With
/// the switch off, tldr entries are dropped before indexing, so the index and
/// every score are what they would be without them.
public struct BM25Retriever: RecipeRetrieving {
    /// Tuning knobs. The defaults are what the tests are written against.
    public struct Parameters: Sendable, Hashable {
        public var k1: Double = 1.2
        public var b: Double = 0.75
        public var requestWeight: Double = 1.0
        public var tagWeight: Double = 0.8
        public var commandWeight: Double = 0.3
        /// Query weight of a synonym term relative to a literal term.
        public var expansionWeight: Double = 0.35
        /// Score multiplier for personal history.
        public var personalBoost: Double = 1.08
        /// Expand query terms with the concept groups in `Synonyms`. Phrase
        /// rewriting ("how many" to "count") is part of tokenizing and stays on.
        public var expandSynonyms: Bool = true
        /// Roadmap item 13: use the split synonym groups (HarnessFeatures.splitSynonymGroups).
        public var splitSynonymGroups: Bool = false
        /// Roadmap item 13: rank file and folder recipes by what the request asks for
        /// (HarnessFeatures.fileFolderRanking).
        public var fileFolderRanking: Bool = false
        /// Roadmap item 18: retrieve from the tldr tier too (HarnessFeatures.tldrLibrary).
        public var includeTldr: Bool = false
        /// Roadmap item 18b: retrieve from `.tldr` entries in a separate secondary BM25
        /// index so curated IDF and rankings never change (HarnessFeatures.strictTldrLibrary).
        public var strictTldr: Bool = false
        /// Replaces the compiled `Synonyms` phrase and concept tables. Nil keeps
        /// them exactly, which is what normal use and a config without
        /// `synonymFile` do.
        public var synonymTable: SynonymTable? = nil
        /// Score multiplier for the tldr tier. Fixed at 0.9, about the reciprocal of
        /// `personalBoost`, before any measurement; it was not tuned.
        public var tldrWeight: Double = 0.9

        public init() {}

        /// The defaults with the retrieval switches (items 13 and 18) taken from `features`.
        public init(features: HarnessFeatures) {
            self.init()
            splitSynonymGroups = features.splitSynonymGroups
            fileFolderRanking = features.fileFolderRanking
            includeTldr = features.tldrLibrary
            strictTldr = features.strictTldrLibrary
        }
    }

    private struct Posting: Sendable {
        var doc: Int32
        var tf: Float
    }

    private final class SecondaryBox: Sendable {
        let retriever: BM25Retriever
        init(_ retriever: BM25Retriever) { self.retriever = retriever }
    }

    /// Everything indexed in the primary index, in load order.
    public let entries: [StoredRecipe]
    public let parameters: Parameters
    private let termIDs: [String: Int]
    private let postings: [[Posting]]
    private let idf: [Double]
    /// k1 * (1 - b + b * dl / avgdl) per document.
    private let lengthNorm: [Double]
    /// Each entry's ``FileFolderKind``. Empty unless `fileFolderRanking` is on.
    private let kinds: [FileFolderKind?]
    /// Separate `.tldr` BM25 index when `parameters.strictTldr` is on (and `includeTldr` is off).
    private let secondaryBox: SecondaryBox?

    /// Indexes stored recipes. Order matters only for breaking ties.
    /// Entries with origin `.tldr` are left out unless `parameters.includeTldr` is on;
    /// when `parameters.strictTldr` is on without `includeTldr`, `.tldr` entries are
    /// indexed in a separate secondary retriever so curated IDF and rankings stay untouched.
    public init(entries: [StoredRecipe], parameters: Parameters = Parameters()) {
        let useStrictSecondary = parameters.strictTldr && !parameters.includeTldr
        let imported = useStrictSecondary ? entries.filter { $0.origin == .tldr } : []
        let entries = parameters.includeTldr ? entries : entries.filter { $0.origin != .tldr }
        self.entries = entries
        self.parameters = parameters
        if useStrictSecondary, !imported.isEmpty {
            var secondaryParams = parameters
            secondaryParams.strictTldr = false
            secondaryParams.includeTldr = true
            self.secondaryBox = SecondaryBox(BM25Retriever(entries: imported, parameters: secondaryParams))
        } else {
            self.secondaryBox = nil
        }

        var termIDs: [String: Int] = [:]
        var postings: [[Posting]] = []
        var lengths: [Double] = []
        lengths.reserveCapacity(entries.count)

        for (doc, entry) in entries.enumerated() {
            var tf: [Int: Double] = [:]
            var length = 0.0
            func add(_ terms: [String], _ weight: Double) {
                for term in terms {
                    let id: Int
                    if let existing = termIDs[term] {
                        id = existing
                    } else {
                        id = postings.count
                        termIDs[term] = id
                        postings.append([])
                    }
                    tf[id, default: 0] += weight
                    length += weight
                }
            }
            let r = entry.recipe
            add(Tokenizer.terms(r.request, synonyms: parameters.synonymTable), parameters.requestWeight)
            add(r.tags.flatMap { Tokenizer.terms($0, synonyms: parameters.synonymTable) }, parameters.tagWeight)
            add(Tokenizer.commandTerms(r.command), parameters.commandWeight)
            for (id, f) in tf {
                postings[id].append(Posting(doc: Int32(doc), tf: Float(f)))
            }
            lengths.append(length)
        }

        let n = Double(entries.count)
        let avg = lengths.isEmpty ? 1 : max(lengths.reduce(0, +) / n, 0.0001)
        self.termIDs = termIDs
        self.postings = postings
        self.idf = postings.map { list in
            let df = Double(list.count)
            return log(1 + (n - df + 0.5) / (df + 0.5))
        }
        self.lengthNorm = lengths.map { parameters.k1 * (1 - parameters.b + parameters.b * $0 / avg) }
        self.kinds = parameters.fileFolderRanking ? entries.map { FileFolderKind.recipe($0.recipe) } : []
    }

    /// Indexes plain recipes, all treated as bundled.
    public init(recipes: [Recipe], parameters: Parameters = Parameters()) {
        self.init(entries: recipes.map { StoredRecipe(recipe: $0, origin: .bundled) }, parameters: parameters)
    }

    /// Number of indexed recipes across the primary and any strict secondary tier.
    public var count: Int { entries.count + (secondaryBox?.retriever.count ?? 0) }

    public func top(_ k: Int, for request: String) -> [ScoredRecipe] {
        search(request, limit: k).map { ScoredRecipe(recipe: $0.entry.recipe, score: $0.score) }
    }

    /// One search result with its origin, for callers that care.
    public struct Hit: Sendable, Hashable {
        public var entry: StoredRecipe
        public var score: Double
    }

    /// Best matches, highest score first, at most one per distinct command.
    /// Recipes with no matching term are left out.
    public func search(_ request: String, limit k: Int) -> [Hit] {
        guard k > 0 else { return [] }
        let curatedHits = primarySearch(request, limit: k)
        guard let secondary = secondaryBox?.retriever else { return curatedHits }
        return mergeStrictTier(curatedHits: curatedHits, secondary: secondary, request: request, limit: k)
    }

    private func primarySearch(_ request: String, limit k: Int) -> [Hit] {
        guard k > 0, !entries.isEmpty else { return [] }
        let weights = queryWeights(request)
        guard !weights.isEmpty else { return [] }

        var scores = [Double](repeating: 0, count: entries.count)
        let k1p1 = parameters.k1 + 1
        // Sorted so float sums happen in a fixed order and ties stay stable.
        for (id, qw) in weights.sorted(by: { $0.key < $1.key }) {
            let w = qw * idf[id]
            for p in postings[id] {
                let tf = Double(p.tf)
                let d = Int(p.doc)
                scores[d] += w * tf * k1p1 / (tf + lengthNorm[d])
            }
        }

        let wanted = parameters.fileFolderRanking ? FileFolderKind.request(request) : nil
        var hits: [(doc: Int, score: Double)] = []
        for (doc, s) in scores.enumerated() where s > 0 {
            var boosted: Double
            switch entries[doc].origin {
            case .personal: boosted = s * parameters.personalBoost
            case .tldr: boosted = s * parameters.tldrWeight
            case .bundled: boosted = s
            }
            if let wanted, let kind = kinds[doc], kind != wanted { boosted *= FileFolderKind.demotion }
            hits.append((doc, boosted))
        }
        hits.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            let ap = entries[a.doc].origin == .personal
            let bp = entries[b.doc].origin == .personal
            if ap != bp { return ap }
            return a.doc < b.doc
        }
        // One slot per distinct command: two requests for the same command waste an example.
        var seenCommands = Set<String>()
        var out: [Hit] = []
        for hit in hits where out.count < k {
            guard seenCommands.insert(entries[hit.doc].recipe.commandKey).inserted else { continue }
            out.append(Hit(entry: entries[hit.doc], score: hit.score))
        }
        return out
    }

    /// Combines untouched curated hits with the secondary `.tldr` index (`strictTldr`).
    private func mergeStrictTier(curatedHits: [Hit], secondary: BM25Retriever, request: String, limit k: Int) -> [Hit] {
        if curatedHits.count < k {
            var seenCommands = Set(curatedHits.map(\.entry.recipe.commandKey))
            var out = curatedHits
            for hit in secondary.search(request, limit: max(k * 2, 4)) where out.count < k {
                guard seenCommands.insert(hit.entry.recipe.commandKey).inserted else { continue }
                out.append(hit)
            }
            return out
        }
        guard k >= 2 else { return curatedHits }
        let queryStems = Set(Tokenizer.terms(request, synonyms: parameters.synonymTable))
        guard !queryStems.isEmpty else { return curatedHits }
        let covered = curatedHits.reduce(into: Set<String>()) {
            $0.formUnion(Self.allStems($1.entry.recipe, synonyms: parameters.synonymTable))
        }
        let uncovered = queryStems.subtracting(covered)
        guard !uncovered.isEmpty else { return curatedHits }
        let tailTextMatches = queryStems.intersection(
            Self.textStems(curatedHits[k - 1].entry.recipe, synonyms: parameters.synonymTable)
        ).count
        let keptCommands = Set(curatedHits.dropLast().map(\.entry.recipe.commandKey))
        for hit in secondary.search(request, limit: max(k * 2, 4)) {
            guard !keptCommands.contains(hit.entry.recipe.commandKey) else { continue }
            let candidateText = Self.textStems(hit.entry.recipe, synonyms: parameters.synonymTable)
            if !candidateText.isDisjoint(with: uncovered), queryStems.intersection(candidateText).count > tailTextMatches {
                return Array(curatedHits.dropLast()) + [hit]
            }
        }
        return curatedHits
    }

    private static func textStems(_ recipe: Recipe, synonyms: SynonymTable?) -> Set<String> {
        Set(Tokenizer.terms(recipe.request, synonyms: synonyms)
            + recipe.tags.flatMap { Tokenizer.terms($0, synonyms: synonyms) })
    }

    private static func allStems(_ recipe: Recipe, synonyms: SynonymTable?) -> Set<String> {
        textStems(recipe, synonyms: synonyms).union(Tokenizer.commandTerms(recipe.command))
    }

    /// Term id to query weight: literal terms at 1, synonyms at the expansion weight.
    private func queryWeights(_ request: String) -> [Int: Double] {
        var weights: [Int: Double] = [:]
        let literal = Tokenizer.terms(request, synonyms: parameters.synonymTable)
        for term in literal {
            if let id = termIDs[term] { weights[id] = 1 }
        }
        guard parameters.expandSynonyms else { return weights }
        let ew = parameters.expansionWeight
        for term in Set(literal) {
            let relatedTerms = parameters.synonymTable?.related(to: term, splitGroups: parameters.splitSynonymGroups)
                ?? Synonyms.related(to: term, splitGroups: parameters.splitSynonymGroups)
            for related in relatedTerms {
                guard let id = termIDs[related] else { continue }
                if (weights[id] ?? 0) < ew { weights[id] = ew }
            }
        }
        return weights
    }
}
