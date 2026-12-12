import Foundation

extension ContaminationReport {
    public func summary(verbose: Bool) -> String {
        var lines: [String] = []
        let bySplit = Dictionary(grouping: cases, by: \.split).mapValues(\.count).sorted { $0.key < $1.key }
        lines.append("contamination suite: \(cases.count) eval cases ("
            + bySplit.map { "\($0.value) \($0.key)" }.joined(separator: ", ") + ") against \(recipes) recipes")
        lines.append("  by request: word Jaccard, threshold \(threshold) on the larger of both variants, \(stopwords.count) stopwords, typos folded")
        lines.append("  by answer: a recipe command passes the case's own patterns, or equals its reference")
        lines.append("verbatim matches: \(verbatim.count)")
        for pair in verbatim {
            lines.append("  \(pair.caseID) (\(pair.split)) = \(pair.recipeID): \"\(SuiteFormat.clip(pair.request, 70))\"")
        }
        let nearCases = Set(nearPairs.map(\.caseID))
        lines.append("pairs at or above \(threshold): \(nearPairs.count), covering \(nearCases.count) cases")
        for pair in verbose ? nearPairs : Array(nearPairs.prefix(15)) {
            lines.append("  \(String(format: "%.2f", pair.score)) \(pair.caseID) (\(pair.split)): \"\(SuiteFormat.clip(pair.request, 45))\""
                + " ~ \"\(SuiteFormat.clip(pair.recipeRequest, 45))\"")
        }
        if !verbose, nearPairs.count > 15 { lines.append("  ... \(nearPairs.count - 15) more (use --verbose or --json)") }
        lines.append("in-library dev cases: \(inLibraryCandidates.count)")
        let answered = Dictionary(grouping: answerInLibrary) { $0.split == "test" ? "test" : $0.slices.contains("measure") ? "measure" : "dev" }
        lines.append("answer in library: " + ["dev", "measure", "test"].map { "\(answered[$0]?.count ?? 0) \($0)" }.joined(separator: ", "))
        for item in verbose ? answerInLibrary : answerInLibrary.filter({ $0.split == "test" || $0.slices.contains("measure") }) {
            let how = item.referenceRecipe.map { "reference is \($0)" }
                ?? "\(item.answeringRecipes?.count ?? 0) recipes pass, first \(item.answeringRecipes?.first ?? "-")"
            lines.append("  \(item.caseID) (\(item.split)): \(how)")
        }
        for slice in ContaminationSuite.managedSlices {
            let counts = ["dev", "test"].map { split in
                "\(cases.filter { $0.split == split && $0.expectedSlices.contains(slice) }.count) \(split)"
            }
            lines.append("  slice \(slice): " + counts.joined(separator: ", "))
        }
        if !sliceMismatches.isEmpty {
            lines.append("tags that disagree with the computed slices (+ missing, - should go):")
            for item in sliceMismatches {
                lines.append("  \(item.caseID): " + item.sliceMismatches.joined(separator: " "))
            }
        }
        if let tldr { lines.append(tldr.line) }
        lines += gates.map(\.summaryLine)
        return lines.joined(separator: "\n") + "\n"
    }
}
