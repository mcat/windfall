import Foundation
import WindfallKit
import WindfallRecall
import WindfallRisk

/// Result of `windfall suite tldr`: the stored tldr import checked, or a
/// candidates file filtered into one.
public struct TldrReport: SuiteReport {
    public var run: RunInfo
    /// "check" for the stored import, "filter" for a candidates file.
    public var mode: String
    /// The import folder checked or written.
    public var folder: String
    public var linter: String
    /// Records checked, or records that passed every filter.
    public var recipes: Int
    /// Records by risk level and by pages folder.
    public var risk: [String: Int]
    public var platforms: [String: Int]
    /// Filter mode only: what each step did.
    public var filter: TldrFilterResult?
    /// Files written by `--write`.
    public var written: [String]?
    public var gates: [GateResult]
}

/// The checks behind `windfall suite tldr`.
public enum TldrSuite {
    public static let lintGate = "tldr-lint-clean"
    public static let riskGate = "tldr-risk-labels"
    public static let provenanceGate = "tldr-provenance"
    public static let curatedGate = "tldr-not-curated"
    public static let contaminationGate = "tldr-contamination"
    public static let linterDescription = "zsh -n, PATH lookup on " + TldrImport.systemPath.joined(separator: ", ")
        + " (git subcommands included), BSD rules and the flag table (flagTable on)"

    /// Checks stored records: each must lint clean with the import's linter, carry
    /// the classifier's risk level, name its page and line, not repeat a curated
    /// recipe, and make no contamination gate fail. Failing ids are record
    /// sources (`page:line`), never eval cases.
    public static func check(_ records: [TldrLibrary.Record], curated: [LibraryRecipe], files: [EvalFile],
                             known: KnownFailures, threshold: Double,
                             linter: any CommandValidating = TldrImport.linter(),
                             classifier: any RiskClassifying = RiskClassifier(),
                             gitCommands: Set<String>? = GitCommands.installed) async -> [GateResult] {
        let issues = await TldrImport.lint(records.map { ($0.source, $0.command) }, linter: linter, gitCommands: gitCommands)
        let lintFailing = zip(records, issues).filter { TldrImport.lintStep($0.1) != nil }.map(\.0.source)
        let riskFailing = records.filter { record in
            let level = classifier.assess(record.command).level
            return level != record.risk || level == .destructive
        }.map(\.source)
        var seen = Set<String>()
        let provenanceFailing = records.filter { record in
            let folder = record.page.split(separator: "/").first.map(String.init) ?? ""
            return record.origin != TldrLibrary.originName || !["osx", "common"].contains(folder)
                || !record.page.hasSuffix(".md") || record.line < 1 || !seen.insert(record.recipe.dedupeKey).inserted
        }.map(\.source)
        let curatedKeys = Set(curated.map(\.recipe.dedupeKey))
        let curatedFailing = records.filter { curatedKeys.contains($0.recipe.dedupeKey) }.map(\.source)

        let kept = records.filter { !curatedKeys.contains($0.recipe.dedupeKey) }
        let tier = TldrImport.tier(kept)
        let report = ContaminationSuite.run(files: files, library: curated, threshold: threshold,
                                            run: RunInfo(suite: "contamination", inputs: []), known: known, tldr: tier)
        let sourceByID = Dictionary(zip(tier.map(\.id), kept.map(\.source)), uniquingKeysWith: { first, _ in first })
        var contaminationFailing = (report.tldr?.implicatedIDs ?? []).map { sourceByID[$0] ?? $0 }
        if let unexplained = report.tldr?.unexplained, unexplained > 0 {
            contaminationFailing.append("unexplained failing cases: \(unexplained)")
        }

        let none = KnownFailures()
        return [
            GateResult.evaluate(name: lintGate, rule: "no imported recipe fails a lint check: " + linterDescription
                                    + "; placeholder warnings count", failing: lintFailing, known: none),
            GateResult.evaluate(name: riskGate, rule: "every imported recipe has the risk classifier's level, and none is destructive",
                                failing: riskFailing, known: none),
            GateResult.evaluate(name: provenanceGate, rule: "every imported recipe has origin tldr, an osx or common page, "
                                    + "a line, and no repeat", failing: provenanceFailing, known: none),
            GateResult.evaluate(name: curatedGate, rule: "no imported recipe repeats a curated recipe",
                                failing: curatedFailing, known: none),
            GateResult.evaluate(name: contaminationGate, rule: "with the import included, no contamination gate fails "
                                    + "because of an imported recipe, and every failure is explained", failing: contaminationFailing,
                                known: none),
        ]
    }

