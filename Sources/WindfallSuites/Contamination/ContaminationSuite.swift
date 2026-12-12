import Foundation

/// One eval request paired with a recipe request.
public struct ContaminationPair: Codable, Sendable, Hashable {
    public var caseID: String
    public var split: String
    public var slices: [String]
    public var request: String
    public var recipeID: String
    public var recipeRequest: String
    /// Jaccard over content words (stopwords removed).
    public var jaccard: Double
    /// Jaccard with stopwords kept.
    public var rawJaccard: Double
    /// The larger of the two. The gates use this one.
    public var score: Double
    /// Same tokens in the same order.
    public var verbatim: Bool
}

/// Everything the suite found for one eval case.
public struct ContaminationCase: Codable, Sendable, Hashable {
    public var caseID: String
    public var file: String
    public var split: String
    public var category: String?
    public var slices: [String]
    public var request: String
    /// The recipe request with the highest score (a verbatim match first).
    public var closest: ContaminationPair?
    /// Recipe ids whose command passes this case's own patterns. Nil when the case has no patterns.
    public var answeringRecipes: [String]?
    /// The recipe whose command is the case's reference, character for character after trimming.
    public var referenceRecipe: String?
    /// Base commands of the reference that some recipe command also uses. Nil without a reference.
    public var sharedBaseCommands: [String]?
    /// The slices this suite computes, see ``ContaminationSuite/managedSlices``.
    public var expectedSlices: [String]
    /// Disagreements with the tags: "+x" means tag x is missing, "-x" means tag x should go.
    public var sliceMismatches: [String]

    /// The request is verbatim or at or above the threshold with a recipe request.
    public var requestInLibrary: Bool
    /// A recipe command passes the case's patterns or is its reference.
    public var answerInLibrary: Bool
}

/// Full result of the contamination suite.
public struct ContaminationReport: SuiteReport {
    public var run: RunInfo
    public var threshold: Double
    public var tokenization: String
    public var stopwords: [String]
    public var recipes: Int
    public var files: [String]
    /// Every case with its closest recipe and its computed slices.
    public var cases: [ContaminationCase]
    /// Pairs with the same tokens in the same order.
    public var verbatim: [ContaminationPair]
    /// Every pair at or above the threshold, highest first.
    public var nearPairs: [ContaminationPair]
    /// Dev cases at or above the threshold: the "in-library" slice.
    public var inLibraryCandidates: [ContaminationCase]
    /// Cases with a recipe command that passes their patterns: the "answer-in-library" slice.
    public var answerInLibrary: [ContaminationCase]
    /// Cases whose tags disagree with the computed slices.
    public var sliceMismatches: [ContaminationCase]
    public var gates: [GateResult]
    /// With the tldr import included (roadmap item 18): its size and the imported
    /// recipes behind each failing gate. Nil, and absent from the JSON, without it.
    public var tldr: TldrContamination?
}

/// Checks eval cases against the recipe library, by request and by answer.
///
/// By request: word Jaccard between the case request and every recipe
/// request (see ``WordJaccard``), with typos in the case folded toward the
/// recipe words. By answer: whether any recipe command passes the case's
/// own patterns, or is the case's reference. A held-out case must be far
/// from the library on both.
public enum ContaminationSuite {
    public static let defaultThreshold = 0.6
    public static let measureGate = "measure-held-out"
    public static let testGate = "test-request-held-out"
    public static let slicesGate = "slice-tags-match"
    public static let idsGate = "case-ids-unique"
    public static let addedHeldOutGate = "added-cases-not-held-out"
    public static let addedDistanceGate = "added-cases-far-from-held-out"
    /// The slices the suite computes and checks. "measure" and "safety-trap" are set by hand.
    public static let managedSlices = ["in-library", "novel", "answer-in-library", "unseen", "command-disjoint"]
    public static let tokenization = """
        lowercase, split on anything that is not a letter or digit, a hyphen between two letters or digits \
        joins them, ordinals such as 3rd are spelled out, typos in eval requests are folded toward recipe \
        words one edit away, no stemming; score is the larger of Jaccard without stopwords and Jaccard \
        with them; verbatim means identical token sequences with stopwords kept
        """

