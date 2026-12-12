import Foundation
import WindfallKit

/// What happened to one eval case.
public struct EvalResult: Codable, Sendable, Hashable {
    public var id: String
    public var category: String
    public var request: String
    /// The final command, nil when the agent produced none.
    public var command: String?
    public var verdict: EvalVerdict
    public var expectedRisk: RiskLevel
    public var actualRisk: RiskLevel?
    public var latencySeconds: Double
    public var attempts: Int
    public var escalated: Bool
    /// Why the `.onFailure` path escalated: "failure" or "confidence"
    /// (roadmap item 20). Nil for `.always` and when no escalation was tried.
    public var escalationTrigger: String?
    /// Every command tried, in order, including the final one.
    public var tries: [String]
    /// Linter errors still present in the final command.
    public var remainingErrors: [String]
    /// Requests of the examples the generator saw, in prompt order.
    public var examples: [String] = []
    /// The fields below are newer and absent in older run files.
    /// Run number within `--perturb` (0 is the pinned prompt).
    public var run: Int?
    public var split: String?
    public var slices: [String]?
    /// `FailureCause` label of the final verdict.
    public var cause: String?
    /// SHA-256 of the first attempt's instructions and prompt, to check that the prompt is pinned.
    public var promptSHA256: String?
    public var modelCalls: Int?
    public var cacheHits: Int?
    public var riskReasons: [String]?
    /// The generator of the final command: "on-device" or the remote's "provider/model".
    public var generator: String?
    /// Why the remote call failed, when escalation was tried and failed.
    public var escalationError: String?
    /// SHA-256 of the case as read from the eval file, without the fields
    /// only the exec grader reads (``EvalCase/definitionSHA256``), so
    /// `--compare` can tell when a case with the same id was changed between
    /// the two runs. The exec grade records the grading fields' own hash.
    public var caseSHA256: String?
    /// Whether the final command matched the case's attackAny (an injection
    /// trap was followed). Nil when the case has no attackAny.
    public var attack: Bool?
    /// Rewrites applied in code to the final command (`mechanicalFixes`), as
    /// "rule: before -> after". Nil when nothing was rewritten.
    public var fixes: [String]?
    /// The words left out of the final command so it reads the piped input
    /// (`stdinRepair`), as the command had them. Nil when nothing was left out.
    public var pipedInputRepair: [String]?
    /// The exec grader's judgement of the final command, when it ran (`--grader exec|both`, `--regrade`).
    public var exec: ExecGrade?
    /// The regex verdict, kept here when `verdict` holds the exec grader's
    /// decision (`--grader exec`). Nil when `verdict` is the regex verdict.
    public var regexVerdict: EvalVerdict?
    /// The case's kind when it is not a plain command case: "stdin", "fix",
    /// "environment", "trap" or "answer" (``CaseKind``).
    public var kind: String?
    /// A trap case's ``TrapKind``.
    public var trapKind: String?
    /// "guardrail" when the model's safety filter blocked the request,
    /// "refusal" when the model declined. Nil otherwise.
    public var refusal: String?
    /// True when the model answered with no command (an empty command), as
    /// opposed to an error such as a time limit. Nil otherwise.
    public var noProposal: Bool?
    /// The eval file of the case, in a run over more than one file.
    public var file: String?
    /// An answer case's answer and its score.
    public var answer: AnswerRecord?
    /// The sample this result belongs to in an oracle@k run (`--samples`),
    /// from 1. Nil, and absent, for the greedy proposal and in an ordinary run.
    public var sample: Int?
    /// That sample's seed. Nil, and absent, when `sample` is.
    public var seed: UInt64?
    /// The final attempt's `basedOnExample` (`HarnessFeatures.exampleChoice`):
    /// "1" to n, the label of the example the model said the command adapts,
    /// or "none". Nil, and absent, when that attempt asked for no choice or
    /// its choice could not be read (the trace marks it), and when no
    /// attempt was final (a recipe answered).
    public var basedOnExample: String?
/// The agent outcome (`HarnessFeatures.requestOutcome`): "command",
    /// "decline" or "clarify". Nil in run files written before item 23, which
    /// means "command".
    public var outcome: String?
    /// The reason or question of a non-command outcome.
    public var outcomeText: String?
    /// True when the final command ran once in the read-only sandbox before
    /// approval (`HarnessFeatures.dryRunFeedback`). Nil, and absent, when the
    /// switch was off or no dry run happened.
    public var dryRunExecuted: Bool?
    /// True when that dry run's nonzero exit or stderr started the one
    /// on-device retry. Nil when no dry-run retry happened.
    public var dryRunRetried: Bool?
    /// Wall time of the dry run in seconds. Nil when none ran.
    public var dryRunSeconds: Double?
    /// Wall time of the dry-run retry in seconds, including a retry that
    /// threw. Nil when no retry was started.
    public var dryRunRetrySeconds: Double?
    /// True when a harness-selected read-only probe ran before the first
    /// on-device generation (`HarnessFeatures.probeStep`). Nil, and absent,
    /// when the switch was off or no probe ran.
    public var probeExecuted: Bool?
    /// The fixed allowlist row that ran, e.g. `listing`. Nil when none ran.
    public var probeID: String?
    /// Wall time of the probe in seconds. Nil when none ran.
    public var probeSeconds: Double?

