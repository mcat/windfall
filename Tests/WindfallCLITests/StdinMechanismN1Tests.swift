import Foundation
import Testing
import WindfallApp
import WindfallKit
@testable import WindfallModel
import WindfallRecall
@testable import WindfallRisk
@testable import WindfallCLI

/// Check N1 of Evals/experiments/stdin-mechanism.md: for every dev case
/// without piped input, with `stdinRepair` or `stdinExamples` on, the prompt,
/// every retry prompt, the final command and the trace are the same as with
/// the switch off, in perturbed runs 0 to 2. Also the agent's part of N4 with
/// the real linter: a repair with a lint error is not used.
///
/// The cases run the way the eval runs them: each case's eval context
/// (`EvalCaseRunner.context`), the eval's agent with the configs in
/// Evals/experiments/configs/stdin-mechanism (and one with both switches on),
/// the bundled library and the real linter without the syntax check. A fake
/// model answers every case with a command that reads the first file of its
/// listing, which the repair would change. Token counts are estimated with a
/// 4096-token window.
///
/// Each config is swept twice. In the second sweep the first answer uses
/// `grep -P`, which lint reports in every context, so every command case-run
/// also sends a retry prompt with lint feedback, and N1 compares those too.
///
/// The trace is compared as the eval writes it (`TraceWriter`), with two
/// fields set aside because they differ between any two runs or configs: the
/// stage timings and the config's hash. The case result is compared without
/// its latency, for the same reason.
///
/// The cases include the 20 fix cases of dev-context.jsonl, whose context
/// holds the failed command's output in `stdinExcerpt`, and the measure slice
/// of dev.jsonl. Nothing here prints a request, a context, a prompt or a
/// command; a failure names case ids only.
@Suite("Piped-input mechanism switches: N1")
struct StdinMechanismN1Tests {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let devFiles = ["Evals/dev.jsonl", "Evals/dev-context.jsonl", "Evals/dev-traps.jsonl"]
    static let configFolder = "Evals/experiments/configs/stdin-mechanism"
    /// The single-switch configs, plus both switches on together.
    static let onNames = ["stdin-repair", "stdin-examples", "both"]
    static let runs = 3

    /// The two fixed examples as the prompt shows them.
    static let fixedExamples = "Examples:\nrequest: number each line\ncommand: nl -ba\n\n"
        + "request: join the lines with commas\ncommand: paste -sd, -"

    struct CaseRun: Hashable, Comparable, Sendable {
        var id: String
        var run: Int
        static func < (a: CaseRun, b: CaseRun) -> Bool { (a.id, a.run) < (b.id, b.run) }
        var label: String { "\(id) run \(run)" }
    }

    /// What a case-run sent to the model and what it ended with.
    struct Outcome: Equatable, Sendable {
        var prompts: [String]
        var command: String?
        var errors: [String]
        /// The trace lines, without timings and the config hash.
        var trace: Data
        /// The case result, without its latency.
        var result: Data
        /// The final attempt's piped-input repair, as the trace has it.
        var repair: TracedPipedInputRepair?
    }

    /// The fake model's answers for a case-run whose listing's first file is `file`.
    enum Script: String, CaseIterable, Sendable {
        /// One command that reads the file.
        case readsFile
        /// First a command that lint reports in every context, then the one above, so every command case-run retries.
        case retriesFirst
        /// A command that lint reports in every context, with or without the file: the
        /// repair leaves the file out of the first grep, and the second keeps its error.
        case alwaysAnError

        func commands(_ file: String) -> [String] {
            switch self {
            case .readsFile: ["grep -v x '\(file)'"]
            case .retriesFirst: ["grep -P x '\(file)'", "grep -v x '\(file)'"]
            case .alwaysAnError: ["grep -v x '\(file)' | grep -P x"]
            }
        }
    }

