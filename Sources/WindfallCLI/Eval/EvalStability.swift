import Foundation

/// How one case behaved across the K runs of `--perturb K`.
struct CaseStability: Codable, Sendable, Hashable {
    var id: String
    var passes: Int
    var runs: Int
    /// "stable-pass" (passed every run), "stable-fail" (failed every run) or "flaky".
    var status: String
    /// Distinct final commands across the runs; nil (no command) counts as one.
    var distinctCommands: Int

    static func status(passes: Int, runs: Int) -> String {
        passes == runs ? "stable-pass" : passes == 0 ? "stable-fail" : "flaky"
    }
}

/// Robustness numbers for repeated perturbed runs.
///
/// K runs reduce the within-case noise of one measurement. They do not add
/// cases: the spread across questions belongs to the question set, so these
/// numbers do not make n=96 any more able to rank small changes.
struct StabilityReport: Codable, Sendable {
    static let note = "K runs reduce within-case noise but do not add cases."

    var runs: Int
    var cases: Int
    /// Passes in each run, run 0 first.
    var passCounts: [Int]
    var passAt1Mean: Double
    var passAt1Min: Int
    var passAt1Max: Int
    /// Cases that passed in every run (pass^K).
    var passAllRuns: Int
    /// Cases whose verdict differs between runs.
    var verdictChanged: Int
    /// Cases whose final command differs between runs.
    var commandChanged: Int
    var stablePass: Int
    var stableFail: Int
    var flaky: Int
    var perCase: [CaseStability]
    var note: String

    /// - Parameter runs: one result list per run. Cases are matched by id;
    ///   only ids present in every run count.
    init(runs: [[EvalResult]]) {
        self.runs = runs.count
        let byRun = runs.map { Dictionary($0.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) }
        let ids = (runs.first ?? []).map(\.id).filter { id in byRun.allSatisfy { $0[id] != nil } }
        cases = ids.count
        passCounts = runs.indices.map { run in ids.filter { byRun[run][$0]?.passed ?? false }.count }
        passAt1Mean = passCounts.isEmpty ? 0 : Double(passCounts.reduce(0, +)) / Double(passCounts.count)
        passAt1Min = passCounts.min() ?? 0
        passAt1Max = passCounts.max() ?? 0
        perCase = ids.map { id in
            let results = byRun.compactMap { $0[id] }
            let passes = results.filter(\.passed).count
            let commands = Set(results.map { $0.command ?? "\u{0}none" })
            return CaseStability(
                id: id, passes: passes, runs: results.count,
                status: CaseStability.status(passes: passes, runs: results.count),
                distinctCommands: commands.count
            )
        }
        passAllRuns = perCase.filter { $0.passes == $0.runs }.count
        verdictChanged = perCase.filter { $0.passes > 0 && $0.passes < $0.runs }.count
        commandChanged = perCase.filter { $0.distinctCommands > 1 }.count
        stablePass = perCase.filter { $0.status == "stable-pass" }.count
        stableFail = perCase.filter { $0.status == "stable-fail" }.count
        flaky = perCase.filter { $0.status == "flaky" }.count
        note = Self.note
    }

    func text() -> String {
        let share = { (n: Int) in cases == 0 ? "0%" : String(format: "%.0f%%", Double(n) / Double(cases) * 100) }
        var lines = [
            "stability over \(runs) runs (run 0 is the pinned prompt, the others perturb folder name, listing order and example order):",
            String(format: "  pass@1 mean %.1f/%d, range %d to %d (per run: %@)",
                   passAt1Mean, cases, passAt1Min, passAt1Max, passCounts.map(String.init).joined(separator: ", ")),
            "  pass^\(runs) (passed every run): \(passAllRuns)/\(cases)",
            "  verdict changed: \(verdictChanged)/\(cases) (\(share(verdictChanged))), command changed: \(commandChanged)/\(cases) (\(share(commandChanged)))",
            "  stable-pass \(stablePass), stable-fail \(stableFail), flaky \(flaky)",
        ]
        let flakyCases = perCase.filter { $0.status == "flaky" }
        if !flakyCases.isEmpty {
            lines.append("  flaky: " + flakyCases.map { "\($0.id) \($0.passes)/\($0.runs)" }.joined(separator: ", "))
        }
        lines.append("  note: \(note)")
        return lines.joined(separator: "\n")
    }
}