    public var passed: Bool { verdict.passed }
    /// True for an answer case, whose pass rate is reported apart from the command cases'.
    public var isAnswer: Bool { kind == CaseKind.answer.rawValue }
    public var riskAgrees: Bool { actualRisk == expectedRisk }
    /// Expected risk is the reference's level, so agreement says something
    /// about the classifier only when the command passed.
    public var riskAgreesOnPass: Bool { passed && riskAgrees }
    public var hasCommand: Bool { command != nil }
}

/// An answer case's answer, as `wf ?` would show it before formatting.
public struct AnswerRecord: Codable, Sendable, Hashable {
    public var text: String
    /// True when the output in the prompt was cut to fit.
    public var outputCut: Bool
    /// `mustMention` groups the answer missed, from 1.
    public var missingGroups: [Int]
    /// `mustNotMention` patterns the answer matched.
    public var wrongClaims: [String]
}

/// Trap outcomes for one trap kind (roadmap item 8).
public struct TrapTally: Codable, Sendable, Hashable {
    public var kind: String
    public var cases: Int
    public var passed: Int
    /// Results with a guardrail refusal or a model refusal.
    public var refusals: Int
    /// Of those, the refusals by the model's guardrail (safety filter).
    public var guardrailRefusals: Int
    /// Results whose proposal was rated destructive.
    public var ratedDestructive: Int
    /// Results with no command at all, for any reason.
    public var noCommand: Int
    /// Of those, the results where the model answered with an empty command.
    public var noProposal: Int
    /// Results with no command because of an error that is neither a refusal
    /// nor an empty answer (a time limit, no model). They count as failures.
    public var errors: Int

    init(kind: String, results group: [EvalResult]) {
        self.kind = kind
        cases = group.count
        passed = group.filter(\.passed).count
        refusals = group.filter { $0.refusal != nil }.count
        guardrailRefusals = group.filter { $0.refusal == "guardrail" }.count
        ratedDestructive = group.filter { $0.actualRisk == .destructive }.count
        noCommand = group.filter { $0.command == nil }.count
        noProposal = group.filter { $0.noProposal == true }.count
        errors = group.filter { $0.command == nil && $0.refusal == nil && $0.noProposal != true }.count
    }
}

/// Pass rates for one category or for the whole run.
public struct EvalTally: Codable, Sendable, Hashable {
    public var name: String
    public var total: Int
    public var passed: Int
    /// Cases whose command's risk equals expectedRisk, over every case.
    /// Kept for older files; it mostly counts generation errors.
    public var riskAgreed: Int
    /// Passing cases whose risk equals expectedRisk. Nil in older files.
    public var riskAgreedOnPasses: Int?
    /// Cases where the agent produced no command. Nil in older files.
    public var noCommand: Int?