    struct Sweep: Sendable {
        var outcomes: [CaseRun: Outcome] = [:]
        /// Case-runs whose context has piped input.
        var piped: Set<CaseRun> = []
        /// Answer cases, which `wf ?` answers without proposing a command.
        var answers: Set<CaseRun> = []
        /// Fix cases whose context has a `stdinExcerpt` (the failed command's output).
        var fixWithExcerpt: Set<CaseRun> = []
    }

    /// Every config's sweeps, computed once, keyed "<config> <script>".
    static let sweeps = Task { try await computeSweeps() }

    static func key(_ name: String, _ script: Script) -> String { "\(name) \(script.rawValue)" }

    static func computeSweeps() async throws -> [String: Sweep] {
        let cases = try devFiles.flatMap { try EvalCase.load(root.appending(path: $0)) }
        let library = RecipeStore.loadDirectory(root.appending(path: "Sources/WindfallRecall/Recipes", directoryHint: .isDirectory),
                                                warn: { _ in })
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        var settings: [String: EvalSettings] = ["off": try EvalSettings.load(path: configPath("off"))]
        for name in onNames where name != "both" { settings[name] = try EvalSettings.load(path: configPath(name)) }
        var both = settings["off"]!.config
        both.features.stdinRepair = true
        both.features.stdinExamples = true
        settings["both"] = try EvalSettings(both)
        return try await withThrowingTaskGroup(of: (String, Sweep).self) { group in
            for (name, setting) in settings {
                for script in Script.allCases {
                    // The always-an-error script is for the repair's lint check, on the piped cases only.
                    if script == .alwaysAnError, name != "off", name != "stdin-repair" { continue }
                    group.addTask {
                        let only: ((EvalCase) -> Bool)? = script == .alwaysAnError ? { $0.stdin != nil && !$0.isFix && !$0.isAnswer } : nil
                        return (key(name, script), await sweep(setting, cases: cases.filter { only?($0) ?? true },
                                                               fixtures: fixtures, library: library, script: script))
                    }
                }
            }
            var out: [String: Sweep] = [:]
            for try await (name, sweep) in group { out[name] = sweep }
            return out
        }
    }

    static func configPath(_ name: String) -> String {
        root.appending(path: "\(configFolder)/\(name).json").path
    }

    static func factory(_ settings: EvalSettings, _ retriever: BM25Retriever, _ responder: ScriptedResponder) -> EvalAgentFactory {
        EvalAgentFactory(
            settings: settings, retriever: retriever, recorder: EvalRecorder(), live: responder.responder,
            counter: EstimatedTokenCounter(), contextSize: { 4096 }, validator: CommandLinter(checksSyntax: false),
            escalation: settings.escalation
        )
    }

    /// The first file of a listing, skipping folders, the "(N more)" marker
    /// and names a single-quoted word cannot hold.
    static func firstFile(_ listing: [String]) -> String? {
        listing.first { !$0.isEmpty && !$0.hasSuffix("/") && !$0.hasPrefix("(") && !$0.contains("'") }
    }

    /// The trace as the eval writes it, with timings and the config hash set aside.
    static func traceData(_ records: [AttemptRecord]) throws -> Data {
        try TraceWriter.data(records.map { record in
            var record = record
            record.stages = StageTimings()
            record.configSHA256 = ""
            return record
        })
    }

    static func resultData(_ result: EvalResult) throws -> Data {
        var result = result
        result.latencySeconds = 0
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(result)
    }

