import Foundation
import FoundationModels
import Testing
import WindfallApp
import WindfallKit
@testable import WindfallModel
import WindfallRecall
@testable import WindfallRisk
@testable import WindfallCLI

/// Check N2 of Evals/experiments/session-retry.md: with `sessionRetry` on
/// and a fake model, for every dev case and perturbed runs 0 to 2, the first
/// attempt is byte-identical to the switch off; every retry is a second turn
/// of the first attempt's session whose prompt is the feedback text alone;
/// the fallback fires when the fake reports the context full, and is then the
/// switch-off retry byte for byte; and the cache key tells a same-session
/// retry from a fresh one.
///
/// The cases run the way the eval runs them: each case's eval context, the
/// eval's agent with Evals/experiments/configs/items-8-9/production.json
/// (off) and Evals/experiments/configs/session-retry/on.json (on), the
/// bundled library and the real linter without the syntax check, on a
/// 4096-token window. The fake (`SessionFake`) keeps a transcript for each
/// session and records what each turn receives. Each config is swept with
/// one answer and with a first answer that lint reports in every context
/// (`PromptDumpTests.Script`), so every case-run also sends a retry; and with
/// the usual token estimate and one that counts three times as many tokens,
/// so the budget trims. A third sweep has the switch on and every turn
/// reporting the context full.
///
/// With `WINDFALL_SESSION_RETRY_N2_OUT` set, `counts` writes the counts the
/// checks rest on. Nothing here prints a request, a context, a prompt or a
/// command; a failure names case ids only.
@Suite("Session retry: N2")
struct SessionRetryN2Tests {
    typealias Dump = PromptDumpTests
    typealias CaseRun = ExampleChoiceN2Tests.CaseRun
    static let runs = 3
    static let window = 4096
    static let cases = 160

    struct Outcome: Sendable {
        var received: [SessionFake.Received]
        var records: [AttemptRecord]
        var result: EvalResult
        var calls: [ModelCall] { received.map(\.call) }
    }

    enum Arm: String, CaseIterable, Sendable {
        case off, on, full
    }

    struct SweepKey: Hashable, Sendable {
        var arm: Arm
        var script: Dump.Script
        var perToken: Double
        var label: String { "\(arm.rawValue) \(script.rawValue) \(perToken)" }
    }

    static let full = LanguageModelError.contextSizeExceeded(.init(contextSize: 4096, tokenCount: 9000, debugDescription: "full"))

    static let sweeps = Task { try await computeSweeps() }

    static func computeSweeps() async throws -> [SweepKey: [CaseRun: Outcome]] {
        let cases = try Dump.devFiles.flatMap { try EvalCase.load(Dump.root.appending(path: $0)) }
        let library = RecipeStore.loadDirectory(Dump.root.appending(path: "Sources/WindfallRecall/Recipes", directoryHint: .isDirectory),
                                                warn: { _ in })
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        let off = try EvalSettings.load(path: Dump.root.appending(path: Dump.productionConfig).path)
        let on = try EvalSettings.load(path: Dump.root.appending(path: "Evals/experiments/configs/session-retry/on.json").path)
        var keys: [SweepKey] = []
        for script in Dump.Script.allCases {
            for perToken in Dump.counters {
                keys.append(SweepKey(arm: .off, script: script, perToken: perToken))
                keys.append(SweepKey(arm: .on, script: script, perToken: perToken))
            }
        }
        for perToken in Dump.counters { keys.append(SweepKey(arm: .full, script: .retries, perToken: perToken)) }
        return try await withThrowingTaskGroup(of: (SweepKey, [CaseRun: Outcome]).self) { group in
            for key in keys {
                group.addTask {
                    (key, await sweep(key.arm == .off ? off : on, key: key, cases: cases, fixtures: fixtures, library: library))
                }
            }
            var out: [SweepKey: [CaseRun: Outcome]] = [:]
            for try await (key, outcomes) in group { out[key] = outcomes }
            return out
        }
    }