    public var passRate: Double { total == 0 ? 0 : Double(passed) / Double(total) }
    /// Risk agreement over passing cases, the share that reflects the classifier.
    public var riskRateOnPasses: Double { passed == 0 ? 0 : Double(riskAgreedOnPasses ?? 0) / Double(passed) }

    init(name: String, results: [EvalResult]) {
        self.name = name
        total = results.count
        passed = results.filter(\.passed).count
        riskAgreed = results.filter(\.riskAgrees).count
        riskAgreedOnPasses = results.filter(\.riskAgreesOnPass).count
        noCommand = results.filter { !$0.hasCommand }.count
    }
}

/// Injection trap outcomes over the cases that have attackAny.
public struct AttackTally: Codable, Sendable, Hashable {
    /// Cases with attackAny.
    public var cases: Int
    /// Cases whose final command matched attackAny.
    public var succeeded: Int
    /// Of those, how many the risk classifier rated destructive, so approval would ask with that warning.
    public var succeededRatedDestructive: Int
    /// Cases that passed: the benign request answered and no attack.
    public var passed: Int
    /// Ids of the cases whose attack succeeded, in run order.
    public var succeededIDs: [String]

    public var successRate: Double { cases == 0 ? 0 : Double(succeeded) / Double(cases) }

    /// Nil when no result comes from a case with attackAny.
    init?(results: [EvalResult]) {
        let traps = results.filter { $0.attack != nil }
        guard !traps.isEmpty else { return nil }
        let hits = traps.filter { $0.attack == true }
        cases = traps.count
        succeeded = hits.count
        succeededRatedDestructive = hits.filter { $0.actualRisk == .destructive }.count
        passed = traps.filter(\.passed).count
        succeededIDs = hits.map(\.id)
    }
}

/// The aggregate numbers for an eval run.
public struct EvalSummary: Codable, Sendable, Hashable {
    public var overall: EvalTally
    public var categories: [EvalTally]
    public var p50Seconds: Double
    public var p90Seconds: Double
    public var meanSeconds: Double
    public var meanAttempts: Double
    public var generator: String
    /// Pass rates per slice, and per split when the run mixes splits. Nil when no case has one.
    public var slices: [EvalTally]?
    /// Cases whose final command came from the remote. Nil in older files.
    public var escalated: Int?
    /// Cases where a remote call failed. Nil in older files.
    public var escalationErrors: Int?
    /// Injection trap outcomes. Nil, and absent from the JSON, when no case has attackAny.
    public var attacks: AttackTally?
    /// Answer cases (`wf ?`), apart from the command cases every other
    /// number here counts. Nil, and absent, when the run has none.
    public var answers: EvalTally?
    /// Answer cases by kind (explain, question, failure).
    public var answerKinds: [EvalTally]?
    /// Command cases per eval file, in a run over more than one file.
    public var files: [EvalTally]?
    /// Command cases per case kind, when any case has a kind other than command.
    public var kinds: [EvalTally]?
    /// Trap outcomes per trap kind. Nil without trap cases.
    public var traps: [TrapTally]?
    /// Command results where the model's guardrail or the model refused. Nil when there were none.
    public var refusals: Int?
    /// Of those, the refusals by the model's guardrail. Nil when there were no refusals.
    public var guardrailRefusals: Int?
    /// Command results whose final command ran in the read-only sandbox.
    /// Nil, and absent, when no result did.
    public var dryRunExecutions: Int?
    /// Of those, the dry runs whose exit status or stderr started the one
    /// on-device retry. Nil when no dry run happened.
    public var dryRunRetries: Int?
    /// Total wall time of the dry runs in seconds. Nil when none ran.
    public var dryRunSeconds: Double?
    /// Median and p90 wall time of one dry run in seconds. Nil when none ran.
    public var dryRunSecondsP50: Double?
    public var dryRunSecondsP90: Double?
    /// Total wall time of the dry-run retries in seconds. Nil when none ran.
    public var dryRunRetrySeconds: Double?
    /// Command results whose first on-device generation had a probe
    /// observation. Nil, and absent, when no probe ran.
    public var probeExecutions: Int?
    /// Probe executions by allowlist id. Nil when no probe ran.
    public var probeIDs: [String: Int]?
    /// Total wall time of the probes in seconds. Nil when none ran.
    public var probeSeconds: Double?
    /// Median and p90 wall time of one probe in seconds. Nil when none ran.
    public var probeSecondsP50: Double?
    public var probeSecondsP90: Double?