    static func sweep(_ settings: EvalSettings, cases: [EvalCase], fixtures: EvalFixtures, library: [Recipe],
                      script: Script) async -> Sweep {
        let retriever = BM25Retriever(recipes: library, parameters: settings.bm25)
        let probe = EvalCaseRunner(factory: factory(settings, retriever, ScriptedResponder(["ls"])), fixtures: fixtures)
        var sweep = Sweep()
        for run in 0..<runs {
            let perturbation = EvalPerturbation.make(run: run, seed: settings.config.perturbSeed, fixture: settings.config.fixture)
            for testCase in cases {
                let key = CaseRun(id: testCase.id, run: run)
                let context = probe.context(for: testCase, perturbation: perturbation)
                if context.hasPipedInput { sweep.piped.insert(key) }
                if testCase.isFix, context.stdinExcerpt != nil { sweep.fixWithExcerpt.insert(key) }
                if testCase.isAnswer { sweep.answers.insert(key) }
                let responder = ScriptedResponder(script.commands(firstFile(context.dirListing) ?? "input.txt"))
                let runner = EvalCaseRunner(factory: factory(settings, retriever, responder), fixtures: fixtures)
                let (result, records) = await runner.run(testCase, perturbation: perturbation)
                let calls = responder.calls.current
                sweep.outcomes[key] = Outcome(
                    prompts: calls.map { $0.instructions + "\n\u{1}\n" + $0.prompt },
                    command: result.command, errors: result.remainingErrors,
                    trace: (try? traceData(records)) ?? Data(), result: (try? resultData(result)) ?? Data(),
                    repair: records.first(where: \.final)?.pipedInputRepair
                )
            }
        }
        return sweep
    }

    // MARK: N1

    @Test func n1NothingChangesWithoutPipedInput() async throws {
        let sweeps = try await Self.sweeps.value
        let off = try #require(sweeps[Self.key("off", .readsFile)])
        for run in 0..<Self.runs {
            let keys = off.outcomes.keys.filter { $0.run == run }
            let piped = off.piped.filter { $0.run == run }
            #expect(keys.count == 160)
            #expect(piped.count == 16)
            #expect(piped.allSatisfy { $0.id.hasPrefix("ctx-stdin-") })
            #expect(keys.count - piped.count == 144)
            // The fix cases are compared, with the failed command's output in stdinExcerpt.
            let fixes = off.fixWithExcerpt.filter { $0.run == run }
            #expect(fixes.count == 20)
            #expect(fixes.isDisjoint(with: piped))
        }
        var compared = 0
        var mismatches: [String] = []
        for script in [Script.readsFile, .retriesFirst] {
            let off = try #require(sweeps[Self.key("off", script)])
            for name in Self.onNames {
                let on = try #require(sweeps[Self.key(name, script)])
                #expect(on.piped == off.piped)
                for (key, outcome) in off.outcomes where !off.piped.contains(key) {
                    compared += 1
                    guard let other = on.outcomes[key] else {
                        mismatches.append("\(Self.key(name, script)): \(key.label) missing")
                        continue
                    }
                    var parts: [String] = []
                    if other.prompts != outcome.prompts { parts.append("prompts") }
                    if other.command != outcome.command { parts.append("command") }
                    if other.errors != outcome.errors { parts.append("lint") }
                    if other.trace != outcome.trace { parts.append("trace") }
                    if other.result != outcome.result { parts.append("result") }
                    if !parts.isEmpty { mismatches.append("\(Self.key(name, script)): \(key.label) " + parts.joined(separator: ",")) }
                }
            }
        }
        #expect(compared == 144 * Self.runs * Self.onNames.count * 2)
        #expect(mismatches.sorted().isEmpty)
    }

    /// The retried sweep must reach retry prompts, or the comparison above
    /// covers first prompts only: every command case-run without piped input,
    /// the fix cases among them, sends a second prompt that carries lint
    /// feedback, in the off config and with every switch on.
    @Test func n1ComparesRetryPrompts() async throws {
        let sweeps = try await Self.sweeps.value
        for name in ["off"] + Self.onNames {
            let sweep = try #require(sweeps[Self.key(name, .retriesFirst)])
            let commandRuns = sweep.outcomes.keys.filter { !sweep.piped.contains($0) && !sweep.answers.contains($0) }
            let retried = commandRuns.filter { (sweep.outcomes[$0]?.prompts.count ?? 0) == 2 }
            #expect(commandRuns.count > 0)
            #expect(retried.count == commandRuns.count, "\(name): \(commandRuns.count - retried.count) case-runs sent no retry prompt")
            #expect(sweep.fixWithExcerpt.isSubset(of: Set(retried)))
            #expect(sweep.fixWithExcerpt.count == 20 * Self.runs)
            let single = try #require(sweeps[Self.key(name, .readsFile)])
            #expect(commandRuns.allSatisfy { (single.outcomes[$0]?.prompts.count ?? 0) == 1 })
        }
    }

