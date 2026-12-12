import Foundation

extension EvalComparison {
    /// Notes for `--compare` when the two files were not graded the same way.
    ///
    /// A file's verdicts come from execution only when it ran with
    /// `--grader exec` (or was regraded so); with `both` or no grader they
    /// come from the patterns. Pass rates from different graders, or from
    /// execution with other references or another sandbox, do not compare.
    static func graderNotes(_ a: EvalRunFile, _ b: EvalRunFile, common: [String]) -> [String] {
        func decider(_ file: EvalRunFile) -> String { file.grading?.grader == .exec ? "exec" : "regex" }
        var notes: [String] = []
        let (left, right) = (decider(a), decider(b))
        if left != right {
            notes.append("The baseline's verdicts come from the \(left) grader and the candidate's from the \(right) grader,"
                         + " so their pass rates are not comparable. Regrade the \(left == "regex" ? "baseline" : "candidate")"
                         + " with --regrade RUNFILE --grader exec first.")
            return notes
        }
        guard left == "exec", let x = a.grading, let y = b.grading else { return notes }
        if x.version != y.version || x.runner != y.runner {
            notes.append("The exec grader ran with another grader version or sandbox runner on each side, so execution verdicts may differ for that reason alone.")
        }
        if let note = vmNote(a, b, common: common) { notes.append(note) }
        let hashA = Dictionary(a.results.compactMap { r in r.exec?.gradingSHA256.map { (r.id, $0) } }, uniquingKeysWith: { x, _ in x })
        let hashB = Dictionary(b.results.compactMap { r in r.exec?.gradingSHA256.map { (r.id, $0) } }, uniquingKeysWith: { x, _ in x })
        let changed = common.filter { id in
            guard let p = hashA[id], let q = hashB[id] else { return false }
            return p != q
        }
        if !changed.isEmpty {
            notes.append("Grading fields (references, mode, fixtures) differ between the two sides in \(changed.count) of the common cases,"
                         + " so their execution verdicts are not comparable: " + changed.joined(separator: ", "))
        }
        return notes
    }

    /// A note when the VM tier ran on one side only, or on another base VM,
    /// scripts or Tart: the VM cases' execution verdicts then come from the
    /// VM on one side and from the patterns (or another VM) on the other.
    static func vmNote(_ a: EvalRunFile, _ b: EvalRunFile, common: [String]) -> String? {
        let (left, right) = (a.grading?.vm, b.grading?.vm)
        let cases = common.filter { id in vmCases(a).contains(id) || vmCases(b).contains(id) }
        let named = cases.isEmpty ? "" : ": " + cases.joined(separator: ", ")
        switch (left, right) {
        case (nil, nil):
            return nil
        case (.some, nil), (nil, .some):
            let side = left == nil ? "candidate" : "baseline"
            return "Only the \(side) ran the VM tier (--vm), so the execution verdicts of the \(cases.count) VM cases come from the VM on"
                + " one side and from the patterns on the other, and do not compare\(named). Regrade both with --vm, or both without."
        case let (.some(x), .some(y)):
            guard x.fingerprint != y.fingerprint else { return nil }
            return "The VM tier ran with another base VM, scripts, Tart or limits on each side, so the execution verdicts of the"
                + " \(cases.count) VM cases may differ for that reason alone\(named)."
        }
    }

    /// The cases a file judged in the VM, or would have with `--vm`.
    static func vmCases(_ file: EvalRunFile) -> Set<String> {
        Set(file.allRuns.flatMap { $0 }.filter { result in
            guard let exec = result.exec else { return false }
            return exec.tier == EvalCase.vmTier || exec.category == .vmOnly || exec.category == .vmUnsupported
        }.map(\.id))
    }
}