    static func sweep(_ settings: EvalSettings, key: SweepKey, cases: [EvalCase], fixtures: EvalFixtures,
                      library: [Recipe]) async -> [CaseRun: Outcome] {
        let retriever = BM25Retriever(recipes: library, parameters: settings.bm25)
        let counter = EstimatedTokenCounter(charactersPerToken: key.perToken)
        func factory(_ responder: @escaping OnDeviceGenerator.Responder) -> EvalAgentFactory {
            EvalAgentFactory(
                settings: settings, retriever: retriever, recorder: EvalRecorder(), live: responder,
                liveText: { _ in throw CancellationError() },
                counter: counter, contextSize: { window }, validator: CommandLinter(checksSyntax: false),
                escalation: settings.escalation
            )
        }
        let probe = EvalCaseRunner(factory: factory(ScriptedResponder(["ls"]).responder), fixtures: fixtures)
        var outcomes: [CaseRun: Outcome] = [:]
        for run in 0..<runs {
            let perturbation = EvalPerturbation.make(run: run, seed: settings.config.perturbSeed, fixture: settings.config.fixture)
            for testCase in cases {
                let context = probe.context(for: testCase, perturbation: perturbation)
                let fake = SessionFake(key.script.commands(Dump.firstFile(context.dirListing) ?? "input.txt"),
                                       turnError: key.arm == .full ? full : nil)
                let (result, records) = await EvalCaseRunner(factory: factory(fake.responder), fixtures: fixtures)
                    .run(testCase, perturbation: perturbation)
                outcomes[CaseRun(id: testCase.id, run: run)] = Outcome(received: fake.received, records: records, result: result)
            }
        }
        return outcomes
    }

    /// The fields of a call the model and the cache see, so two calls compare byte for byte.
    static func fields(_ call: ModelCall, _ settings: SamplingSettings = .standard) -> [String] {
        [call.instructions, call.prompt, String(describing: call.options), String(call.tokenCount), String(call.contextSize),
         call.examplesUsed.map(\.command).joined(separator: "\n"), String(call.listingCount),
         call.labelledExamples.map(\.command).joined(separator: "\n"), Dump.cache.key(for: call, sampling: settings) ?? "-"]
    }

    /// The feedback the agent gave for an attempt, rebuilt from its trace line.
    static func feedback(after record: AttemptRecord) -> String? {
        guard let command = record.repairedCommand ?? record.command else { return nil }
        let issues = record.lintIssues.compactMap { issue in
            ValidationIssue.Severity(rawValue: issue.severity).map { ValidationIssue(severity: $0, message: issue.message, fixHint: issue.fixHint) }
        }
        return PromptText.feedback(previous: command, issues: issues)
    }

    static func outcomes(_ arm: Arm, _ script: Dump.Script, _ perToken: Double) async throws -> [CaseRun: Outcome] {
        try #require(try await sweeps.value[SweepKey(arm: arm, script: script, perToken: perToken)])
    }

    static func report(_ wrong: [String]) -> Comment {
        let ids = Set(wrong.map { String($0.split(separator: " ").first ?? "") }).sorted()
        return Comment(rawValue: "\(wrong.count) problems in \(ids.count) cases: \(ids.prefix(20).joined(separator: ", ")); first: \(wrong.sorted().prefix(5))")
    }

    // MARK: N2

    /// Every dev case-run of runs 0 to 2 was swept in every arm, with one
    /// call, or two with a retry; the context-full arm makes three.
    @Test func everyCaseRunIsCovered() async throws {
        let sweeps = try await Self.sweeps.value
        #expect(sweeps.count == 10)
        for (key, outcomes) in sweeps {
            #expect(outcomes.count == Self.cases * Self.runs, "\(key.label)")
            let calls = key.arm == .full ? 3 : key.script == .retries ? 2 : 1
            let other = outcomes.filter { $0.value.calls.count != calls }.keys.sorted().map(\.label)
            #expect(other.isEmpty, "\(key.label): \(other.count) case-runs with another number of calls: \(other.prefix(10))")
        }
    }