    // MARK: the switches act on piped input

    /// With the repair on, every piped case-run ends with the fake model's
    /// command less its file, and the trace says the repair was used; with
    /// the fixed examples on, every piped case-run's first prompt shows them
    /// first. Off, neither happens.
    @Test func eachSwitchActsOnEveryPipedCase() async throws {
        let sweeps = try await Self.sweeps.value
        for script in [Script.readsFile, .retriesFirst] {
            let off = try #require(sweeps[Self.key("off", script)])
            #expect(off.piped.count == 16 * Self.runs)
            var missed: [String] = []
            for name in ["off"] + Self.onNames {
                let sweep = try #require(sweeps[Self.key(name, script)])
                let repairs = name == "stdin-repair" || name == "both"
                let examples = name == "stdin-examples" || name == "both"
                for key in off.piped.sorted() {
                    let before = try #require(off.outcomes[key])
                    let outcome = try #require(sweep.outcomes[key])
                    let repaired = outcome.command == "grep -v x" && outcome.repair?.applied == true
                        && outcome.repair?.command == "grep -v x" && outcome.repair?.removed.count == 1
                    if repaired != repairs { missed.append("\(name) repair: \(key.label)") }
                    // The repair acts after the last prompt, so alone it changes none.
                    if name == "stdin-repair", outcome.prompts != before.prompts {
                        missed.append("\(name) repair changed a prompt: \(key.label)")
                    }
                    let shown = outcome.prompts.first?.contains(Self.fixedExamples) == true
                    if shown != examples { missed.append("\(name) examples: \(key.label)") }
                }
            }
            #expect(missed.isEmpty, "\(script.rawValue): \(missed.count) case-runs")
        }
    }

    /// Check N4 with the real linter: when the repaired command still has a
    /// lint error, the agent keeps the model's command, and the trace says the
    /// repair was not used.
    @Test func aRepairWithALintErrorIsNotUsed() async throws {
        let sweeps = try await Self.sweeps.value
        let off = try #require(sweeps[Self.key("off", .alwaysAnError)])
        let on = try #require(sweeps[Self.key("stdin-repair", .alwaysAnError)])
        #expect(off.outcomes.count == 16 * Self.runs)
        #expect(off.piped.count == off.outcomes.count)
        var wrong: [String] = []
        for (key, outcome) in off.outcomes {
            let repaired = try #require(on.outcomes[key])
            if repaired.command != outcome.command || repaired.errors != outcome.errors || repaired.errors.isEmpty { wrong.append(key.label) }
            if repaired.repair?.applied != false || repaired.repair?.lintIssues.isEmpty != false { wrong.append("trace: " + key.label) }
            if outcome.repair != nil { wrong.append("off: " + key.label) }
        }
        #expect(wrong.isEmpty)
    }

    // MARK: the stdin cases' own answers

    /// The reference commands of the 16 stdin cases read their input on
    /// standard input, so the repair leaves every one of them as it is.
    @Test func theRepairLeavesTheStdinCasesReferencesAlone() throws {
        let cases = try EvalCase.load(Self.root.appending(path: "Evals/dev-context.jsonl")).filter { $0.stdin != nil }
        #expect(cases.count == 16)
        var changed: [String] = []
        for testCase in cases {
            let references = ([testCase.reference] + (testCase.references ?? []).map(Optional.some)).compactMap { $0 }
            #expect(!references.isEmpty)
            for (index, reference) in references.enumerated() where PipedInputRepairer().repair(reference) != nil {
                changed.append("\(testCase.id) reference \(index)")
            }
        }
        #expect(changed.isEmpty)
    }
}