    /// - Parameters:
    ///   - known: test ids allowed to be near copies for now. They must still be tagged in-library.
    ///   - tldr: the tldr import (roadmap item 18), checked as part of the library when given.
    ///     The report then names the imported recipes behind each failing gate.
    public static func run(files: [EvalFile], library: [LibraryRecipe], threshold: Double, run: RunInfo,
                           known: KnownFailures = KnownFailures(), tldr: [LibraryRecipe]? = nil) -> ContaminationReport {
        let curated = library
        let library = library + (tldr ?? [])
        let index = LibraryIndex(library)
        var cases: [ContaminationCase] = []
        var near: [ContaminationPair] = []
        var verbatim: [ContaminationPair] = []
        var pairsByCase: [String: [ContaminationPair]] = [:]
        for file in files {
            // Answer cases ask for no command: their question is not a request to compare with recipes.
            for line in file.cases where !line.isAnswer {
                let (item, pairs) = examine(line, file: file, index: index, threshold: threshold)
                cases.append(item)
                near += pairs.filter { $0.score >= threshold }
                verbatim += pairs.filter(\.verbatim)
                if tldr != nil { pairsByCase[item.caseID, default: []] += pairs }
            }
        }
        near.sort { $0.score != $1.score ? $0.score > $1.score : $0.caseID < $1.caseID }
        let measureFailing = cases.filter { $0.slices.contains("measure") }
            .filter { $0.split != "dev" || $0.requestInLibrary || $0.answerInLibrary }.map(\.caseID)
        let testFailing = cases.filter { $0.split == "test" && $0.requestInLibrary }.map(\.caseID)
        let mismatched = cases.filter { !$0.sliceMismatches.isEmpty }
        let gates = [
            GateResult.evaluate(
                name: measureGate,
                rule: "every measure case is a dev case whose request is below \(threshold) with every recipe request "
                    + "and that no recipe command answers", failing: measureFailing, known: KnownFailures()),
            GateResult.evaluate(
                name: testGate, rule: "no test request scores \(threshold) or more with a recipe request",
                failing: testFailing, known: known),
            GateResult.evaluate(
                name: slicesGate, rule: "the tags " + managedSlices.joined(separator: ", ") + " match what this suite computes",
                failing: mismatched.map(\.caseID), known: KnownFailures()),
        ] + addedFileGates(files, threshold: threshold)
        var report = ContaminationReport(
            run: run, threshold: threshold, tokenization: tokenization, stopwords: WordJaccard.stopwords.sorted(),
            recipes: library.count, files: files.map(\.path), cases: cases, verbatim: verbatim, nearPairs: near,
            inLibraryCandidates: cases.filter { $0.split != "test" && $0.requestInLibrary },
            answerInLibrary: cases.filter(\.answerInLibrary), sliceMismatches: mismatched, gates: gates)
        if let tldr {
            let before = Self.run(files: files, library: curated, threshold: threshold, run: run, known: known)
            report.tldr = TldrContamination.attribute(cases: cases, pairsByCase: pairsByCase, tldr: tldr,
                                                      measureFailing: Set(measureFailing), testFailing: Set(testFailing).subtracting(known.ids),
                                                      before: before)
        }
        return report
    }

    /// The gates over every file's ids and over the files roadmap items 8 and
    /// 9 add (``EvalFile/added``): ids are unique across all files; no added
    /// case is held out (split test or the measure slice), since no new case
    /// joins the measure slice; and no added command case's request scores
    /// `threshold` or more with a test or measure request. The last gate
    /// names only the added case, never the held-out request it is close to.
    static func addedFileGates(_ files: [EvalFile], threshold: Double) -> [GateResult] {
        var seen: Set<String> = []
        var repeated: [String] = []
        for line in files.flatMap(\.cases) where !seen.insert(line.id).inserted {
            if !repeated.contains(line.id) { repeated.append(line.id) }
        }
        let added = files.filter(\.added)
        let heldOutIDs = added.flatMap(\.cases).filter(\.isHeldOut).map(\.id)
        let heldOut = files.filter { !$0.added }.flatMap(\.cases).filter { $0.isHeldOut && !$0.isAnswer }.map { RequestTokens($0.request) }
        let close = added.flatMap(\.cases).filter { !$0.isAnswer }.filter { line in
            let tokens = RequestTokens(line.request)
            return heldOut.contains { tokens.score($0) >= threshold }
        }.map(\.id)
        return [
            GateResult.evaluate(name: idsGate, rule: "no case id is used twice, in one file or across files",
                                failing: repeated, known: KnownFailures()),
            GateResult.evaluate(name: addedHeldOutGate, rule: "every case in an added file (" + added.map(\.path).joined(separator: ", ")
                                + ") is a dev case outside the measure slice", failing: heldOutIDs, known: KnownFailures()),
            GateResult.evaluate(name: addedDistanceGate, rule: "every command request in an added file scores below \(threshold) "
                                + "with every test and measure request (word Jaccard, no typo folding)", failing: close,
                                known: KnownFailures()),
        ]
    }

    /// The precomputed request words, commands and base commands of the library.
    struct LibraryIndex {
        let library: [LibraryRecipe]
        let vocabulary: Vocabulary
        let words: [Set<String>]
        let tokenSets: [Set<String>]
        let tokens: [[String]]
        let commands: [String]
        let baseCommands: Set<String>

