import Foundation
import FoundationModels
import Testing
import WindfallApp
import WindfallKit
@testable import WindfallModel
import WindfallRecall
import WindfallRisk
@testable import WindfallCLI

/// A fake model for the eval's responder that keeps one transcript per
/// `CommandSession`, as a live session holds its turns, and records what
/// every call receives with the transcript its session held before it.
/// `answer` picks each command from the call and the number of calls before
/// it. With `turnError` set, every same-session turn throws it instead; with
/// `usage` set, every call that answers reports those counts on its session.
final class SessionFake: @unchecked Sendable {
    struct Received {
        var call: ModelCall
        /// The session's instructions, then every earlier prompt and answer.
        var transcript: [String]
    }

    private let lock = NSLock()
    private let answer: @Sendable (ModelCall, Int) -> String
    private let turnError: (any Error & Sendable)?
    private let usage: SessionUsage?
    private var transcripts: [ObjectIdentifier: [String]] = [:]
    private var calls: [Received] = []

    init(turnError: (any Error & Sendable)? = nil, usage: SessionUsage? = nil, answer: @escaping @Sendable (ModelCall, Int) -> String) {
        self.answer = answer
        self.turnError = turnError
        self.usage = usage
    }

    /// Answers `script` in order; its last command repeats.
    convenience init(_ script: [String], turnError: (any Error & Sendable)? = nil, usage: SessionUsage? = nil) {
        self.init(turnError: turnError, usage: usage) { _, index in script[min(index, script.count - 1)] }
    }

    var received: [Received] { lock.withLock { calls } }

    var responder: OnDeviceGenerator.Responder {
        { call in try self.respond(call) }
    }

    func respond(_ call: ModelCall) throws -> RawDraft {
        try lock.withLock {
            let id = call.session.map(ObjectIdentifier.init)
            let transcript = id.flatMap { transcripts[$0] } ?? [call.instructions]
            let index = calls.count
            calls.append(Received(call: call, transcript: transcript))
            if call.sessionUse == .continues, let turnError { throw turnError }
            let command = answer(call, index)
            if let id { transcripts[id] = transcript + [call.prompt, command] }
            call.session?.reported(call: usage, session: usage)
            return RawDraft(command: command, explanation: "does it")
        }
    }
}

/// The eval under `HarnessFeatures.sessionRetry` (Evals/experiments/session-retry.md,
/// check N3): the trace fields, the response cache, the run fingerprint and
/// the experiment's config. The case and recipes are made up for the test.
@Suite struct SessionRetryTraceTests {
    typealias S = EvalTestSupport

