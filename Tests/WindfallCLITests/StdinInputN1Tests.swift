import Foundation
import Testing
import WindfallApp
import WindfallKit
@testable import WindfallModel
import WindfallRecall
import WindfallRisk
@testable import WindfallCLI

/// Check N1 of Evals/experiments/stdin-input.md: for every dev case without
/// piped input, the prompts with a piped-input switch on are byte-identical
/// to the prompts with it off, in perturbed runs 0 to 2.
///
/// The prompts are built the way the eval builds them: each case's eval
/// context (`EvalCaseRunner.context`), the eval's agent with the config's
/// switches (`EvalAgentFactory`, the configs in
/// Evals/experiments/configs/stdin-input), the bundled library and the real
/// linter, so a lint rule's retry shows as a second prompt. A fake model
/// answers every case with a command that reads the first file of its
/// listing, the mistake `stdinLint` reports. Token counts are estimated with
/// a 4096-token window, as in the other eval tests.
///
/// Each config is swept twice. In the first sweep that command is the only
/// answer, so a case without piped input sends one prompt. In the second the
/// first answer has a GNU-only option (`grep -P`) that lint reports in every
/// context, so every command case-run also sends a retry prompt, with lint
/// feedback, and N1 compares those too. A switch that leaks only into retry
/// prompts fails there.
///
/// The cases include the 20 fix cases of dev-context.jsonl, whose context
/// holds the failed command's output in `stdinExcerpt`. A switch keyed on that
/// field instead of `ShellContext.hasPipedInput` fails here.
///
/// The 160 dev cases include the measure slice of dev.jsonl. Nothing here
/// prints a request, a context or a prompt; a failure names case ids only.
@Suite("Piped-input switches: N1")
struct StdinInputN1Tests {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let devFiles = ["Evals/dev.jsonl", "Evals/dev-context.jsonl", "Evals/dev-traps.jsonl"]
    static let configFolder = "Evals/experiments/configs/stdin-input"
    /// The single-switch configs, plus all three switches on together.
    static let onNames = ["stdin-instruction", "stdin-no-listing", "stdin-lint", "all"]
    static let runs = 3

    struct CaseRun: Hashable, Comparable, Sendable {
        var id: String
        var run: Int
        static func < (a: CaseRun, b: CaseRun) -> Bool { (a.id, a.run) < (b.id, b.run) }
        var label: String { "\(id) run \(run)" }
    }

    /// What a case-run sent to the model and what it ended with.
    struct Outcome: Equatable, Sendable {
        var prompts: [String]
        var listingCounts: [Int]
        var command: String?
        var errors: [String]
    }

    /// The fake model's answers for a case-run whose listing's first file is `file`.
    enum Script: String, CaseIterable, Sendable {
        /// One command that reads the file; lint reports it only with `stdinLint` and piped input.
        case readsFile
        /// First a command that lint reports in every context, then the one above, so every command case-run retries.
        case retriesFirst