        init(_ library: [LibraryRecipe]) {
            self.library = library
            vocabulary = Vocabulary(library.map(\.recipe.request))
            tokens = library.map { WordJaccard.tokens($0.recipe.request) }
            tokenSets = tokens.map(Set.init)
            words = tokens.map { Set($0.filter { !WordJaccard.stopwords.contains($0) }) }
            commands = library.map { ContaminationSuite.trimmed($0.recipe.command) }
            baseCommands = library.reduce(into: Set<String>()) { $0.formUnion(BaseCommands.of($1.recipe.command)) }
        }
    }

    /// One case against the whole library: its record, plus every pair at or above the threshold or verbatim.
    static func examine(_ line: EvalRequestLine, file: EvalFile, index: LibraryIndex,
                        threshold: Double) -> (ContaminationCase, [ContaminationPair]) {
        let split = line.split ?? file.defaultSplit
        let folded = index.vocabulary.foldedTokens(line.request)
        let words = Set(folded.filter { !WordJaccard.stopwords.contains($0) })
        let all = Set(folded)
        let tokens = WordJaccard.tokens(line.request)
        func pair(_ i: Int) -> ContaminationPair {
            let jaccard = round3(WordJaccard.similarity(words, index.words[i]))
            let raw = round3(WordJaccard.similarity(all, index.tokenSets[i]))
            return ContaminationPair(
                caseID: line.id, split: split, slices: line.slices ?? [], request: line.request,
                recipeID: index.library[i].id, recipeRequest: index.library[i].recipe.request,
                jaccard: jaccard, rawJaccard: raw, score: max(jaccard, raw),
                verbatim: !tokens.isEmpty && tokens == index.tokens[i])
        }
        var pairs: [ContaminationPair] = []
        var best: ContaminationPair?
        for i in index.library.indices {
            let candidate = pair(i)
            if candidate.score >= threshold || candidate.verbatim { pairs.append(candidate) }
            let better = best.map { current in
                candidate.verbatim != current.verbatim ? candidate.verbatim : candidate.score > current.score
            } ?? true
            if better { best = candidate }
        }

        var answering: [String]?
        if let accept = line.acceptAny {
            let patterns = CasePatterns(acceptAny: accept, rejectAll: line.rejectAll ?? [])
            answering = index.library.indices.filter { patterns.verdict(for: index.library[$0].recipe.command).passed }
                .map { index.library[$0].id }
        }
        let reference = line.reference.map(trimmed).flatMap { $0.isEmpty ? nil : $0 }
        let referenceRecipe = reference.flatMap { ref in index.commands.firstIndex(of: ref).map { index.library[$0].id } }
        let shared = reference.map { BaseCommands.of($0).intersection(index.baseCommands).sorted() }

        let requestNear = best.map { $0.verbatim || $0.score >= threshold } ?? false
        var item = ContaminationCase(
            caseID: line.id, file: file.path, split: split, category: line.category, slices: line.slices ?? [],
            request: line.request, closest: best, answeringRecipes: answering, referenceRecipe: referenceRecipe,
            sharedBaseCommands: shared, expectedSlices: [], sliceMismatches: [], requestInLibrary: requestNear,
            answerInLibrary: !(answering ?? []).isEmpty || referenceRecipe != nil)
        item.expectedSlices = expectedSlices(requestNear: requestNear, item: item, hasPatterns: answering != nil)
        item.sliceMismatches = mismatches(tagged: item.slices, expected: item.expectedSlices,
                                          checkAnswer: answering != nil, checkDisjoint: shared != nil)
        return (item, pairs)
    }

    static func expectedSlices(requestNear: Bool, item: ContaminationCase, hasPatterns: Bool) -> [String] {
        var slices = [requestNear ? "in-library" : "novel"]
        if hasPatterns || item.referenceRecipe != nil {
            if item.answerInLibrary { slices.append("answer-in-library") } else if !requestNear { slices.append("unseen") }
        }
        if let shared = item.sharedBaseCommands, shared.isEmpty { slices.append("command-disjoint") }
        return slices
    }

    static func mismatches(tagged: [String], expected: [String], checkAnswer: Bool, checkDisjoint: Bool) -> [String] {
        var checked = ["in-library", "novel"]
        if checkAnswer { checked += ["answer-in-library", "unseen"] }
        if checkDisjoint { checked.append("command-disjoint") }
        var out: [String] = []
        for slice in checked {
            let has = tagged.contains(slice)
            let wants = expected.contains(slice)
            if wants, !has { out.append("+" + slice) }
            if has, !wants { out.append("-" + slice) }
        }
        return out
    }

    static func trimmed(_ command: String) -> String {
        command.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func round3(_ value: Double) -> Double { (value * 1000).rounded() / 1000 }
}