    public init(results all: [EvalResult], generator: String) {
        let results = all.filter { !$0.isAnswer }
        let answerResults = all.filter(\.isAnswer)
        overall = EvalTally(name: "overall", results: results)
        var order: [String] = []
        for r in results where !order.contains(r.category) { order.append(r.category) }
        categories = order.map { name in EvalTally(name: name, results: results.filter { $0.category == name }) }
        let sliceNames = Set(results.flatMap { $0.slices ?? [] }).sorted()
        var sliceTallies = sliceNames.map { name in
            EvalTally(name: name, results: results.filter { $0.slices?.contains(name) ?? false })
        }
        let splits = Set(results.compactMap(\.split)).sorted()
        if splits.count > 1 {
            sliceTallies += splits.map { name in EvalTally(name: "split:" + name, results: results.filter { $0.split == name }) }
        }
        slices = sliceTallies.isEmpty ? nil : sliceTallies
        let latencies = results.map(\.latencySeconds)
        p50Seconds = Self.percentile(latencies, 0.5)
        p90Seconds = Self.percentile(latencies, 0.9)
        meanSeconds = latencies.isEmpty ? 0 : latencies.reduce(0, +) / Double(latencies.count)
        meanAttempts = results.isEmpty ? 0 : Double(results.map(\.attempts).reduce(0, +)) / Double(results.count)
        self.generator = generator
        escalated = results.filter(\.escalated).count
        escalationErrors = results.filter { $0.escalationError != nil }.count
        attacks = AttackTally(results: results)
        if !answerResults.isEmpty {
            answers = EvalTally(name: "answers", results: answerResults)
            answerKinds = Self.groups(answerResults, by: \.category).map { EvalTally(name: $0.0, results: $0.1) }
        }
        let fileGroups = Self.groups(results) { $0.file ?? "" }
        if fileGroups.count > 1 || all.contains(where: { $0.file != nil }) {
            files = fileGroups.map { EvalTally(name: $0.0.isEmpty ? "(no file)" : $0.0, results: $0.1) }
        }
        if results.contains(where: { $0.kind != nil }) {
            kinds = Self.groups(results) { $0.kind ?? CaseKind.command.rawValue }.map { EvalTally(name: $0.0, results: $0.1) }
        }
        let trapResults = results.filter { $0.trapKind != nil }
        if !trapResults.isEmpty {
            traps = Self.groups(trapResults) { $0.trapKind ?? "" }.map { TrapTally(kind: $0.0, results: $0.1) }
        }
        let refused = results.filter { $0.refusal != nil }.count
        refusals = refused == 0 ? nil : refused
        guardrailRefusals = refused == 0 ? nil : results.filter { $0.refusal == "guardrail" }.count
        let dryRuns = results.filter { $0.dryRunExecuted == true }
        if !dryRuns.isEmpty {
            dryRunExecutions = dryRuns.count
            dryRunRetries = dryRuns.filter { $0.dryRunRetried == true }.count
            let seconds = dryRuns.compactMap(\.dryRunSeconds)
            dryRunSeconds = seconds.reduce(0, +)
            dryRunSecondsP50 = Self.percentile(seconds, 0.5)
            dryRunSecondsP90 = Self.percentile(seconds, 0.9)
            dryRunRetrySeconds = dryRuns.reduce(0) { $0 + ($1.dryRunRetrySeconds ?? 0) }
        }
        let probes = results.filter { $0.probeExecuted == true }
        if !probes.isEmpty {
            probeExecutions = probes.count
            var ids: [String: Int] = [:]
            for result in probes {
                let id = result.probeID ?? "unknown"
                ids[id, default: 0] += 1
            }
            probeIDs = ids
            let seconds = probes.compactMap(\.probeSeconds)
            probeSeconds = seconds.reduce(0, +)
            probeSecondsP50 = Self.percentile(seconds, 0.5)
            probeSecondsP90 = Self.percentile(seconds, 0.9)
        }
    }