    /// The gate a filter run must pass before `--write` saves anything.
    static func filterGate(_ result: TldrFilterResult) -> GateResult {
        var failing: [String] = []
        if !result.contaminationGatesPass { failing.append("contamination gates fail with the kept records included") }
        if result.unexplained > 0 { failing.append("unexplained failing cases: \(result.unexplained)") }
        return GateResult.evaluate(name: contaminationGate, rule: "after the filters, every contamination gate passes "
                                       + "with the kept records included", failing: failing, known: KnownFailures())
    }

    /// The pages folders an import reads, each written to its own file.
    public static let platforms = ["common", "osx"]

    /// Writes `records` as `common.json` and `osx.json`, one record per line with
    /// sorted keys, an empty array when a folder has none. Refuses a folder that
    /// holds other `*.json` files, and records from any other pages folder.
    /// - Returns: the paths written.
    public static func write(_ records: [TldrLibrary.Record], to folder: URL) throws -> [URL] {
        let groups = Dictionary(grouping: records) { String($0.page.split(separator: "/").first ?? "") }
        if let other = groups.keys.first(where: { !platforms.contains($0) }) {
            throw SuiteError("a record comes from pages folder \"\(other)\"; only \(platforms.joined(separator: " and ")) are imported")
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stray = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasSuffix(".json") && !platforms.map { "\($0).json" }.contains($0) }
        guard stray.isEmpty else {
            throw SuiteError("\(folder.path) holds other recipe files (\(stray.sorted().joined(separator: ", "))); remove them first")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var written: [URL] = []
        for name in platforms {
            let lines = try (groups[name] ?? []).map { String(decoding: try encoder.encode($0), as: UTF8.self) }
            let text = lines.isEmpty ? "[]\n" : "[\n" + lines.joined(separator: ",\n") + "\n]\n"
            let url = folder.appendingPathComponent("\(name).json")
            try Data(text.utf8).write(to: url)
            written.append(url)
        }
        return written
    }
}

extension TldrReport {
    public func summary(verbose: Bool) -> String {
        var lines: [String] = []
        if let filter {
            lines.append("tldr suite: \(filter.candidates) candidates through the import filters (roadmap item 18)")
            lines.append("  linter: \(linter)")
            lines.append("  \(SuiteFormat.pad("step", 14)) \(SuiteFormat.pad("left", 7)) \(SuiteFormat.pad("dropped", 8)) rule")
            for step in filter.steps {
                lines.append("  \(SuiteFormat.pad(step.step, 14)) \(SuiteFormat.pad(String(step.survivors), 7)) "
                    + "\(SuiteFormat.pad(String(step.dropped), 8)) \(step.rule)")
            }
            let byStep = Dictionary(grouping: filter.drops, by: \.step)
            for step in TldrImport.Step.allCases.map(\.rawValue) {
                guard let drops = byStep[step], !drops.isEmpty else { continue }
                lines.append("dropped at \(step)" + (verbose || drops.count <= 10 ? ":" : " (first 10, --verbose for all):"))
                for drop in verbose ? drops : Array(drops.prefix(10)) {
                    lines.append("  \(drop.source) \(SuiteFormat.clip(drop.command, 60))")
                    lines.append("      \(SuiteFormat.clip(drop.message, 100))")
                }
            }
            let gates = filter.contaminationDrops.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }
            lines.append("contamination: dropped \(filter.contaminationDrops.values.reduce(0, +)) in \(filter.contaminationRounds) rounds"
                + (gates.isEmpty ? "" : " (" + gates.joined(separator: ", ") + ")")
                + "; \(filter.unexplained) failing cases unexplained")
        } else {
            lines.append("tldr suite: the stored tldr import (roadmap item 18) in \(folder)")
            lines.append("  linter: \(linter)")
        }
        let platforms = self.platforms.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        let risk = self.risk.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        lines.append("\(mode == "filter" ? "kept" : "recipes"): \(recipes) (\(platforms)); risk: \(risk)")
        if let written { lines.append("wrote " + written.joined(separator: ", ")) }
        lines += gates.map(\.summaryLine)
        return lines.joined(separator: "\n") + "\n"
    }
}
