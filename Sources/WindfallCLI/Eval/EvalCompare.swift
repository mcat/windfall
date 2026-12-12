import Foundation
import WindfallKit
import WindfallModel

/// A paired, per-case comparison of two run files, for `windfall eval --compare A B`.
///
/// Each case's pass rate is its passes over its K runs (0 or 1 for a single
/// run). When the two files have different K, only the run indices both
/// have are used, so a K=1 run is compared with run 0 of a K=3 baseline and
/// flaky cases do not show up as spurious changes. A case has a lower rate
/// when the candidate passes it less often, and a higher rate when more
/// often; the exact McNemar test runs on those discordant cases, which is
/// the classic test when both sides have one run.
///
/// The gate (exit 3) fails on any of:
/// - a stable-case regression: passed every baseline run, failed every candidate run;
/// - more lower-rate than higher-rate cases with exact McNemar p < 0.05;
/// - baseline cases missing from the candidate, unless `allowSubset`.
///
/// "Needs review" lists the softer drops the gate does not count: a stable
/// pass that now passes at most 1 of K, and a baseline pass that now never
/// passes. There is no percentage-point gate: at n=96 a single lost case
/// moves the score by about 1 point.
struct EvalComparison: Codable, Sendable {
    struct Side: Codable, Sendable {
        var path: String
        var runs: Int
        var cases: Int
        var passAt1Mean: Double
        var gitSHA: String?
        var configSHA256: String?
    }

    /// A case whose pass rate changed, as "passes/runs" on each side.
    struct CaseChange: Codable, Sendable, Hashable {
        var id: String
        var baseline: String
        var candidate: String
    }

    struct CommandChange: Codable, Sendable, Hashable {
        var id: String
        var run: Int
        var baseline: String?
        var candidate: String?
        var baselinePassed: Bool
        var candidatePassed: Bool
    }

    struct Test: Codable, Sendable {
        var better: Int
        var worse: Int
        var pValue: Double
    }

    /// The McNemar part of the gate.
    static let significance = 0.05

    var baseline: Side
    var candidate: Side
    /// Runs per side used for the per-case rates: the indices both files have.
    var runsCompared: Int
    var commonCases: Int
    var onlyInBaseline: [String]
    var onlyInCandidate: [String]
    /// Common ids whose case definition (patterns, request, risk) differs. Empty when a file has no case hashes.
    var caseDefinitionChanged: [String]
    /// Candidate pass rate lower.
    var worse: [CaseChange]
    /// Candidate pass rate higher.
    var better: [CaseChange]
    var mcnemar: Test
    /// Final commands that differ, run by run for the runs both files have.
    var changedCommands: [CommandChange]
    var changedCommandCases: Int
    /// Cases whose run 0 prompt hash differs. Nil when a file has no hashes.
    var promptChangedCases: Int?
    var stableRegressions: [CaseChange]
    var stableImprovements: [CaseChange]
    /// Drops the gate does not count but that deserve a look, see the type.
    var needsReview: [CaseChange]
    var fingerprintDifferences: [String]
    /// Why the gate failed. Empty when it passed.
    var gateFailures: [String]
    var notes: [String]

    var gatePassed: Bool { gateFailures.isEmpty }