        func commands(_ file: String) -> [String] {
            switch self {
            case .readsFile: ["grep -v x '\(file)'"]
            case .retriesFirst: ["grep -P x '\(file)'", "grep -v x '\(file)'"]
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
        /// Case-runs whose listing has a file, so the fake model's command reads one.
        var readsListedFile: Set<CaseRun> = []
    }

    /// Every config's sweeps, computed once for the tests below, keyed by config
    /// name for `Script.readsFile` and by "<name> retried" for `Script.retriesFirst`.
    static let sweeps = Task { try await computeSweeps() }

    static func key(_ name: String, _ script: Script) -> String {
        script == .readsFile ? name : "\(name) retried"
    }

    static func computeSweeps() async throws -> [String: Sweep] {
        let cases = try devFiles.flatMap { try EvalCase.load(root.appending(path: $0)) }
        let library = RecipeStore.loadDirectory(root.appending(path: "Sources/WindfallRecall/Recipes", directoryHint: .isDirectory),
                                                warn: { _ in })
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        var settings: [String: EvalSettings] = ["off": try EvalSettings.load(path: configPath("off"))]
        for name in onNames where name != "all" { settings[name] = try EvalSettings.load(path: configPath(name)) }
        var all = settings["off"]!.config
        all.features.stdinInstruction = true
        all.features.stdinNoListing = true
        all.features.stdinLint = true
        settings["all"] = try EvalSettings(all)
        return try await withThrowingTaskGroup(of: (String, Sweep).self) { group in
            for (name, setting) in settings {
                for script in Script.allCases {
                    group.addTask {
                        (key(name, script), await sweep(setting, cases: cases, fixtures: fixtures, library: library, script: script))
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
                let file = firstFile(context.dirListing)
                if file != nil { sweep.readsListedFile.insert(key) }
                let responder = ScriptedResponder(script.commands(file ?? "input.txt"))
                let runner = EvalCaseRunner(factory: factory(settings, retriever, responder), fixtures: fixtures)
                let (result, _) = await runner.run(testCase, perturbation: perturbation)
                let calls = responder.calls.current
                sweep.outcomes[key] = Outcome(
                    prompts: calls.map { $0.instructions + "\n\u{1}\n" + $0.prompt }, listingCounts: calls.map(\.listingCount),
                    command: result.command, errors: result.remainingErrors
                )
            }
        }
        return sweep
    }

    // MARK: N1

    @Test func n1PromptsWithoutPipedInputAreUnchanged() async throws {
        let sweeps = try await Self.sweeps.value
        let off = try #require(sweeps["off"])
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
        for script in Script.allCases {
            let off = try #require(sweeps[Self.key("off", script)])
            for name in Self.onNames {
                let on = try #require(sweeps[Self.key(name, script)])
                #expect(on.piped == off.piped)
                for (key, outcome) in off.outcomes where !off.piped.contains(key) {
                    compared += 1
                    if on.outcomes[key] != outcome { mismatches.append("\(Self.key(name, script)): \(key.label)") }
                }
            }
        }
        #expect(compared == 144 * Self.runs * Self.onNames.count * Script.allCases.count)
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
            // The first sweep has no retry without piped input, which is why the second exists.
            let single = try #require(sweeps[Self.key(name, .readsFile)])
            #expect(commandRuns.allSatisfy { (single.outcomes[$0]?.prompts.count ?? 0) == 1 })
        }
    }

    // MARK: the switches act on piped input

    /// Each switch changes what every piped case-run sends: the instruction
    /// its first prompt, the listing switch its listing, and the lint rule
    /// adds a retry for the fake model's command, which reads a listed file.
    @Test func eachSwitchChangesEveryPipedCase() async throws {
        let sweeps = try await Self.sweeps.value
        let off = try #require(sweeps["off"])
        let instruction = try #require(sweeps["stdin-instruction"])
        let noListing = try #require(sweeps["stdin-no-listing"])
        let lint = try #require(sweeps["stdin-lint"])
        #expect(off.piped.count == 16 * Self.runs)
        var unchanged: [String] = []
        for key in off.piped.sorted() {
            let before = try #require(off.outcomes[key])
            let instructed = instruction.outcomes[key]?.prompts.first
            if instructed == before.prompts.first || instructed?.contains(PromptText.stdinRule) != true {
                unchanged.append("instruction: \(key.label)")
            }
            if (before.listingCounts.first ?? 0) > 0, noListing.outcomes[key]?.listingCounts.first != 0 {
                unchanged.append("no-listing: \(key.label)")
            }
            if off.readsListedFile.contains(key) {
                let retried = lint.outcomes[key]?.prompts.count ?? 0
                if retried != before.prompts.count + 1 { unchanged.append("lint: \(key.label)") }
            }
        }
        #expect(unchanged.isEmpty)
        #expect(off.readsListedFile.intersection(off.piped).count == off.piped.count)
    }

    // MARK: no false alarm on the stdin cases' own answers

    /// The reference commands of the 16 stdin cases read their input on
    /// standard input, so `stdinLint` must not report them.
    @Test func theStdinCasesReferencesPassTheRule() async throws {
        let cases = try EvalCase.load(Self.root.appending(path: "Evals/dev-context.jsonl")).filter { $0.stdin != nil }
        #expect(cases.count == 16)
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        let settings = try EvalSettings.load(path: Self.configPath("stdin-lint"))
        let runner = EvalCaseRunner(factory: EvalTestSupport.factory(settings, responder: ScriptedResponder(["ls"])), fixtures: fixtures)
        var linter = CommandLinter(checksSyntax: false)
        linter.features = settings.config.features
        var flagged: [String] = []
        for run in 0..<Self.runs {
            let perturbation = EvalPerturbation.make(run: run, seed: settings.config.perturbSeed, fixture: settings.config.fixture)
            for testCase in cases {
                let context = runner.context(for: testCase, perturbation: perturbation)
                #expect(context.hasPipedInput)
                let references = ([testCase.reference] + (testCase.references ?? []).map(Optional.some)).compactMap { $0 }
                for (index, reference) in references.enumerated() {
                    let issues = await linter.validate(reference, context: context)
                    if issues.contains(where: { $0.message.hasSuffix("but the input is piped in") }) {
                        flagged.append("\(testCase.id) run \(run) reference \(index)")
                    }
                }
            }
        }
        #expect(flagged.isEmpty)
    }
}