    static let testCase = EvalCase(id: "x-widget-001", category: "files", request: "size up the widget folder", cwdFixture: "plain",
                                   acceptAny: [#"^du -sh widget-folder$"#], rejectAll: [], expectedRisk: .safe)
    static let full = LanguageModelError.contextSizeExceeded(.init(contextSize: 4096, tokenCount: 5000, debugDescription: "full"))

    static func factory(_ fake: SessionFake, on: Bool, cache: ResponseCache? = nil, maxRetries: Int = 1) throws -> EvalAgentFactory {
        let settings = try S.settings {
            $0.features.sessionRetry = on
            $0.retry.maxRetries = maxRetries
        }
        return EvalAgentFactory(
            settings: settings, retriever: BM25Retriever(recipes: S.recipes, parameters: settings.bm25), recorder: EvalRecorder(),
            live: fake.responder, liveText: { _ in throw CancellationError() }, cache: cache,
            counter: EstimatedTokenCounter(), contextSize: { 4096 }, validator: ScriptedValidator(), escalation: settings.escalation
        )
    }

    static func run(_ fake: SessionFake, on: Bool, cache: ResponseCache? = nil,
                    maxRetries: Int = 1) async throws -> (EvalResult, [AttemptRecord]) {
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        return await EvalCaseRunner(factory: try factory(fake, on: on, cache: cache, maxRetries: maxRetries), fixtures: fixtures)
            .run(Self.testCase, perturbation: .pinned(.init()))
    }

    static func trace(_ records: [AttemptRecord]) throws -> String {
        String(decoding: try TraceWriter.data(records), as: UTF8.self)
    }

    static let newKeys = [#""session":"#, #""sessionFallback":"#, #""sessionError":"#, #""cachedTokenCount":"#, #""totalTokenCount":"#,
                          #""sessionCachedTokenCount":"#, #""sessionTotalTokenCount":"#, #""sessionReplayDiverged":"#]

    // MARK: the trace

    /// Each attempt says how it used its session, with the SDK's counts.
    @Test func theTraceSaysWhichAttemptWasATurn() async throws {
        let fake = SessionFake(["du bad widget-folder", "du bad -k widget-folder", "du -sh widget-folder"], usage: SessionUsage(cachedTokenCount: 12, totalTokenCount: 40))
        let (result, records) = try await Self.run(fake, on: true, maxRetries: 2)
        #expect(records.map(\.session) == ["opened", "turn", "turn"])
        #expect(records.allSatisfy { $0.sessionFallback == nil && $0.sessionError == nil })
        #expect(records.allSatisfy { $0.cachedTokenCount == 12 && $0.totalTokenCount == 40 })
        #expect(records[1].prompt == PromptText.feedback(previous: "du bad widget-folder", issues: [S.badIssue]))
        #expect(records[2].prompt == PromptText.feedback(previous: "du bad -k widget-folder", issues: [S.badIssue]))
        #expect(records[1].instructions == records[0].instructions && records[2].instructions == records[0].instructions)
        #expect(result.command == "du -sh widget-folder" && result.passed)
        #expect(result.attempts == 3 && result.modelCalls == 3)
        let received = fake.received
        #expect(received[2].transcript == [records[0].instructions, records[0].prompt, "du bad widget-folder", records[1].prompt, "du bad -k widget-folder"])
        let trace = try Self.trace(records)
        #expect(trace.contains(#""session":"turn""#) && trace.contains(#""cachedTokenCount":12"#))
    }

    /// With the switch off the calls carry no session and the trace has none of the new fields.
    @Test func withTheSwitchOffTheTraceHasNoSessionFields() async throws {
        let fake = SessionFake(["du bad widget-folder", "du -sh widget-folder"], usage: SessionUsage(cachedTokenCount: 12, totalTokenCount: 40))
        let (result, records) = try await Self.run(fake, on: false)
        #expect(fake.received.allSatisfy { $0.call.session == nil && $0.call.sessionUse == nil })
        #expect(records.count == 2 && records.allSatisfy { $0.session == nil && $0.cachedTokenCount == nil })
        let trace = try Self.trace(records)
        #expect(!Self.newKeys.contains { trace.contains($0) })
        #expect(result.modelCalls == 2)
    }

    /// A fallback is traced with its reason and the failed turn's error; the
    /// turn's time is model time, and the turn counts as a model call.
    @Test func aFallbackIsTracedWithTheTurnsError() async throws {
        let fake = SessionFake(["du bad widget-folder", "du -sh widget-folder"], turnError: Self.full)
        let (result, records) = try await Self.run(fake, on: true)
        #expect(fake.received.map(\.call.sessionUse) == [.opens, .continues, .fallback(.contextFull)])
        #expect(records.map(\.session) == ["opened", "fallback"])
        #expect(records[1].sessionFallback == "context-full")
        #expect(records[1].sessionError == WindfallModelError.contextSizeExceeded.localizedDescription)
        #expect(records[1].prompt == fake.received[2].call.prompt)
        #expect(records[1].prompt?.hasPrefix("request: size up the widget folder\n\n") == true)
        #expect(result.command == "du -sh widget-folder" && result.modelCalls == 3)
        let trace = try Self.trace(records)
        #expect(trace.contains(#""sessionFallback":"context-full""#))
    }

    /// Another error before any answer, such as a rate limit, is a
    /// session-error fallback.
    @Test func aRateLimitedTurnIsASessionError() async throws {
        let fake = SessionFake(["du bad widget-folder", "du -sh widget-folder"], turnError: WindfallModelError.rateLimited)
        let (_, records) = try await Self.run(fake, on: true)
        #expect(records.map(\.session) == ["opened", "fallback"])
        #expect(records[1].sessionFallback == "session-error")
        #expect(records[1].sessionError == WindfallModelError.rateLimited.localizedDescription)
    }

    /// An error that can come after an answer, such as a guardrail
    /// violation, is no fallback: the retry fails with it, after the two
    /// calls the switch-off arm makes, and the turn is traced with its error.
    @Test func aGuardrailOnTheTurnIsNoFallback() async throws {
        let fake = SessionFake(["du bad widget-folder", "du -sh widget-folder"], turnError: WindfallModelError.guardrailViolation)
        let (result, records) = try await Self.run(fake, on: true)
        #expect(fake.received.map(\.call.sessionUse) == [.opens, .continues])
        #expect(records.map(\.session) == ["opened", "turn"])
        #expect(records.allSatisfy { $0.sessionFallback == nil && $0.sessionError == nil })
        #expect(records[1].error == WindfallModelError.guardrailViolation.localizedDescription)
        #expect(result.modelCalls == 2 && result.command == "du bad widget-folder" && !result.passed)
    }

    /// The recorder folds a failed turn into the fallback that follows it,
    /// and only then: the fallback's model time counts both calls.
    @Test func theFallbackKeepsTheFailedTurnsTime() throws {
        let recorder = EvalRecorder()
        recorder.begin()
        func call(_ use: SessionUse, error: String?, seconds: Double) -> EvalRecorder.Call {
            var call = EvalRecorder.Call(instructions: "i", prompt: "p", tokenCount: 1, contextSize: 4096, examples: 0, listing: 0,
                                         raw: nil, error: error, rawContent: nil, cache: "off", seconds: seconds)
            call.session = use.name
            call.sessionFallback = use.fallback?.rawValue
            return call
        }
        recorder.called(call(.continues, error: "full", seconds: 0.5))
        recorder.called(call(.fallback(.contextFull), error: nil, seconds: 1.25))
        recorder.attempted(generator: "on-device", command: "du -sh widget-folder", error: nil, seconds: 2)
        let traced = try #require(recorder.finish().attempts.last?.call)
        #expect(traced.sessionError == "full" && traced.failedTurnSeconds == 0.5)
        let records = AttemptRecord.records(for: recorder.finish(), testCase: Self.testCase, run: 0, configSHA256: "",
                                            finalCommand: "du -sh widget-folder", classifier: RiskClassifier())
        #expect(records[0].stages.generate == 1.75)
        #expect(records[0].stages.build == 0.25)

        // An other-model fallback sent no turn first.
        recorder.begin()
        recorder.called(call(.fallback(.otherModel), error: nil, seconds: 1))
        recorder.attempted(generator: "on-device", command: "du -sh widget-folder", error: nil, seconds: 1)
        #expect(try #require(recorder.finish().attempts.last?.call).sessionError == nil)
    }

    /// An attempt with no failed turn before it splits its time as at
    /// 4a256c1: the call's seconds are model time, the rest is build time.
    /// That holds with the switch off (no session fields) and for a plain
    /// same-session turn.
    @Test(arguments: [nil, SessionUse.continues, SessionUse.opens])
    func anAttemptWithoutAFailedTurnSplitsItsTimeAsBefore(use: SessionUse?) throws {
        let recorder = EvalRecorder()
        recorder.begin()
        var call = EvalRecorder.Call(instructions: "i", prompt: "p", tokenCount: 1, contextSize: 4096, examples: 0, listing: 0,
                                     raw: RawDraft(command: "du -sh widget-folder", explanation: "e"), error: nil, rawContent: nil,
                                     cache: "off", seconds: 1.25)
        call.session = use?.name
        recorder.called(call)
        recorder.attempted(generator: "on-device", command: "du -sh widget-folder", error: nil, seconds: 2)
        let records = AttemptRecord.records(for: recorder.finish(), testCase: Self.testCase, run: 0, configSHA256: "",
                                            finalCommand: "du -sh widget-folder", classifier: RiskClassifier())
        #expect(records.count == 1)
        #expect(records[0].stages.generate == 1.25)
        #expect(records[0].stages.build == 0.75)
    }

    // MARK: the response cache

    static func cache(_ folder: URL) -> ResponseCache { ResponseCache(directory: folder, osBuild: "b", modelVariant: "m") }

    static func folder() -> URL { FileManager.default.temporaryDirectory.appending(path: "wf-session-cache-\(UUID().uuidString)") }

    /// A first attempt and a fallback key as the switch-off call; a turn keys
    /// on its session's earlier turns, so it never shares an entry with a fresh call.
    @Test func theCacheKeyTellsATurnFromAFreshCall() throws {
        let cache = ResponseCache(directory: URL(fileURLWithPath: "/nonexistent"), osBuild: "b", modelVariant: "m")
        let plain = ModelCall(instructions: "i", prompt: "p", options: SamplingSettings.standard.generationOptions(), tokenCount: 1,
                              contextSize: 4096, examplesUsed: [], listingCount: 0)
        let session = CommandSession(owner: "system on-device", opening: plain)
        var opening = plain
        opening.session = session
        opening.sessionUse = .opens
        var fallback = plain
        fallback.session = session
        fallback.sessionUse = .fallback(.contextFull)
        let plainKey = try #require(cache.key(for: plain, sampling: .standard))
        #expect(cache.key(for: opening, sampling: .standard) == plainKey)
        #expect(cache.key(for: fallback, sampling: .standard) == plainKey)

        session.record(prompt: "p", draft: RawDraft(command: "du bad widget-folder", explanation: "e"))
        var turn = plain
        turn.prompt = "feedback"
        turn.session = session
        turn.sessionUse = .continues
        var freshFeedback = plain
        freshFeedback.prompt = "feedback"
        let turnKey = try #require(cache.key(for: turn, sampling: .standard))
        #expect(turnKey != plainKey)
        #expect(turnKey != cache.key(for: freshFeedback, sampling: .standard))

        // Another earlier answer is another transcript, so another key.
        let other = CommandSession(owner: "system on-device", opening: plain)
        other.record(prompt: "p", draft: RawDraft(command: "du worse widget-folder", explanation: "e"))
        turn.session = other
        #expect(cache.key(for: turn, sampling: .standard) != turnKey)
    }

    /// The model answers a turn and a fresh retry differently.
    static func twoAnswers(turnError: (any Error & Sendable)? = nil) -> SessionFake {
        SessionFake(turnError: turnError) { call, _ in
            if call.prompt.hasPrefix("Your previous command") { return "du -sh widget-folder" }   // a same-session turn
            return call.prompt.contains("Your previous command") ? "du -s widget-folder" : "du bad widget-folder"   // a fresh retry, a first attempt
        }
    }

    /// Replaying from the cache gives each kind of retry its own answer: a
    /// same-session retry never gets the fresh one, and a fresh retry never
    /// gets the same-session one.
    @Test func aReplayedRunGivesEachRetryItsOwnAnswer() async throws {
        let folder = Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = Self.cache(folder)
        let live = Self.twoAnswers()
        let (onLive, onLiveRecords) = try await Self.run(live, on: true, cache: cache)
        #expect(onLive.command == "du -sh widget-folder" && live.received.count == 2)
        #expect(onLiveRecords.map(\.cache) == ["miss", "miss"])

        let replay = Self.twoAnswers()
        let (onReplay, onReplayRecords) = try await Self.run(replay, on: true, cache: cache)
        #expect(replay.received.isEmpty)
        #expect(onReplay.command == "du -sh widget-folder")
        #expect(onReplayRecords.map(\.cache) == ["hit", "hit"])
        #expect(onReplayRecords.map(\.session) == ["opened", "turn"])

        // The switch-off run shares the first attempt's entry and asks the model for its fresh retry.
        let offLive = Self.twoAnswers()
        let (off, offRecords) = try await Self.run(offLive, on: false, cache: cache)
        #expect(offRecords.map(\.cache) == ["hit", "miss"])
        #expect(offLive.received.count == 1 && off.command == "du -s widget-folder")

        // Each replays its own retry.
        let offReplay = Self.twoAnswers()
        #expect(try await Self.run(offReplay, on: false, cache: cache).0.command == "du -s widget-folder")
        #expect(try await Self.run(offReplay, on: true, cache: cache).0.command == "du -sh widget-folder")
        #expect(offReplay.received.isEmpty)
    }

    /// A fallback is a fresh retry: it replays the switch-off retry's entry,
    /// never the same-session one.
    @Test func aFallbackReplaysTheFreshRetry() async throws {
        let folder = Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = Self.cache(folder)
        let (off, _) = try await Self.run(Self.twoAnswers(), on: false, cache: cache)
        #expect(off.command == "du -s widget-folder")
        let fallback = Self.twoAnswers(turnError: Self.full)
        let (fell, records) = try await Self.run(fallback, on: true, cache: cache)
        #expect(fallback.received.map(\.call.sessionUse) == [.continues])
        #expect(records.map(\.cache) == ["hit", "hit"])
        #expect(records.map(\.session) == ["opened", "fallback"])
        #expect(fell.command == "du -s widget-folder")
        #expect(fell.cacheHits == 2 && fell.modelCalls == 3)
    }

    /// A cached turn error replays as the same fallback.
    @Test func aCachedTurnErrorReplaysTheFallback() async throws {
        let folder = Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = Self.cache(folder)
        let live = SessionFake(["du bad widget-folder", "du -sh widget-folder"], turnError: Self.full)
        let (first, _) = try await Self.run(live, on: true, cache: cache)
        #expect(live.received.count == 3)
        let replay = SessionFake(["du bad widget-folder", "du -sh widget-folder"])
        let (second, records) = try await Self.run(replay, on: true, cache: cache)
        #expect(replay.received.isEmpty)
        #expect(records.map(\.session) == ["opened", "fallback"])
        #expect(records[1].sessionFallback == "context-full")
        #expect(second.command == first.command && second.cacheHits == 3)
    }

    // MARK: the run fingerprint and the config

    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static func fingerprint(_ settings: EvalSettings) async -> EvalFingerprint {
        await EvalFingerprint.collect(.init(
            evalFile: root.appending(path: "Evals/dev-traps.jsonl"), cases: [testCase],
            store: RecipeStore(bundled: S.recipes, personal: []), settings: settings,
            model: .available(contextSize: 4096, variant: "model"), generator: "on-device",
            perturbRuns: 3, cacheDirectory: nil, arguments: []
        ))
    }

    /// The fingerprint says when retries continue the session; its schema and
    /// template hashes cannot, since neither changes.
    @Test func theFingerprintTellsARunWithTheSwitchOn() async throws {
        let production = try EvalSettings.load(path: Self.root.appending(path: "Evals/experiments/configs/items-8-9/production.json").path)
        let on = try EvalSettings.load(path: Self.root.appending(path: "Evals/experiments/configs/session-retry/on.json").path)
        let off = await Self.fingerprint(production)
        let with = await Self.fingerprint(on)
        #expect(off.sessionRetry == nil && with.sessionRetry == true)
        #expect(off.responseSchemaSHA256 == with.responseSchemaSHA256 && off.promptTemplatesSHA256 == with.promptTemplatesSHA256)
        #expect(off.configSHA256 != with.configSHA256)
        #expect(EvalComparison.differences(off, with).contains { $0.hasPrefix("session retry: - -> true") })
        #expect(!String(decoding: try JSONEncoder().encode(off), as: UTF8.self).contains("sessionRetry"))
        #expect(String(decoding: try JSONEncoder().encode(with), as: UTF8.self).contains(#""sessionRetry":true"#))
        #expect(with.text().contains("sessionRetry") && !off.text().contains("sessionRetry"))
    }

    /// on.json is production.json with every switch written out and sessionRetry on.
    @Test func theConfigWritesOutEverySwitch() throws {
        let production = try EvalSettings.load(path: Self.root.appending(path: "Evals/experiments/configs/items-8-9/production.json").path)
        let url = Self.root.appending(path: "Evals/experiments/configs/session-retry/on.json")
        let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        #expect(Array(object.keys) == ["features"])
        let features = try #require(object["features"] as? [String: Bool])
let addedSinceMeasurement: Set<String> = [
            "strictTldrLibrary", "offTopicEcho", "requestOutcome", "dryRunFeedback", "confidenceEscalation", "probeStep",
        ]
        #expect(Set(features.keys).union(addedSinceMeasurement) == Set(HarnessFeatures.fieldNames))
        #expect(Set(features.keys).isDisjoint(with: addedSinceMeasurement))
        let settings = try EvalSettings.load(path: url.path)
        var expected = production.config
        expected.features.sessionRetry = true
        #expect(settings.config == expected)
        #expect(settings.config.features.enabled == ["redactSecrets", "sessionRetry"])
        #expect(!settings.config.features.exactMatchShortcut)
    }
}

extension EvalTestSupport {
    /// The issue `ScriptedValidator` reports for a command with "bad" in it.
    static let badIssue = ValidationIssue(severity: .error, message: "bad flag", fixHint: "drop it")
}