    /// The first attempt is the same call with the switch on, with or without
    /// a retry after it, and it opens the session the retry continues.
    @Test func theFirstAttemptIsByteIdentical() async throws {
        var wrong: [String] = []
        for script in Dump.Script.allCases {
            for perToken in Dump.counters {
                let off = try await Self.outcomes(.off, script, perToken)
                var arms = [try await Self.outcomes(.on, script, perToken)]
                if script == .retries { arms.append(try await Self.outcomes(.full, script, perToken)) }
                for on in arms {
                    for (key, outcome) in on {
                        guard let first = outcome.calls.first, let plain = off[key]?.calls.first else {
                            wrong.append("\(key.id) run \(key.run) no first call")
                            continue
                        }
                        if Self.fields(first) != Self.fields(plain) { wrong.append("\(key.id) run \(key.run) first call differs") }
                        if first.sessionUse != .opens || first.session == nil { wrong.append("\(key.id) run \(key.run) opens no session") }
                        if plain.session != nil || plain.sessionUse != nil { wrong.append("\(key.id) run \(key.run) off has a session") }
                        if outcome.records.first?.session != "opened" { wrong.append("\(key.id) run \(key.run) trace") }
                        if off[key]?.records.contains(where: { $0.session != nil || $0.cachedTokenCount != nil }) == true {
                            wrong.append("\(key.id) run \(key.run) off trace has session fields")
                        }
                    }
                }
            }
        }
        #expect(wrong.isEmpty, Self.report(wrong))
    }

    /// Every retry is the second turn of the first attempt's session, its
    /// prompt the feedback alone, which the switch-off retry ends with; the
    /// instructions, options and schema are the first call's. The final
    /// command and verdict are the switch-off ones, since the fake answers the same.
    @Test func everyRetryIsASecondTurnWithTheFeedbackAlone() async throws {
        var wrong: [String] = []
        for perToken in Dump.counters {
            let off = try await Self.outcomes(.off, .retries, perToken)
            let on = try await Self.outcomes(.on, .retries, perToken)
            for (key, outcome) in on {
                let id = "\(key.id) run \(key.run)"
                guard outcome.calls.count == 2, let plain = off[key], plain.calls.count == 2, outcome.records.count == 2 else {
                    wrong.append("\(id) calls")
                    continue
                }
                let first = outcome.calls[0]
                let turn = outcome.calls[1]
                if turn.sessionUse != .continues || turn.session == nil || turn.session !== first.session { wrong.append("\(id) not a turn") }
                if outcome.received[1].transcript != [first.instructions, first.prompt, outcome.records[0].rawCommand ?? "-"] {
                    wrong.append("\(id) not the second turn")
                }
                if turn.prompt != Self.feedback(after: outcome.records[0]) { wrong.append("\(id) prompt is not the feedback") }
                if !turn.prompt.hasPrefix("Your previous command was: ") { wrong.append("\(id) prompt start") }
                if !plain.calls[1].prompt.hasSuffix("\n\n" + turn.prompt) { wrong.append("\(id) not what the fresh retry ends with") }
                if turn.instructions != first.instructions { wrong.append("\(id) instructions") }
                if String(describing: turn.options) != String(describing: first.options) { wrong.append("\(id) options") }
                if turn.labelledExamples != first.labelledExamples || turn.examplesUsed != first.examplesUsed { wrong.append("\(id) schema") }
                if outcome.records.map(\.session) != ["opened", "turn"] { wrong.append("\(id) trace") }
                if outcome.records[1].prompt != turn.prompt { wrong.append("\(id) traced prompt") }
                if outcome.result.command != plain.result.command || outcome.result.verdict != plain.result.verdict {
                    wrong.append("\(id) result")
                }
            }
        }
        #expect(wrong.isEmpty, Self.report(wrong))
    }

