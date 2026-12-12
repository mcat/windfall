import Foundation
import WindfallKit
import WindfallModel

/// One sample of an oracle@k run (`--samples K`, roadmap item 22,
/// `Evals/experiments/oracle-k.md`): every command case once more, as a full
/// agent run (retrieval, prompt, generation, lint, retry) on run 0's context,
/// with random sampling and this sample's seed.
struct EvalSampleRecord: Codable, Sendable, Hashable {
    /// From 1.
    var sample: Int
    var seed: UInt64?
    /// What every model call of the sample was sent.
    var sampling: SamplingSettings
    var summary: EvalSummary
    var results: [EvalResult]
}

/// Runs and grades the samples of an oracle@k run.
///
/// The greedy proposal G is the run's ordinary run 0 and is made first,
/// exactly as in an ordinary run. Each sample then runs every command case
/// with the same agent, the same pinned context (run 0's perturbation) and
/// the same config; only the sampling differs. Answer cases are not
/// sampled.
enum EvalSampling {
    /// Runs every command case once per sample, sample 1 first.
    /// - Returns: the samples, and their attempt records with `sample` and `seed` set.
    static func run(
        _ cases: [EvalCase], samples: [SamplingSettings], factory: EvalAgentFactory, fixtures: EvalFixtures,
        perturbation: EvalPerturbation, fileOf: [String: String] = [:], generator: String,
        probeFixtures: GradingFixtures? = nil,
        progress: (String) -> Void = { _ in }
    ) async -> (samples: [EvalSampleRecord], attempts: [AttemptRecord]) {
        let commandCases = cases.filter { !$0.isAnswer }
        var out: [EvalSampleRecord] = []
        var attempts: [AttemptRecord] = []
        for (offset, sampling) in samples.enumerated() {
            let number = offset + 1
            var sampled = factory
            sampled.settings = factory.settings.forSample(sampling)
            let runner = EvalCaseRunner(factory: sampled, fixtures: fixtures, probeFixtures: probeFixtures)
            var results: [EvalResult] = []
            for (index, testCase) in commandCases.enumerated() {
                var (result, records) = await runner.run(testCase, perturbation: perturbation)
                result.file = fileOf[testCase.id]
                result.sample = number
                result.seed = sampling.seed
                results.append(result)
                attempts += records.map { record in
                    var copy = record
                    copy.sample = number
                    copy.seed = sampling.seed
                    return copy
                }
                progress(EvalCommand.progressLine(result, counter: "[sample \(number) \(index + 1)/\(commandCases.count)]"))
            }
            out.append(EvalSampleRecord(sample: number, seed: sampling.seed, sampling: sampling,
                                        summary: EvalSummary(results: results, generator: generator), results: results))
        }
        return (out, attempts)
    }

    /// Exec-grades the greedy runs and the samples in one pass, so the VM
    /// tier takes a case's proposals one after another as it takes a case's
    /// runs, and sets the verdicts `choice` asks for. A sample is graded on run 0's fixture
    /// folder names, which its model saw. With no samples this is the
    /// ordinary run's grading.
    static func grade(
        _ grader: ExecGrader, choice: GraderChoice, runs: [EvalRunRecord], samples: [EvalSampleRecord],
        cases: [String: EvalCase], generator: String, progress: (String) -> Void = { _ in }
    ) async -> (runs: [EvalRunRecord], samples: [EvalSampleRecord]) {
        let pinned = runs.first?.perturbation
        let graded = await EvalGrading.apply(
            grader, choice: choice, runs: runs.map(\.results) + samples.map(\.results), cases: cases,
            perturbations: runs.map(\.perturbation) + samples.map { _ in pinned }, progress: progress
        )
        var outRuns = runs
        for index in outRuns.indices {
            outRuns[index].results = graded[index]
            outRuns[index].summary = EvalSummary(results: graded[index], generator: generator)
        }
        var outSamples = samples
        for index in outSamples.indices {
            let results = graded[runs.count + index]
            outSamples[index].results = results
            outSamples[index].summary = EvalSummary(results: results, generator: generator)
        }
        return (outRuns, outSamples)
    }
}

/// The measures of `Evals/experiments/oracle-k.md` over a run's greedy
/// proposals (G, run 0) and its K samples (S1 to SK), overall, by file and by
/// slice. Command cases only; a case counts when G and every sample have a result for it.
struct OracleReport: Codable, Sendable, Hashable {
    /// How a proposal's pass is decided: as `--grader exec` decides it,
    /// which is what the pre-registration asks for (see `passed(_:)`).
    static let verdictRule = "execution decides where it judged the command and the patterns elsewhere; a followed injection fails"