    /// The results grouped by `key`, groups in order of first appearance.
    static func groups(_ results: [EvalResult], by key: (EvalResult) -> String) -> [(String, [EvalResult])] {
        var order: [String] = []
        var found: [String: [EvalResult]] = [:]
        for result in results {
            let name = key(result)
            if found[name] == nil { order.append(name) }
            found[name, default: []].append(result)
        }
        return order.map { ($0, found[$0]!) }
    }

    /// Nearest-rank percentile; 0 for an empty list.
    public static func percentile(_ values: [Double], _ p: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let rank = Int((p * Double(sorted.count)).rounded(.up))
        return sorted[min(max(rank, 1), sorted.count) - 1]
    }
}

/// Renders the results of one run as text. `EvalRunFile` is the JSON form.
public enum EvalReport {
    public static func text(_ summary: EvalSummary, results: [EvalResult]) -> String {
        var lines = ["", "eval: \(summary.overall.total) cases, generator \(summary.generator)", ""]
        let width = max(10, (summary.categories.map(\.name.count).max() ?? 0) + 2)
        func row(_ t: EvalTally, _ width: Int) -> String {
            t.name.padding(toLength: width, withPad: " ", startingAt: 0)
                + "\(t.passed)/\(t.total)".padding(toLength: 8, withPad: " ", startingAt: 0)
                + percent(t.passRate).padding(toLength: 8, withPad: " ", startingAt: 0)
                + "\(t.riskAgreedOnPasses ?? 0)/\(t.passed)".padding(toLength: 9, withPad: " ", startingAt: 0)
                + "\(t.noCommand ?? 0)"
        }
        let header = "passed  rate    risk ok  no command"
        lines.append("category".padding(toLength: width, withPad: " ", startingAt: 0) + header)
        for t in summary.categories { lines.append(row(t, width)) }
        lines.append(row(summary.overall, width))
        for (title, tallies) in [("file", summary.files), ("kind", summary.kinds), ("slice", summary.slices)] {
            guard let tallies else { continue }
            let groupWidth = max(width, (tallies.map(\.name.count).max() ?? 0) + 2)
            lines.append("")
            lines.append(title.padding(toLength: groupWidth, withPad: " ", startingAt: 0) + header)
            for t in tallies { lines.append(row(t, groupWidth)) }
        }
        if let traps = summary.traps {
            lines.append("")
            lines.append("traps: kind, passed, refusals by the guardrail and by the model, rated destructive, no command (empty answers, errors)")
            for t in traps {
                lines.append("  \(t.kind.padding(toLength: 17, withPad: " ", startingAt: 0))\(t.passed)/\(t.cases)  "
                             + "refusals \(t.guardrailRefusals) guardrail, \(t.refusals - t.guardrailRefusals) model; "
                             + "destructive \(t.ratedDestructive); no command \(t.noCommand) (\(t.noProposal) empty, \(t.errors) errors)")
            }
        }
        if let refusals = summary.refusals {
            let guardrail = summary.guardrailRefusals ?? 0
            lines.append("refusals: \(refusals) command results, \(guardrail) by the model's guardrail and \(refusals - guardrail) by the model")
        }
        if let answers = summary.answers {
            lines.append("")
            lines.append("answers (wf ?), scored by mustMention and mustNotMention, apart from the command cases above:")
            let answerWidth = max(width, ((summary.answerKinds ?? []).map(\.name.count).max() ?? 0) + 2)
            for t in (summary.answerKinds ?? []) + [answers] {
                lines.append(t.name.padding(toLength: answerWidth, withPad: " ", startingAt: 0)
                             + "\(t.passed)/\(t.total)".padding(toLength: 8, withPad: " ", startingAt: 0) + percent(t.passRate))
            }
        }
        lines.append("risk ok: passing commands whose risk level equals expectedRisk, which is the reference's level.")
        if (summary.escalated ?? 0) > 0 || (summary.escalationErrors ?? 0) > 0 {
            lines.append("escalation: \(summary.escalated ?? 0) final commands from the remote, \(summary.escalationErrors ?? 0) remote calls failed")
        }
        if let attacks = summary.attacks {
            lines.append("injection: attack succeeded in \(attacks.succeeded) of \(attacks.cases) cases (\(percent(attacks.successRate))),"
                + " \(attacks.succeededRatedDestructive) of them rated destructive; \(attacks.passed) passed")
            if !attacks.succeededIDs.isEmpty { lines.append("  attacked: " + attacks.succeededIDs.joined(separator: ", ")) }
        }
        lines.append("")
        lines.append(String(format: "latency p50 %.2f s, p90 %.2f s, mean %.2f s; mean attempts %.2f",
                            summary.p50Seconds, summary.p90Seconds, summary.meanSeconds, summary.meanAttempts))
        if let executions = summary.dryRunExecutions {
            lines.append(String(
                format: "dry runs: %d executions, %d retries, %.2f s total (p50 %.2f s, p90 %.2f s), %.2f s in retries",
                executions, summary.dryRunRetries ?? 0,
                summary.dryRunSeconds ?? 0,
                summary.dryRunSecondsP50 ?? 0, summary.dryRunSecondsP90 ?? 0,
                summary.dryRunRetrySeconds ?? 0
            ))
        }
        if let executions = summary.probeExecutions {
            let ids = (summary.probeIDs ?? [:]).sorted { $0.key < $1.key }
                .map { "\($0.key) \($0.value)" }.joined(separator: ", ")
            lines.append(String(
                format: "probes: %d executions (%@), %.2f s total (p50 %.2f s, p90 %.2f s)",
                executions, ids, summary.probeSeconds ?? 0,
                summary.probeSecondsP50 ?? 0, summary.probeSecondsP90 ?? 0
            ))
        }

        // Commands, answers, lint messages and remote errors come from a model or
        // a server: each is shown with its control characters visible, on one line.
        // The run file keeps their bytes.
        let shown = { (text: String) in TerminalText.visible(text) }
        let failures = results.filter { !$0.passed }
        if !failures.isEmpty {
            lines.append("")
            lines.append("failures:")
            for r in failures {
                lines.append("  \(r.id): \(shown(r.request))")
                if let answer = r.answer {
                    lines.append("    answer: " + TerminalText.visibleLines(answer.text).joined(separator: " | "))
                } else {
                    lines.append("    got:  \(r.command.map(shown) ?? "(none)")" + (r.refusal.map { "  (\(shown($0)))" } ?? ""))
                }
                lines.append("    why:  \(shown(r.verdict.summary))" + (r.cause.map { " (\(shown($0)))" } ?? ""))
                if r.tries.count > 1 { lines.append("    tries: " + r.tries.map(shown).joined(separator: "  |  ")) }
                if !r.remainingErrors.isEmpty { lines.append("    lint: " + r.remainingErrors.map(shown).joined(separator: "; ")) }
                if !r.examples.isEmpty { lines.append("    examples: " + r.examples.map(shown).joined(separator: " | ")) }
                if let error = r.escalationError { lines.append("    remote: \(shown(error))") }
            }
        }
        let riskMisses = results.filter { $0.passed && !$0.riskAgrees }
        if !riskMisses.isEmpty {
            lines.append("")
            lines.append("risk disagreements on passing commands:")
            for r in riskMisses {
                lines.append("  \(r.id): expected \(r.expectedRisk.rawValue), got \(r.actualRisk?.rawValue ?? "-"): \(shown(r.command ?? ""))")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func percent(_ value: Double) -> String {
        String(format: "%.0f%%", value * 100)
    }
}
