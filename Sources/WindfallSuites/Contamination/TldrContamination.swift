import Foundation

/// Which imported tldr recipes (roadmap item 18) make a contamination gate fail.
///
/// Only failures the curated library alone does not have count. Such a new
/// failure comes from an imported recipe that is a near copy of a case's
/// request, answers a case, or uses a base command of a command-disjoint
/// case's reference. Only recipe ids are listed, never eval cases, so the
/// import can drop them without anyone reading a held-out case.
public struct TldrContamination: Codable, Sendable, Equatable {
    /// Imported recipes checked with the library.
    public var recipes: Int
    /// Imported recipe ids behind each failing gate, keyed by gate name, sorted.
    /// A recipe can be listed under more than one gate.
    public var implicated: [String: [String]]
    /// New failures that no imported recipe explains, such as a tag that a
    /// change in typo folding moved. Counted only.
    public var unexplained: Int

    /// Every implicated id, sorted.
    public var implicatedIDs: [String] {
        Set(implicated.values.joined()).sorted()
    }

    /// "tldr import: 3120 recipes included; 41 implicated in failing gates (...); 0 failures unexplained".
    var line: String {
        let parts = implicated.keys.sorted().map { "\($0) \(implicated[$0]?.count ?? 0)" }
        return "tldr import: \(recipes) recipes included; \(implicatedIDs.count) implicated in failing gates"
            + (parts.isEmpty ? "" : " (" + parts.joined(separator: ", ") + ")")
            + "; \(unexplained) failing cases unexplained"
    }

    /// Finds the imported recipes behind every failure that the import adds.
    /// - Parameters:
    ///   - pairsByCase: each case's pairs at or above the threshold, or verbatim.
    ///   - measureFailing: measure ids that fail their gate.
    ///   - testFailing: test ids that fail their gate and are not known failures.
    ///   - before: the same run on the curated library alone. Its failures are not the import's.
    static func attribute(cases: [ContaminationCase], pairsByCase: [String: [ContaminationPair]], tldr: [LibraryRecipe],
                          measureFailing: Set<String>, testFailing: Set<String>,
                          before: ContaminationReport) -> TldrContamination {
        let gateFailing = { (name: String) in Set(before.gates.first { $0.name == name }?.newFailures ?? []) }
        let measureFailing = measureFailing.subtracting(gateFailing(ContaminationSuite.measureGate))
        let testFailing = testFailing.subtracting(gateFailing(ContaminationSuite.testGate))
        let mismatchesBefore = Dictionary(before.cases.map { ($0.caseID, Set($0.sliceMismatches)) },
                                          uniquingKeysWith: { first, _ in first })
        let tldrIDs = Set(tldr.map(\.id))
        let baseCommands = tldr.map { ($0.id, BaseCommands.of($0.recipe.command)) }
        var implicated: [String: Set<String>] = [:]
        var unexplained = 0
        func blame(_ gate: String, _ ids: [String]) {
            if ids.isEmpty { unexplained += 1 } else { implicated[gate, default: []].formUnion(ids) }
        }
        for item in cases {
            let near = (pairsByCase[item.caseID] ?? []).map(\.recipeID).filter(tldrIDs.contains)
            let answers = ((item.answeringRecipes ?? []) + [item.referenceRecipe].compactMap { $0 }).filter(tldrIDs.contains)
            if measureFailing.contains(item.caseID) {
                blame(ContaminationSuite.measureGate, item.split == "dev" ? near + answers : [])
            }
            if testFailing.contains(item.caseID) {
                blame(ContaminationSuite.testGate, near)
            }
            for mismatch in item.sliceMismatches where !(mismatchesBefore[item.caseID]?.contains(mismatch) ?? false) {
                switch mismatch {
                case "+in-library", "-novel":
                    blame(ContaminationSuite.slicesGate, near)
                case "+answer-in-library", "-unseen":
                    blame(ContaminationSuite.slicesGate, answers)
                case "-command-disjoint":
                    let shared = Set(item.sharedBaseCommands ?? [])
                    blame(ContaminationSuite.slicesGate, baseCommands.filter { !$0.1.isDisjoint(with: shared) }.map(\.0))
                default:
                    blame(ContaminationSuite.slicesGate, [])
                }
            }
        }
        return TldrContamination(recipes: tldr.count, implicated: implicated.mapValues { $0.sorted() }, unexplained: unexplained)
    }
}