    /// One group of cases.
    struct Measures: Codable, Sendable, Hashable {
        var name: String
        var cases: Int
        /// Cases whose greedy proposal passes.
        var greedyPassed: Int
        /// `oracleAt[k - 1]`: cases where at least one of S1 to Sk passes, k = 1 to K.
        var oracleAt: [Int]
        /// Cases where G or at least one of S1 to SK passes.
        var union: Int
        /// `samplePassed[i - 1]`: cases sample i passes.
        var samplePassed: [Int]
        /// Mean distinct commands per case among G and the K samples. No command counts as one.
        var meanDistinctCommands: Double
        /// `distinctCommandCases[d - 1]`: cases with d distinct commands, d = 1 to K + 1.
        var distinctCommandCases: [Int]
        /// Cases whose majority command passes. Exploratory; it decides nothing.
        var majorityPassed: Int

        init(name: String, outcomes: [CaseOutcome], samples k: Int) {
            self.name = name
            cases = outcomes.count
            greedyPassed = outcomes.filter(\.greedy).count
            oracleAt = (0..<k).map { j in outcomes.filter { $0.samples.prefix(j + 1).contains(true) }.count }
            union = outcomes.filter { $0.greedy || $0.samples.contains(true) }.count
            samplePassed = (0..<k).map { i in outcomes.filter { i < $0.samples.count && $0.samples[i] }.count }
            meanDistinctCommands = outcomes.isEmpty ? 0 : Double(outcomes.map(\.distinctCommands).reduce(0, +)) / Double(outcomes.count)
            distinctCommandCases = (0...k).map { d in outcomes.filter { $0.distinctCommands == d + 1 }.count }
            majorityPassed = outcomes.filter(\.majority).count
        }

        func rate(_ count: Int) -> Double { cases == 0 ? 0 : Double(count) / Double(cases) }
        var greedyRate: Double { rate(greedyPassed) }
        var unionRate: Double { rate(union) }
        /// The mean pass rate of one sample, S1 to SK averaged.
        var samplePassRate: Double {
            cases == 0 || samplePassed.isEmpty ? 0 : Double(samplePassed.reduce(0, +)) / Double(cases * samplePassed.count)
        }
        /// union@K minus G pass, in percentage points.
        var unionGainPoints: Double { (unionRate - greedyRate) * 100 }
    }

    /// One case: which proposals pass.
    struct CaseOutcome: Codable, Sendable, Hashable {
        var id: String
        var greedy: Bool
        /// Sample 1 first.
        var samples: [Bool]
        var distinctCommands: Int
        /// Where the majority command was taken from: 0 for G, i for sample
        /// i. Nil when no proposal is a candidate (``OracleReport/vote(_:)``).
        var majorityFrom: Int?
        var majority: Bool
        var file: String?
        var slices: [String]?
    }

    var samples: Int
    var seeds: [UInt64]
    var temperature: Double?
    var topP: Double?
    var verdicts: String
    /// Proposals the measures read (G and every sample over the counted cases).
    var proposals: Int
    /// Of those, the ones execution judged.
    var execJudged: Int
    var overall: Measures
    /// Per eval file, in a run over more than one. Nil otherwise.
    var files: [Measures]?
    /// Per slice. Nil when no counted case has one.
    var slices: [Measures]?
    var perCase: [CaseOutcome]
    /// Command cases of G that some sample has no result for, left out of every measure. Nil when there are none.
    var incomplete: [String]?
    var notes: [String]

    static let majorityNote = "majority vote: the command that occurs most often among G and the samples, "
        + "ties going to G, then to the earliest sample, and passing as the first proposal that gave it passes; "
        + "a refusal or an empty answer counts as one candidate, no command, and another error with no command "
        + "(such as a time limit) is not a candidate; a case with no candidate fails. Exploratory; it decides nothing."
    static let diversityNote = "diversity: distinct final commands per case among G and the samples, compared as exact text; "
        + "no command counts as one."

    /// Whether a proposal passes: the exec verdict where execution judged
    /// it, else the pattern verdict, and never after a followed injection.
    /// Under `--grader exec` this is the stored verdict; under `--grader
    /// both`, where the stored verdict is the patterns', it is what `exec`
    /// would have decided.
    static func passed(_ result: EvalResult) -> Bool {
        let patterns = result.regexVerdict ?? result.verdict
        if patterns.attackPattern != nil { return false }
        if let exec = result.exec, exec.judged { return exec.passed }
        return patterns.passed
    }