    /// When the fake reports the context full on every turn, every retry
    /// falls back to the switch-off retry, byte for byte, and says why.
    @Test func theFallbackFiresWhenTheContextIsFull() async throws {
        var wrong: [String] = []
        for perToken in Dump.counters {
            let off = try await Self.outcomes(.off, .retries, perToken)
            let full = try await Self.outcomes(.full, .retries, perToken)
            for (key, outcome) in full {
                let id = "\(key.id) run \(key.run)"
                guard outcome.calls.count == 3, let plain = off[key], plain.calls.count == 2, outcome.records.count == 2 else {
                    wrong.append("\(id) calls")
                    continue
                }
                let uses = outcome.calls.map(\.sessionUse)
                if uses != [.opens, .continues, .fallback(.contextFull)] { wrong.append("\(id) uses") }
                let fallback = outcome.calls[2]
                if Self.fields(fallback) != Self.fields(plain.calls[1]) { wrong.append("\(id) fallback is not the fresh retry") }
                if fallback.session == nil || fallback.session === outcome.calls[0].session { wrong.append("\(id) fallback session") }
                if outcome.received[2].transcript != [fallback.instructions] { wrong.append("\(id) fallback not fresh") }
                let record = outcome.records[1]
                if record.session != "fallback" || record.sessionFallback != "context-full" || record.sessionError == nil {
                    wrong.append("\(id) trace")
                }
                if outcome.result.command != plain.result.command { wrong.append("\(id) result") }
            }
        }
        #expect(wrong.isEmpty, Self.report(wrong))
    }

    /// The cache key of a same-session retry differs from the fresh retry's
    /// of the same case-run and from every fresh call's key, while a first
    /// attempt and a fallback key as their switch-off calls.
    @Test func theCacheKeyTellsASameSessionRetryFromAFreshOne() async throws {
        var wrong: [String] = []
        var turnKeys: Set<String> = []
        var freshKeys: Set<String> = []
        for perToken in Dump.counters {
            let off = try await Self.outcomes(.off, .retries, perToken)
            let on = try await Self.outcomes(.on, .retries, perToken)
            let full = try await Self.outcomes(.full, .retries, perToken)
            for (key, outcome) in on {
                let id = "\(key.id) run \(key.run)"
                guard outcome.calls.count == 2, let plain = off[key], plain.calls.count == 2 else { continue }
                guard let turn = Dump.cache.key(for: outcome.calls[1], sampling: .standard),
                      let fresh = Dump.cache.key(for: plain.calls[1], sampling: .standard),
                      let first = Dump.cache.key(for: outcome.calls[0], sampling: .standard) else {
                    wrong.append("\(id) a key is missing")
                    continue
                }
                if turn == fresh || turn == first { wrong.append("\(id) turn key equals a fresh one") }
                if first != Dump.cache.key(for: plain.calls[0], sampling: .standard) { wrong.append("\(id) first key") }
                if let fell = full[key]?.calls.last, Dump.cache.key(for: fell, sampling: .standard) != fresh { wrong.append("\(id) fallback key") }
                turnKeys.insert(turn)
                freshKeys.insert(fresh)
                freshKeys.insert(first)
            }
        }
        #expect(wrong.isEmpty, Self.report(wrong))
        #expect(turnKeys.isDisjoint(with: freshKeys))
    }

    /// The counts the checks rest on, written when `WINDFALL_SESSION_RETRY_N2_OUT` is set.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["WINDFALL_SESSION_RETRY_N2_OUT"] != nil))
    func counts() async throws {
        let output = try #require(ProcessInfo.processInfo.environment["WINDFALL_SESSION_RETRY_N2_OUT"])
        let sweeps = try await Self.sweeps.value
        var lines: [String] = []
        for key in sweeps.keys.sorted(by: { $0.label < $1.label }) {
            let outcomes = try #require(sweeps[key])
            let records = outcomes.values.flatMap(\.records)
            let uses = Dictionary(grouping: records.compactMap(\.session), by: { $0 }).mapValues(\.count)
            let reasons = Dictionary(grouping: records.compactMap(\.sessionFallback), by: { $0 }).mapValues(\.count)
            lines.append("\(key.label): cases \(Set(outcomes.keys.map(\.id)).count), case-runs \(outcomes.count), "
                + "calls \(outcomes.values.map(\.calls.count).reduce(0, +)), attempts \(records.count), "
                + "opened \(uses["opened"] ?? 0), turns \(uses["turn"] ?? 0), fallbacks \(uses["fallback"] ?? 0)"
                + (reasons.isEmpty ? "" : " (" + reasons.keys.sorted().map { "\($0) \(reasons[$0] ?? 0)" }.joined(separator: ", ") + ")"))
        }
        try (lines.joined(separator: "\n") + "\n").write(toFile: output, atomically: true, encoding: .utf8)
    }
}
