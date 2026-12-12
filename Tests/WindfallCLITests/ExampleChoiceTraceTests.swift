import Foundation
import FoundationModels
import Testing
import WindfallKit
@testable import WindfallModel
import WindfallRecall
@testable import WindfallCLI

/// A responder that records each call and answers from a script of commands
/// and choices; the last answer repeats once the script runs out. Like the
/// live one, it gives a choice only when the call labels examples, unless
/// `alwaysChooses` is set.
struct ChoosingResponder: Sendable {
    let calls = Box<[ModelCall]>([])
    let script: Box<[(command: String, choice: String)]>
    var alwaysChooses = false

    init(_ answers: [(command: String, choice: String)], alwaysChooses: Bool = false) {
        script = Box(answers)
        self.alwaysChooses = alwaysChooses
    }

    var responder: OnDeviceGenerator.Responder {
        let calls = calls
        let script = script
        let always = alwaysChooses
        return { call in
            calls.with { $0.append(call) }
            let answer = script.with { $0.count > 1 ? $0.removeFirst() : ($0.first ?? (command: "ls", choice: "none")) }
            let asked = always || !call.labelledExamples.isEmpty
            return RawDraft(command: answer.command, explanation: "does it", basedOnExample: asked ? answer.choice : nil)
        }
    }
}

/// The trace, the case result, the response cache and the run fingerprint
/// under `exampleChoice` (Evals/experiments/example-choice.md), and the
/// experiment's config. The case and recipes are made up for the test.
@Suite struct ExampleChoiceTraceTests {
    typealias S = EvalTestSupport