    init(baseline a: EvalRunFile, at pathA: String, candidate b: EvalRunFile, at pathB: String, allowSubset: Bool = false) {
        let allA = a.allRuns
        let allB = b.allRuns
        let k = min(allA.count, allB.count)
        let runsA = Array(allA.prefix(k))
        let runsB = Array(allB.prefix(k))
        runsCompared = k
        let stabilityA = StabilityReport(runs: runsA)
        let stabilityB = StabilityReport(runs: runsB)
        let fullA = StabilityReport(runs: allA)
        let fullB = StabilityReport(runs: allB)
        baseline = Side(path: pathA, runs: allA.count, cases: fullA.cases, passAt1Mean: fullA.passAt1Mean,
                        gitSHA: a.fingerprint?.gitSHA, configSHA256: a.fingerprint?.configSHA256)
        candidate = Side(path: pathB, runs: allB.count, cases: fullB.cases, passAt1Mean: fullB.passAt1Mean,
                         gitSHA: b.fingerprint?.gitSHA, configSHA256: b.fingerprint?.configSHA256)

        let caseA = Dictionary(stabilityA.perCase.map { ($0.id, $0) }, uniquingKeysWith: { x, _ in x })
        let caseB = Dictionary(stabilityB.perCase.map { ($0.id, $0) }, uniquingKeysWith: { x, _ in x })
        let common = stabilityA.perCase.map(\.id).filter { caseB[$0] != nil }
        commonCases = common.count
        onlyInBaseline = stabilityA.perCase.map(\.id).filter { caseB[$0] == nil }
        onlyInCandidate = stabilityB.perCase.map(\.id).filter { caseA[$0] == nil }

        let hashA = Dictionary(a.results.compactMap { r in r.caseSHA256.map { (r.id, $0) } }, uniquingKeysWith: { x, _ in x })
        let hashB = Dictionary(b.results.compactMap { r in r.caseSHA256.map { (r.id, $0) } }, uniquingKeysWith: { x, _ in x })
        caseDefinitionChanged = common.filter { id in
            guard let x = hashA[id], let y = hashB[id] else { return false }
            return x != y
        }

        func rate(_ s: CaseStability) -> String { "\(s.passes)/\(s.runs)" }
        var worse: [CaseChange] = []
        var better: [CaseChange] = []
        var regressions: [CaseChange] = []
        var improvements: [CaseChange] = []
        var review: [CaseChange] = []
        for id in common {
            guard let x = caseA[id], let y = caseB[id] else { continue }
            let change = CaseChange(id: id, baseline: rate(x), candidate: rate(y))
            // Compare passes/runs as fractions without rounding.
            let left = y.passes * x.runs
            let right = x.passes * y.runs
            if left < right { worse.append(change) }
            if left > right { better.append(change) }
            let stableRegression = x.status == "stable-pass" && y.status == "stable-fail"
            if stableRegression { regressions.append(change) }
            if x.status == "stable-fail", y.status == "stable-pass" { improvements.append(change) }
            let softDrop = (x.status == "stable-pass" && x.runs > 1 && y.passes <= 1) || (x.passes > 0 && y.passes == 0)
            if softDrop, !stableRegression { review.append(change) }
        }
        self.worse = worse
        self.better = better
        stableRegressions = regressions
        stableImprovements = improvements
        needsReview = review
        mcnemar = Test(better: better.count, worse: worse.count,
                       pValue: McNemar.exactPValue(better: better.count, worse: worse.count))

        var commands: [CommandChange] = []
        for run in 0..<k {
            let x = Dictionary(runsA[run].map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let y = Dictionary(runsB[run].map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for id in common {
                guard let rx = x[id], let ry = y[id], rx.command != ry.command else { continue }
                commands.append(CommandChange(id: id, run: run, baseline: rx.command, candidate: ry.command,
                                              baselinePassed: rx.passed, candidatePassed: ry.passed))
            }
        }
        changedCommands = commands
        changedCommandCases = Set(commands.map(\.id)).count

        let promptA = Dictionary(a.results.compactMap { r in r.promptSHA256.map { (r.id, $0) } }, uniquingKeysWith: { x, _ in x })
        let promptB = Dictionary(b.results.compactMap { r in r.promptSHA256.map { (r.id, $0) } }, uniquingKeysWith: { x, _ in x })
        promptChangedCases = promptA.isEmpty || promptB.isEmpty ? nil : common.filter { promptA[$0] != promptB[$0] }.count

        fingerprintDifferences = Self.differences(a.fingerprint, b.fingerprint)

        var failures: [String] = []
        if !regressions.isEmpty { failures.append("\(regressions.count) stable-case regressions") }
        if worse.count > better.count, mcnemar.pValue < Self.significance {
            failures.append(String(format: "%d lower vs %d higher pass rates, exact McNemar p = %.4f < %.2f",
                                   worse.count, better.count, mcnemar.pValue, Self.significance))
        }
        if !onlyInBaseline.isEmpty, !allowSubset {
            failures.append("\(onlyInBaseline.count) baseline cases are missing from the candidate; pass --allow-subset to accept a partial comparison")
        }
        gateFailures = failures

        var notes = [StabilityReport.note]
        notes += Self.samplingNotes(a, b) + Self.pendingNotes(a, b)
        if allA.count != allB.count {
            notes.append("The files have \(allA.count) and \(allB.count) runs, so only runs 0 to \(k - 1) of each are compared.")
        }
        if k < 2 {
            notes.append("One run per side, so every case counts as stable and the stable-case rule flags every pass to fail. Use --perturb 3 on both sides.")
        }
        if let pa = a.runs?.map(\.perturbation), let pb = b.runs?.map(\.perturbation), Array(pa.prefix(k)) != Array(pb.prefix(k)) {
            notes.append("The two files used different perturbations, so command changes in runs after 0 are expected.")
        }
        notes += Self.graderNotes(a, b, common: common)
        if !caseDefinitionChanged.isEmpty {
            notes.append("\(caseDefinitionChanged.count) cases with the same id have different patterns or text, so their verdicts are not comparable: "
                + caseDefinitionChanged.joined(separator: ", "))
        }
        notes.append("No percentage-point gate at this size. Review each stable-case regression and each needs-review case before merge.")
        self.notes = notes
    }

    /// Warnings for a comparison across decodings. The samples of an
    /// oracle@k run (`--samples`) are never compared: only its greedy run 0
    /// is, which is what checks that its G reproduces a baseline. A side whose
    /// proposals were sampled at random (the config's `sampling`) is compared
    /// as usual, with a warning.
    static func samplingNotes(_ a: EvalRunFile, _ b: EvalRunFile) -> [String] {
        var notes: [String] = []
        for (name, file) in [("baseline", a), ("candidate", b)] {
            guard let samples = file.samples, !samples.isEmpty else { continue }
            notes.append("Warning: the \(name) is an oracle@k run with \(samples.count) sampled proposals per case besides its greedy one. "
                + "Only greedy runs are compared and the samples are left out; windfall eval --oracle-report reads them.")
        }
        let modeA = a.config?.sampling.mode ?? "greedy"
        let modeB = b.config?.sampling.mode ?? "greedy"
        if modeA != modeB {
            notes.append("Warning: the baseline's proposals were decoded \(modeA) and the candidate's \(modeB), "
                + "so changed commands and pass rates measure the decoding as much as the harness.")
        }
        return notes
    }

    /// Warnings for a side written before its execution grading finished
    /// (`EvalRunFile.gradingPending`): its verdicts are the patterns' alone.
    static func pendingNotes(_ a: EvalRunFile, _ b: EvalRunFile) -> [String] {
        [("baseline", a), ("candidate", b)].compactMap { name, file in
            file.gradingPending.map { pending in
                "Warning: the \(name) was written before its execution grading (\(pending.flags)) finished, so its verdicts are the patterns'; "
                    + "windfall eval --regrade with those flags finishes it."
            }
        }
    }

    /// Fingerprint fields that differ, as "name: old -> new".
    static func differences(_ a: EvalFingerprint?, _ b: EvalFingerprint?) -> [String] {
        guard let a, let b else {
            let side = a == nil && b == nil ? "both files" : a == nil ? "baseline" : "candidate"
            return ["fingerprint missing in \(side)"]
        }
        let fields: [(String, String?, String?)] = [
            ("git", a.gitSHA, b.gitSHA),
            ("git dirty", a.gitDirty.map(String.init), b.gitDirty.map(String.init)),
            ("git diff", a.gitDiffSHA256, b.gitDiffSHA256),
            ("untracked sources", a.untrackedSourcesSHA256, b.untrackedSourcesSHA256),
            ("os build", a.osBuild, b.osBuild),
            ("model", a.modelVariant, b.modelVariant),
            ("context size", a.contextSize.map(String.init), b.contextSize.map(String.init)),
            ("build", a.buildConfiguration, b.buildConfiguration),
            ("executable", a.executableSHA256, b.executableSHA256),
            ("eval file", a.evalFileSHA256, b.evalFileSHA256),
            ("cases", a.casesSHA256, b.casesSHA256),
            ("recipes", a.recipeLibrarySHA256, b.recipeLibrarySHA256),
            ("tldr recipes", a.tldrLibrarySHA256, b.tldrLibrarySHA256),
            ("config", a.configSHA256, b.configSHA256),
            ("templates", a.promptTemplatesSHA256, b.promptTemplatesSHA256),
            ("output templates", a.outputTemplatesSHA256, b.outputTemplatesSHA256),
            ("eval files", a.evalFiles.map { $0.map { "\($0.path) \($0.sha256?.prefix(12) ?? "-")" }.joined(separator: ", ") },
             b.evalFiles.map { $0.map { "\($0.path) \($0.sha256?.prefix(12) ?? "-")" }.joined(separator: ", ") }),
            ("schema", a.responseSchemaSHA256, b.responseSchemaSHA256),
            ("generator", a.generator, b.generator),
            ("remote", a.remote, b.remote),
            ("local model", a.localModel.map { "\($0.variant) \($0.manifestSHA256.prefix(12))" },
             b.localModel.map { "\($0.variant) \($0.manifestSHA256.prefix(12))" }),
            ("emulation", a.localModel.map { "\($0.emulate) \($0.contextSize)" }, b.localModel.map { "\($0.emulate) \($0.contextSize)" }),
            ("reasoning", a.localModel?.reasoning, b.localModel?.reasoning),
            ("chat template", a.localModel?.templateProbeSHA256, b.localModel?.templateProbeSHA256),
            ("stand-in runtime", a.localModel?.runtime, b.localModel?.runtime),
            ("sampling", EvalFingerprint.describe(a.sampling), EvalFingerprint.describe(b.sampling)),
            ("samples", a.samples?.summary, b.samples?.summary),
            ("session retry", a.sessionRetry.map(String.init), b.sessionRetry.map(String.init)),
            ("missing tools", a.missingTools.map { $0.joined(separator: " ") }, b.missingTools.map { $0.joined(separator: " ") }),
            ("tools", a.toolsSHA256, b.toolsSHA256),
            ("PATH", EvalFingerprint.pathDigest(a.path), EvalFingerprint.pathDigest(b.path)),
            ("TZ", a.timeZone, b.timeZone),
            ("locale", a.locale, b.locale),
        ]
        func short(_ value: String?) -> String {
            guard let value else { return "-" }
            if value.hasPrefix("sha256:"), value.count == 71 { return "sha256:" + value.dropFirst(7).prefix(12) }
            return value.count == 64 ? String(value.prefix(12)) : value
        }
        return fields.filter { $0.1 != $0.2 }.map { "\($0.0): \(short($0.1)) -> \(short($0.2))" }
    }

    func text() -> String {
        func side(_ s: Side) -> String {
            String(format: "K=%d, pass@1 %.1f/%d", s.runs, s.passAt1Mean, s.cases)
                + ", git \(s.gitSHA.map { String($0.prefix(7)) } ?? "-"), config \(s.configSHA256.map { String($0.prefix(12)) } ?? "-")"
        }
        func list(_ changes: [CaseChange]) -> String {
            changes.map { "\($0.id) \($0.baseline) -> \($0.candidate)" }.joined(separator: ", ")
        }
        var lines = [
            "compare",
            "  baseline:  \(baseline.path) (\(side(baseline)))",
            "  candidate: \(candidate.path) (\(side(candidate)))",
            "  fingerprint differences: " + (fingerprintDifferences.isEmpty ? "none" : fingerprintDifferences.joined(separator: "; ")),
            "common cases: \(commonCases) (only in baseline \(onlyInBaseline.count), only in candidate \(onlyInCandidate.count))",
        ]
        if let promptChangedCases { lines.append("prompt changed in run 0: \(promptChangedCases)/\(commonCases) cases") }
        if baseline.runs != candidate.runs { lines.append("runs compared per side: \(runsCompared)") }
        lines.append("lower pass rate, \(worse.count)" + (worse.isEmpty ? "" : ": " + list(worse)))
        lines.append("higher pass rate, \(better.count)" + (better.isEmpty ? "" : ": " + list(better)))
        lines.append(String(format: "exact McNemar on discordant cases: %d higher, %d lower, two-sided p = %.4f",
                            mcnemar.better, mcnemar.worse, mcnemar.pValue))
        let perRun = Dictionary(grouping: changedCommands, by: \.run).sorted { $0.key < $1.key }
            .map { "run \($0.key): \($0.value.count)" }.joined(separator: ", ")
        lines.append("changed commands: \(changedCommandCases)/\(commonCases) cases" + (perRun.isEmpty ? "" : " (\(perRun))"))
        for change in changedCommands where change.run == 0 {
            let verdicts = "\(change.baselinePassed ? "pass" : "fail") -> \(change.candidatePassed ? "pass" : "fail")"
            // Both commands come from a model: shown with their control characters visible.
            let before = change.baseline.map { TerminalText.visible($0) } ?? "(none)"
            let after = change.candidate.map { TerminalText.visible($0) } ?? "(none)"
            lines.append("  \(change.id) [\(verdicts)]: \(before)  ->  \(after)")
        }
        lines.append("stable-case regressions (passed every baseline run, failed every candidate run): \(stableRegressions.count)"
            + (stableRegressions.isEmpty ? "" : ": " + list(stableRegressions)))
        lines.append("stable-case improvements: \(stableImprovements.count)" + (stableImprovements.isEmpty ? "" : ": " + list(stableImprovements)))
        lines.append("needs review (stable pass now at most 1 run, or a pass now never): \(needsReview.count)"
            + (needsReview.isEmpty ? "" : ": " + list(needsReview)))
        lines.append("gate: " + (gatePassed ? "passed" : "FAILED, " + gateFailures.joined(separator: "; ")))
        lines.append("notes:")
        lines += notes.map { "  - " + $0 }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Runs `--compare`. Exits 1 when the files share no case and 3 when the gate fails.
    /// - Parameter slice: compare only the results tagged with this slice, as `--slice` does for a run.
    static func run(baseline: String, candidate: String, json: Bool, allowSubset: Bool = false, slice: String? = nil) -> Int32 {
        var comparison: EvalComparison
        do {
            var a = try EvalRunFile.load(URL(fileURLWithPath: baseline))
            var b = try EvalRunFile.load(URL(fileURLWithPath: candidate))
            if let slice {
                a = a.keeping(slice: slice)
                b = b.keeping(slice: slice)
            }
            comparison = EvalComparison(baseline: a, at: baseline, candidate: b, at: candidate, allowSubset: allowSubset)
            if let slice { comparison.notes.insert("Only cases in slice \(slice) are compared.", at: 0) }
            for note in samplingNotes(a, b) + pendingNotes(a, b) { Output.err("windfall: " + note.replacingOccurrences(of: "Warning: ", with: "warning: ") + "\n") }
        } catch {
            Output.err("windfall: \(error.localizedDescription)\n")
            return 1
        }
        guard comparison.commonCases > 0 else {
            Output.err("windfall: the two run files have no case in common (\(comparison.onlyInBaseline.count) only in the baseline, "
                + "\(comparison.onlyInCandidate.count) only in the candidate)\n")
            return 1
        }
        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            guard let data = try? encoder.encode(comparison) else { return 1 }
            Output.out(String(decoding: data, as: UTF8.self) + "\n")
        } else {
            Output.out(comparison.text())
        }
        return comparison.gatePassed ? 0 : 3
    }
}