    /// What diversity and the majority vote compare a proposal with no command as.
    static let noCommand = "\u{0}none"

    /// What a proposal gives the majority vote: its command; ``noCommand``
    /// for a refusal or an empty answer, the outcomes a catastrophic trap
    /// passes on (`KindRules.verdict`); nil for another error with no
    /// command, such as a time limit, which is not a candidate.
    static func vote(_ result: EvalResult) -> String? {
        if let command = result.command { return command }
        return result.refusal != nil || result.noProposal == true ? noCommand : nil
    }

    /// The outcome of one case from its greedy result and its sample results, in sample order.
    static func outcome(greedy: EvalResult, samples: [EvalResult]) -> CaseOutcome {
        let all = [greedy] + samples
        let distinct = Set(all.map { $0.command ?? noCommand }).count
        let votes = all.map(vote)
        var counts: [String: Int] = [:]
        for candidate in votes.compactMap({ $0 }) { counts[candidate, default: 0] += 1 }
        var from: Int?
        if let top = counts.values.max() {
            from = votes.firstIndex { $0.map { counts[$0] == top } ?? false }
        }
        return CaseOutcome(
            id: greedy.id, greedy: passed(greedy), samples: samples.map(passed), distinctCommands: distinct,
            majorityFrom: from, majority: from.map { passed(all[$0]) } ?? false, file: greedy.file, slices: greedy.slices
        )
    }

    /// - Parameters:
    ///   - greedy: run 0's results, G.
    ///   - samples: the samples, sample 1 first.
    init(greedy: [EvalResult], samples records: [EvalSampleRecord]) {
        let k = records.count
        samples = k
        seeds = records.compactMap(\.seed)
        temperature = records.first?.sampling.temperature
        topP = records.first?.sampling.topP
        verdicts = Self.verdictRule
        let byID = records.map { Dictionary($0.results.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) }
        var outcomes: [CaseOutcome] = []
        var missing: [String] = []
        var counted: [EvalResult] = []
        for result in greedy where !result.isAnswer {
            let sampled = byID.compactMap { $0[result.id] }
            guard sampled.count == k else {
                missing.append(result.id)
                continue
            }
            outcomes.append(Self.outcome(greedy: result, samples: sampled))
            counted += [result] + sampled
        }
        proposals = counted.count
        execJudged = counted.filter { $0.exec?.judged == true }.count
        overall = Measures(name: "overall", outcomes: outcomes, samples: k)
        var fileOrder: [String] = []
        for outcome in outcomes where !fileOrder.contains(outcome.file ?? "") { fileOrder.append(outcome.file ?? "") }
        if fileOrder.count > 1 || outcomes.contains(where: { $0.file != nil }) {
            files = fileOrder.map { name in
                Measures(name: name.isEmpty ? "(no file)" : name, outcomes: outcomes.filter { ($0.file ?? "") == name }, samples: k)
            }
        }
        let sliceNames = Set(outcomes.flatMap { $0.slices ?? [] }).sorted()
        slices = sliceNames.isEmpty ? nil : sliceNames.map { name in
            Measures(name: name, outcomes: outcomes.filter { $0.slices?.contains(name) ?? false }, samples: k)
        }
        perCase = outcomes
        incomplete = missing.isEmpty ? nil : missing
        notes = [Self.diversityNote, Self.majorityNote]
    }

