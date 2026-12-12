extension RetrievalReport {
    public func summary(verbose: Bool) -> String {
        var lines: [String] = []
        let loo = leaveOneOut
        lines.append("retrieval suite: leave-one-out over \(loo.rows.count) recipes, top \(k) examples")
        if let features { lines.append("  features on: " + features.joined(separator: ", ")) }
        lines.append("  template: \(loo.template.line(k: k))")
        lines.append("  commands: \(loo.command.line(k: k))")
        lines.append("  \(loo.rows.count - loo.template.reachable) recipes have a template no other recipe shares, so they can't be hit")
        lines.append("per category (template recall@1 / @\(k), reachable only):")
        for row in loo.categories {
            lines.append("  \(SuiteFormat.pad(row.category, 10)) \(SuiteFormat.pad(SuiteFormat.percent(row.template.reachableRecallAt1), 6))"
                + " / \(SuiteFormat.pad(SuiteFormat.percent(row.template.reachableRecallAtK), 6))"
                + "  (\(row.template.reachable) of \(row.template.cases) reachable)")
        }
        let confusions = verbose ? loo.confusions : Array(loo.confusions.prefix(10))
        if !confusions.isEmpty {
            lines.append("worst rank-1 confusions (expected commands -> retrieved commands):")
            for confusion in confusions {
                lines.append("  \(confusion.count)x \(SuiteFormat.clip(confusion.expected, 40)) -> \(SuiteFormat.clip(confusion.retrieved, 40))")
            }
        }
        let misses = loo.rows.filter { $0.sameTemplateElsewhere > 0 && $0.templateRank == nil }
        lines.append("reachable template misses at \(k): \(misses.count)")
        for row in verbose ? misses : Array(misses.prefix(8)) {
            lines.append("  \(row.id) \"\(SuiteFormat.clip(row.request, 50))\" wants \(SuiteFormat.clip(row.template, 40)),"
                + " got \(SuiteFormat.clip(row.top.first?.template ?? "nothing", 40))")
        }
        if let paraphrase {
            lines.append("paraphrases (\(paraphrase.file)): \(paraphrase.rows.count) queries")
            lines.append("  exact recipe: \(paraphrase.exact.line(k: k))")
            lines.append("  template:     \(paraphrase.template.line(k: k))")
            lines.append("per category (exact @1 / @\(k), template @1 / @\(k)):")
            for row in paraphrase.categories {
                lines.append("  \(SuiteFormat.pad(row.category, 10)) \(SuiteFormat.percent(row.exact.recallAt1)) / "
                    + "\(SuiteFormat.percent(row.exact.recallAtK)), \(SuiteFormat.percent(row.template.recallAt1)) / "
                    + "\(SuiteFormat.percent(row.template.recallAtK))  (\(row.exact.cases) queries)")
            }
            let missed = paraphrase.rows.filter { $0.templateRank == nil && $0.missing.count < $0.expected.count }
            lines.append("paraphrase misses at \(k) (no expected template retrieved): \(missed.count)")
            for row in verbose ? missed : Array(missed.prefix(8)) {
                lines.append("  \(row.id) \"\(SuiteFormat.clip(row.query, 50))\" got \(SuiteFormat.clip(row.top.first?.command ?? "nothing", 45))")
            }
        }
        if let tldr { lines += tldr.lines }
        for gate in gates { lines.append(gate.summaryLine) }
        return lines.joined(separator: "\n") + "\n"
    }
}