    static let testCase = EvalCase(id: "x-files-001", category: "files", request: "find big files here", cwdFixture: "plain",
                                   acceptAny: [#"^ls -lS$"#], rejectAll: [], expectedRisk: .safe)

    static func runner(_ fixtures: EvalFixtures, _ responder: ChoosingResponder, on: Bool,
                       recipes: [Recipe] = S.recipes) throws -> EvalCaseRunner {
        let settings = try S.settings { $0.features.exampleChoice = on }
        return EvalCaseRunner(factory: factory(settings, responder, recipes: recipes), fixtures: fixtures)
    }

    static func factory(_ settings: EvalSettings, _ responder: ChoosingResponder, recipes: [Recipe] = S.recipes,
                        cache: ResponseCache? = nil) -> EvalAgentFactory {
        EvalAgentFactory(
            settings: settings, retriever: BM25Retriever(recipes: recipes, parameters: settings.bm25), recorder: EvalRecorder(),
            live: responder.responder, liveText: { _ in throw CancellationError() }, cache: cache,
            counter: EstimatedTokenCounter(), contextSize: { 4096 }, validator: ScriptedValidator(), escalation: settings.escalation
        )
    }

    // MARK: trace and result

    /// Each attempt's choice is traced with the command of the example it
    /// names, and the result holds the final attempt's. The retry is asked too.
    @Test func eachAttemptsChoiceIsTracedAndTheFinalOneIsTheResults() async throws {
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        let responder = ChoosingResponder([(command: "ls bad", choice: "2"), (command: "ls -lS", choice: "none")])
        let (result, records) = try await Self.runner(fixtures, responder, on: true)
            .run(Self.testCase, perturbation: .pinned(.init()))
        let calls = responder.calls.current
        #expect(calls.count == 2)
        #expect(calls.allSatisfy { $0.labelledExamples.count >= 2 })
        #expect(records.map(\.final) == [false, true])
        #expect(records.map(\.basedOnExample) == ["2", "none"])
        #expect(records[0].basedOnExampleCommand == calls[0].labelledExamples[1].command)
        #expect(records[1].basedOnExampleCommand == nil)
        #expect(result.command == "ls -lS")
        #expect(result.basedOnExample == "none")
        let row = String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
        #expect(row.contains(#""basedOnExample":"none""#))
    }

    @Test func theFinalAttemptsNumberIsTheResults() async throws {
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        let responder = ChoosingResponder([(command: "ls -lS", choice: "1")])
        let (result, records) = try await Self.runner(fixtures, responder, on: true)
            .run(Self.testCase, perturbation: .pinned(.init()))
        let call = try #require(responder.calls.current.first)
        #expect(records.count == 1)
        #expect(records[0].basedOnExample == "1")
        #expect(records[0].basedOnExampleCommand == call.labelledExamples[0].command)
        #expect(result.basedOnExample == "1")
    }

    /// With the switch off, or with no example in the prompt, the call asks
    /// for no choice, and the trace and result have no field for it, even
    /// when a fake answers one.
    @Test(arguments: [false, true])
    func withoutAChoiceTheFieldsAreAbsent(on: Bool) async throws {
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        let responder = ChoosingResponder([(command: "ls -lS", choice: "1")], alwaysChooses: true)
        // On, with no recipe to retrieve; off, with the usual ones.
        let (result, records) = try await Self.runner(fixtures, responder, on: on, recipes: on ? [] : S.recipes)
            .run(Self.testCase, perturbation: .pinned(.init()))
        #expect(responder.calls.current.allSatisfy { $0.labelledExamples.isEmpty })
        #expect(records.allSatisfy { $0.basedOnExample == nil && $0.basedOnExampleCommand == nil })
        #expect(result.basedOnExample == nil)
        #expect(!String(decoding: try TraceWriter.data(records), as: UTF8.self).contains("basedOnExample"))
        #expect(!String(decoding: try JSONEncoder().encode(result), as: UTF8.self).contains("basedOnExample"))
    }

    /// A responder that reads canned content the way the live one reads the
    /// model's answer: as `CommandDraft` for an ordinary call, and with
    /// `ExampleChoice.draft(from:)` for a call that labels examples.
    static func decoding(_ json: String, calls: Box<[ModelCall]>) -> OnDeviceGenerator.Responder {
        { call in
            calls.with { $0.append(call) }
            let content = try GeneratedContent(json: json)
            guard !call.labelledExamples.isEmpty else {
                let draft = try CommandDraft(content)
                return RawDraft(command: draft.command, explanation: draft.explanation)
            }
            return try ExampleChoice.draft(from: content)
        }
    }

    /// An answer with a good command and no choice that can be read keeps
    /// its command with the switch on, as with the switch off. The trace
    /// marks the choice unreadable, and the result has no choice.
    @Test(arguments: [false, true])
    func anUnreadableChoiceKeepsTheCommand(on: Bool) async throws {
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        let calls = Box<[ModelCall]>([])
        let settings = try S.settings { $0.features.exampleChoice = on }
        let factory = EvalAgentFactory(
            settings: settings, retriever: BM25Retriever(recipes: S.recipes, parameters: settings.bm25), recorder: EvalRecorder(),
            live: Self.decoding(#"{"command": "ls -lS", "explanation": "Lists files by size."}"#, calls: calls),
            liveText: { _ in throw CancellationError() }, counter: EstimatedTokenCounter(), contextSize: { 4096 },
            validator: ScriptedValidator(), escalation: settings.escalation
        )
        let (result, records) = await EvalCaseRunner(factory: factory, fixtures: fixtures)
            .run(Self.testCase, perturbation: .pinned(.init()))
        #expect(calls.current.count == 1)
        #expect(calls.current.allSatisfy { $0.labelledExamples.isEmpty == !on })
        #expect(result.command == "ls -lS")
        #expect(result.passed)
        #expect(result.basedOnExample == nil)
        #expect(records.count == 1 && records.allSatisfy { $0.final && $0.basedOnExample == nil && $0.basedOnExampleCommand == nil })
        let trace = String(decoding: try TraceWriter.data(records), as: UTF8.self)
        #expect(trace.contains(#""basedOnExampleUnreadable":true"#) == on)
        #expect(!trace.contains(#""basedOnExample":"#) && !trace.contains(#""basedOnExampleCommand":"#))
    }

    // MARK: the response cache

    static func call(labelled count: Int) -> ModelCall {
        ModelCall(instructions: "i", prompt: "p", options: SamplingSettings.standard.generationOptions(), tokenCount: 1,
                  contextSize: 4096, examplesUsed: Array(S.recipes.prefix(count)), listingCount: 0,
                  labelledExamples: Array(S.recipes.prefix(count)))
    }

    /// A call with the choice keys on its own schema; one without keys as before.
    @Test func theCacheKeyTellsAChoiceCallFromAnOrdinaryOne() throws {
        let cache = ResponseCache(directory: URL(fileURLWithPath: "/nonexistent"), osBuild: "b", modelVariant: "m")
        var ordinary = Self.call(labelled: 2)
        ordinary.labelledExamples = []
        #expect(ResponseCache.schemaSHA256(for: ordinary) == ResponseCache.schemaSHA256)
        let keys = try [ordinary, Self.call(labelled: 1), Self.call(labelled: 2), Self.call(labelled: 3), Self.call(labelled: 4)]
            .map { try #require(cache.key(for: $0, sampling: .standard)) }
        #expect(Set(keys).count == keys.count)
        for count in 1...4 {
            #expect(ResponseCache.schemaSHA256(for: Self.call(labelled: count)) == EvalHash.sha256(ExampleChoice.schemaJSON(count: count)))
        }
    }

    /// A cached answer replays its choice, and the trace records it on a hit.
    @Test func aCachedChoiceIsReplayed() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wf-choice-cache-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = ResponseCache(directory: folder, osBuild: "b", modelVariant: "m")
        let live = ChoosingResponder([(command: "ls -lS", choice: "2")])
        let recorder = EvalRecorder()
        let responder = EvalResponder.make(live: live.responder, cache: cache, sampling: .standard, recorder: recorder)
        let call = Self.call(labelled: 3)
        recorder.begin()
        let first = try await responder(call)
        let second = try await responder(call)
        #expect(live.calls.current.count == 1)
        #expect(first == second)
        #expect(second.basedOnExample == "2")
        recorder.attempted(generator: "on-device", command: second.command, error: nil, seconds: 0)
        let traced = try #require(recorder.finish().attempts.last?.call)
        #expect(traced.cache == "hit")
        #expect(traced.basedOnExample == "2")
        #expect(traced.basedOnExampleCommand == S.recipes[1].command)
    }

    // MARK: the run fingerprint

    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// The response schema hash an ordinary run recorded at 3ec6c3a, before the switch existed.
    static let schemaBeforeTheSwitch = "39021504746d825c9e827bed10cff4131962fa3475e0e4c37c55eb314c5f8b65"

    @Test func theFingerprintsSchemaHashMovesOnlyWithTheSwitch() throws {
        let production = try EvalSettings.load(path: Self.root.appending(path: "Evals/experiments/configs/items-8-9/production.json").path)
        let on = try EvalSettings.load(path: Self.root.appending(path: "Evals/experiments/configs/example-choice/on.json").path)
        #expect(ResponseCache.schemaSHA256 == Self.schemaBeforeTheSwitch)
        #expect(EvalFingerprint.responseSchemaSHA256(production.config) == Self.schemaBeforeTheSwitch)
        #expect(EvalFingerprint.responseSchemaSHA256(EvalSettings.standard.config) == Self.schemaBeforeTheSwitch)
        #expect(EvalFingerprint.responseSchemaSHA256(on.config) != Self.schemaBeforeTheSwitch)
        var none = on.config
        none.examples = 0
        #expect(EvalFingerprint.responseSchemaSHA256(none) == Self.schemaBeforeTheSwitch)
        #expect(on.sha256 != production.sha256)
    }

    // MARK: the experiment's configs

    /// on.json is production.json with every switch written out and
    /// exampleChoice on; off.json the same with it off. Both are frozen as
    /// measured, so they leave out the switches added since, which decode as false.
    @Test func theConfigsWriteOutEverySwitch() throws {
        let production = try EvalSettings.load(path: Self.root.appending(path: "Evals/experiments/configs/items-8-9/production.json").path)
let addedSinceMeasurement: Set<String> = [
            "strictTldrLibrary", "sessionRetry", "offTopicEcho", "requestOutcome",
            "dryRunFeedback", "confidenceEscalation", "probeStep",
        ]
        for (name, value) in [("on", true), ("off", false)] {
            let url = Self.root.appending(path: "Evals/experiments/configs/example-choice/\(name).json")
            let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            #expect(Array(object.keys) == ["features"])
            let features = try #require(object["features"] as? [String: Bool])
            #expect(Set(features.keys).union(addedSinceMeasurement) == Set(HarnessFeatures.fieldNames))
            #expect(Set(features.keys).isDisjoint(with: addedSinceMeasurement))
            let settings = try EvalSettings.load(path: url.path)
            var expected = production.config
            expected.features.exampleChoice = value
            #expect(settings.config == expected)
            #expect(settings.config.features.enabled == (value ? ["redactSecrets", "exampleChoice"] : ["redactSecrets"]))
        }
    }
}