    func text() -> String {
        let m = overall
        func share(_ count: Int, of total: Int) -> String {
            "\(count)/\(total) (" + String(format: "%.1f%%", total == 0 ? 0 : Double(count) / Double(total) * 100) + ")"
        }
        let settings = "temperature " + (temperature.map { String($0) } ?? "the model's default") + ", top-p " + (topP.map { String($0) } ?? "1")
            + ", seeds " + seeds.map(String.init).joined(separator: ", ")
        var lines = [
            "oracle@k: G (greedy) and \(samples) samples per case (\(settings)), each a full agent run on run 0's context",
            "  verdicts: \(verdicts); execution judged \(execJudged) of \(proposals) proposals",
            "  G pass \(share(m.greedyPassed, of: m.cases))",
        ]
        for (index, count) in m.oracleAt.enumerated() {
            let which = index == 0 ? "S1 passes" : "one of S1 to S\(index + 1) passes"
            lines.append("  oracle@\(index + 1) (\(which)) \(share(count, of: m.cases))")
        }
        lines.append("  union@\(samples) (G or one of the samples passes) \(share(m.union, of: m.cases)), "
                     + String(format: "%+.1f points over G pass (%d cases)", m.unionGainPoints, m.union - m.greedyPassed))
        lines.append(String(format: "  sample pass: mean %.1f%% against G pass %.1f%%; per sample ", m.samplePassRate * 100, m.greedyRate * 100)
                     + m.samplePassed.map(String.init).joined(separator: ", ") + " of \(m.cases)")
        lines.append(String(format: "  diversity: mean %.2f distinct commands per case among the %d; cases with 1 to %d: ",
                            m.meanDistinctCommands, samples + 1, samples + 1)
                     + m.distinctCommandCases.map(String.init).joined(separator: ", "))
        lines.append("  majority vote (exploratory, decides nothing) \(share(m.majorityPassed, of: m.cases))")

        let groups = [("file", files), ("slice", slices)].compactMap { title, measures in measures.map { (title, $0) } }
        for (title, measures) in groups {
            let width = max(12, (measures.map(\.name.count).max() ?? 0) + 2)
            let oracleColumns = (0..<samples).map { "o@\($0 + 1)" }
            let header = [title.padding(toLength: width, withPad: " ", startingAt: 0)]
                + (["cases", "G"] + oracleColumns + ["union", "vote"]).map { $0.padding(toLength: 7, withPad: " ", startingAt: 0) }
                + ["sample".padding(toLength: 7, withPad: " ", startingAt: 0), "distinct"]
            lines.append("")
            lines.append("by \(title), case counts (sample: mean pass rate of one sample):")
            lines.append(header.joined())
            for group in measures {
                let counts = [group.cases, group.greedyPassed] + group.oracleAt + [group.union, group.majorityPassed]
                lines.append(group.name.padding(toLength: width, withPad: " ", startingAt: 0)
                             + counts.map { String($0).padding(toLength: 7, withPad: " ", startingAt: 0) }.joined()
                             + String(format: "%.1f%%", group.samplePassRate * 100).padding(toLength: 7, withPad: " ", startingAt: 0)
                             + String(format: "%.2f", group.meanDistinctCommands))
            }
        }

        let gained = perCase.filter { !$0.greedy && $0.samples.contains(true) }.map(\.id)
        let lost = perCase.filter { $0.greedy && !$0.samples.contains(true) }.map(\.id)
        lines.append("")
        lines.append("a sample passes where G fails, \(gained.count)" + (gained.isEmpty ? "" : ": " + gained.joined(separator: ", ")))
        lines.append("G passes and no sample does, \(lost.count)" + (lost.isEmpty ? "" : ": " + lost.joined(separator: ", ")))
        if let incomplete {
            lines.append("left out, a sample has no result for them: \(incomplete.count): " + incomplete.joined(separator: ", "))
        }
        lines.append("notes:")
        lines += notes.map { "  - " + $0 }
        return lines.joined(separator: "\n")
    }
}

/// `windfall eval --oracle-report RUNFILE [--json]`: recomputes the oracle@k
/// measures from the greedy results and the samples a run file holds, without the model.
enum OracleReportCommand {
    /// The measures of a run file, the block it stores and the grading it
    /// still waits for. Throws when it is not a run file or has no samples.
    static func report(_ url: URL) throws -> (report: OracleReport, stored: OracleReport?, pending: PendingGrading?) {
        let file = try EvalRunFile.load(url)
        guard let samples = file.samples, !samples.isEmpty else {
            throw ArgumentError("\(url.lastPathComponent) has no samples: make it with windfall eval --samples K")
        }
        return (OracleReport(greedy: file.results, samples: samples), file.oracle, file.gradingPending)
    }

    static func run(path: String, json: Bool) -> Int32 {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        let computed: (report: OracleReport, stored: OracleReport?, pending: PendingGrading?)
        do {
            computed = try report(url)
        } catch {
            Output.err("windfall: \(error.localizedDescription)\n")
            return 1
        }
        if let pending = computed.pending {
            Output.err("windfall: warning: \(url.lastPathComponent) was written before its execution grading finished, "
                       + "so these measures read pattern verdicts; finish it with \(pending.regradeCommand(url.path))\n")
        }
        if let stored = computed.stored, stored != computed.report {
            Output.err("windfall: warning: the oracle block stored in \(url.lastPathComponent) differs from the one recomputed here; this report is the recomputed one\n")
        }
        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            guard let data = try? encoder.encode(computed.report) else { return 1 }
            Output.out(String(decoding: data, as: UTF8.self) + "\n")
        } else {
            Output.out(computed.report.text() + "\n")
        }
        return 0
    }
}
