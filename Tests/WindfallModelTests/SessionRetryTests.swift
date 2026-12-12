import Foundation
import FoundationModels
import Testing
import WindfallKit
@testable import WindfallModel

/// A fake model behind the generator's responder. It keeps one transcript
/// per `CommandSession`, as a live session holds its turns, and records what
/// every call receives with the transcript the session held before it.
/// Answers come from a script whose last command repeats. With `turnError`
/// set, every same-session turn throws it instead of answering.
final class FakeSessionModel: @unchecked Sendable {
    struct Received {
        var call: ModelCall
        /// The session's transcript before the call: its instructions, then
        /// every earlier prompt and answer. A call without a session has its
        /// instructions alone.
        var transcript: [String]
    }

    private let lock = NSLock()
    private var script: [String]
    private var transcripts: [ObjectIdentifier: [String]] = [:]
    private var calls: [Received] = []
    private var error: (any Error)?

    init(_ script: [String]) { self.script = script }

    var received: [Received] { lock.withLock { calls } }

    /// Makes every later same-session turn throw `error`; nil lets them answer.
    func failTurns(with error: (any Error)?) { lock.withLock { self.error = error } }

    var responder: OnDeviceGenerator.Responder {
        { call in try self.answer(call) }
    }

    func answer(_ call: ModelCall) throws -> RawDraft {
        try lock.withLock {
            let id = call.session.map(ObjectIdentifier.init)
            let transcript = id.flatMap { transcripts[$0] } ?? [call.instructions]
            calls.append(Received(call: call, transcript: transcript))
            if call.sessionUse == .continues, let error { throw error }
            let command = script.count > 1 ? script.removeFirst() : (script.first ?? "echo widget-done")
            if let id { transcripts[id] = transcript + [call.prompt, command] }
            return RawDraft(command: command, explanation: "Says done.")
        }
    }
}

/// `HarnessFeatures.sessionRetry` in the generator (Evals/experiments/session-retry.md,
/// check N3): the first attempt, the same-session turn, the three fallbacks,
/// a second retry, the Ctrl-G fix, and the session's own turn logic. The
/// requests, examples and commands are made up for the test.
@Suite struct SessionRetryTests {
    static let examples = [
        Recipe(request: "make the widget report", command: "echo widget-report", tags: ["text"], risk: .safe),
        Recipe(request: "count the widget lines", command: "wc -l widget-notes.txt", tags: ["text"], risk: .safe),
        Recipe(request: "show the widget folder", command: "ls widget-folder", tags: ["files"], risk: .safe),
    ]
    static let context = ShellContext(cwd: "/Users/me/widgets", shell: "/bin/zsh", osVersion: "macOS 27.2.0",
                                      dirListing: ["widget-notes.txt", "widget-folder/"])
    static let fixContext = ShellContext(cwd: "/Users/me/widgets", shell: "/bin/zsh", osVersion: "macOS 27.2.0",
                                         lastCommand: "echo broken --flag", lastExitStatus: 1,
                                         stdinExcerpt: "echo: unknown option --flag")
    static let issue = ValidationIssue(severity: .error, message: "bad flag", fixHint: "drop it")

    static var on: HarnessFeatures {
        var features = HarnessFeatures.baseline
        features.sessionRetry = true
        return features
    }

    static func generator(_ features: HarnessFeatures, _ fake: FakeSessionModel, name: String = "on-device") -> OnDeviceGenerator {
        var generator = OnDeviceGenerator(budget: 100_000, counter: CharacterCounter(), contextSize: { 4096 })
        generator.name = name
        generator.builder.features = features
        generator.responder = fake.responder
        return generator
    }

    static func request(context: ShellContext = context, examples: [Recipe] = examples) -> GenerationRequest {
        GenerationRequest(request: "make the widget summary", context: context, examples: examples)
    }

    /// The retry the agent asks for after `proposal`: its command and an
    /// error as feedback, and its session.
    static func retry(after proposal: Proposal, base: GenerationRequest = request()) -> GenerationRequest {
        var next = base
        next.previousCommand = proposal.command
        next.feedback = [issue]
        next.session = proposal.session
        return next
    }

    static func describe(_ options: GenerationOptions) -> String { String(describing: options) }

    // MARK: the first attempt

    /// The first attempt is the switch-off call, in a session the proposal keeps.
    @Test func theFirstAttemptIsTheSwitchOffCallInAKeptSession() async throws {
        let onModel = FakeSessionModel(["echo first"])
        let offModel = FakeSessionModel(["echo first"])
        let onProposal = try await Self.generator(Self.on, onModel).propose(Self.request())
        let offProposal = try await Self.generator(.baseline, offModel).propose(Self.request())
        let on = try #require(onModel.received.first?.call)
        let off = try #require(offModel.received.first?.call)
        #expect(on.instructions == off.instructions && on.prompt == off.prompt)
        #expect(on.tokenCount == off.tokenCount && on.contextSize == off.contextSize)
        #expect(on.examplesUsed == off.examplesUsed && on.listingCount == off.listingCount && on.labelledExamples == off.labelledExamples)
        #expect(Self.describe(on.options) == Self.describe(off.options))
        #expect(on.sessionUse == .opens)
        let session = try #require(on.session)
        #expect(onProposal.session == SessionHandle(session))
        #expect(session.turns == [SessionTurn(prompt: on.prompt, draft: RawDraft(command: "echo first", explanation: "Says done."))])
        #expect(session.owner == "system on-device")
        #expect(off.session == nil && off.sessionUse == nil && offProposal.session == nil)
        var plain = onProposal
        plain.session = nil
        #expect(plain == offProposal)
    }

    // MARK: the turn

    /// The retry is the next turn of the first attempt's session: the feedback
    /// alone as the prompt, with the first call's instructions, options and examples.
    @Test func theRetryIsTheNextTurnWithTheFeedbackAlone() async throws {
        let model = FakeSessionModel(["echo first", "echo second"])
        let generator = Self.generator(Self.on, model)
        let first = try await generator.propose(Self.request())
        let second = try await generator.propose(Self.retry(after: first))
        let received = model.received
        #expect(received.count == 2)
        let opening = received[0].call
        let turn = received[1].call
        let feedback = PromptText.feedback(previous: "echo first", issues: [Self.issue])
        #expect(turn.sessionUse == .continues)
        #expect(turn.session === opening.session)
        #expect(turn.prompt == feedback)
        #expect(turn.prompt.hasPrefix("Your previous command was: echo first\n"))
        #expect(turn.instructions == opening.instructions)
        #expect(Self.describe(turn.options) == Self.describe(opening.options))
        #expect(turn.labelledExamples == opening.labelledExamples && turn.examplesUsed == opening.examplesUsed)
        #expect(turn.tokenCount == feedback.count)
        #expect(received[1].transcript == [opening.instructions, opening.prompt, "echo first"])
        #expect(second.command == "echo second")
        #expect(second.examplesUsed == first.examplesUsed)
        #expect(second.session == first.session)

        // The switch-off retry sends the same feedback after the request line.
        let offModel = FakeSessionModel(["echo first"])
        _ = try await Self.generator(.baseline, offModel).propose(Self.retry(after: first))
        let fresh = try #require(offModel.received.first?.call)
        #expect(fresh.prompt.hasSuffix("\n\n" + turn.prompt))
        #expect(fresh.session == nil)
    }

    /// A second retry, when the policy allows one, is the third turn of the same session.
    @Test func aSecondRetryIsTheThirdTurn() async throws {
        let model = FakeSessionModel(["echo first", "echo second", "echo third"])
        let generator = Self.generator(Self.on, model)
        let first = try await generator.propose(Self.request())
        let second = try await generator.propose(Self.retry(after: first))
        let third = try await generator.propose(Self.retry(after: second))
        let received = model.received
        #expect(received.map(\.call.sessionUse) == [.opens, .continues, .continues])
        #expect(received[2].call.session === received[0].call.session)
        #expect(received[2].call.prompt == PromptText.feedback(previous: "echo second", issues: [Self.issue]))
        #expect(received[2].transcript == [received[0].call.instructions, received[0].call.prompt, "echo first",
                                           received[1].call.prompt, "echo second"])
        #expect(third.command == "echo third" && third.session == first.session)
    }

    /// The turn keeps the first call's schema and instructions even when the
    /// retry request brings other examples (as broadRetry's re-query does).
    @Test func theTurnKeepsTheFirstCallsSchema() async throws {
        var features = Self.on
        features.exampleChoice = true
        let model = FakeSessionModel(["echo first", "echo second"])
        let generator = Self.generator(features, model)
        let first = try await generator.propose(Self.request())
        _ = try await generator.propose(Self.retry(after: first, base: Self.request(examples: [Self.examples[2]])))
        let received = model.received
        #expect(received[0].call.labelledExamples == Self.examples)
        #expect(received[1].call.labelledExamples == Self.examples)
        #expect(received[1].call.instructions == received[0].call.instructions)
    }

    /// Under untrustedInPrompt the turn sends the delimited feedback that the
    /// switch-off retry puts after its shell data and request line.
    @Test func theTurnSendsTheFeedbackTheFreshRetryEndsWith() async throws {
        for untrusted in [false, true] {
            var features = Self.on
            features.untrustedInPrompt = untrusted
            var offFeatures = HarnessFeatures.baseline
            offFeatures.untrustedInPrompt = untrusted
            let model = FakeSessionModel(["echo <first>", "echo second"])
            let generator = Self.generator(features, model)
            let first = try await generator.propose(Self.request())
            _ = try await generator.propose(Self.retry(after: first))
            let turn = model.received[1].call
            let offModel = FakeSessionModel(["echo widget-x"])
            _ = try await Self.generator(offFeatures, offModel).propose(Self.retry(after: first))
            #expect(try #require(offModel.received.first).call.prompt.hasSuffix("\n\n" + turn.prompt))
            #expect(turn.prompt == generator.builder.retryFeedback(for: Self.retry(after: first)))
            #expect(turn.prompt.contains("echo &lt;first&gt;") == untrusted)
        }
    }

    /// The Ctrl-G fix is a command proposal like any other: its retry is the next turn.
    @Test func theFixRetryIsTheNextTurn() async throws {
        let model = FakeSessionModel(["echo fixed --wrong", "echo fixed"])
        let generator = Self.generator(Self.on, model)
        let base = Self.request(context: Self.fixContext)
        let first = try await generator.propose(base)
        _ = try await generator.propose(Self.retry(after: first, base: base))
        let received = model.received
        #expect(received[0].call.instructions.contains("last command: echo broken --flag (exit 1)"))
        #expect(received[0].call.sessionUse == .opens)
        #expect(received[1].call.sessionUse == .continues)
        #expect(received[1].call.prompt == PromptText.feedback(previous: "echo fixed --wrong", issues: [Self.issue]))
    }

    // MARK: the fallbacks

    /// A turn the session reports does not fit falls back to the switch-off
    /// retry, in a fresh session that the next retry continues.
    @Test(arguments: [true, false])
    func aFullContextFallsBackToTheFreshRetry(sdkError: Bool) async throws {
        let full: any Error = sdkError
            ? LanguageModelError.contextSizeExceeded(.init(contextSize: 4096, tokenCount: 5000, debugDescription: "full"))
            : WindfallModelError.contextSizeExceeded
        let model = FakeSessionModel(["echo first", "echo second", "echo third"])
        let generator = Self.generator(Self.on, model)
        let first = try await generator.propose(Self.request())
        model.failTurns(with: full)
        let second = try await generator.propose(Self.retry(after: first))
        var received = model.received
        #expect(received.map(\.call.sessionUse) == [.opens, .continues, .fallback(.contextFull)])
        let fallback = received[2].call
        let offModel = FakeSessionModel(["echo widget-x"])
        _ = try await Self.generator(.baseline, offModel).propose(Self.retry(after: first))
        let fresh = try #require(offModel.received.first?.call)
        #expect(fallback.instructions == fresh.instructions && fallback.prompt == fresh.prompt)
        #expect(fallback.tokenCount == fresh.tokenCount && Self.describe(fallback.options) == Self.describe(fresh.options))
        #expect(fallback.session !== first.session?.object as? CommandSession)
        #expect(received[2].transcript == [fallback.instructions])
        #expect(second.command == "echo second")
        #expect(second.session == fallback.session.map { SessionHandle($0) })

        model.failTurns(with: nil)
        _ = try await generator.propose(Self.retry(after: second))
        received = model.received
        #expect(received[3].call.sessionUse == .continues)
        #expect(received[3].call.session === fallback.session)
        #expect(received[3].transcript == [fallback.instructions, fallback.prompt, "echo second"])
    }

    struct Broken: Error {}

    /// Another error that comes before any answer falls back too: a rate
    /// limit, concurrent requests or a model that is not available, as the
    /// SDK throws them or as windfall maps them.
    @Test func anotherErrorBeforeAnsweringFallsBack() async throws {
        let errors: [any Error] = [
            WindfallModelError.rateLimited, WindfallModelError.modelUnavailable(.modelNotReady),
            LanguageModelError.rateLimited(.init(resetDate: nil, debugDescription: "busy")),
            LanguageModelSession.Error.concurrentRequests,
            SystemLanguageModel.Error.assetsUnavailable(.init(debugDescription: "not yet")),
        ]
        for error in errors {
            let model = FakeSessionModel(["echo first", "echo second"])
            let generator = Self.generator(Self.on, model)
            let first = try await generator.propose(Self.request())
            model.failTurns(with: error)
            let second = try await generator.propose(Self.retry(after: first))
            #expect(model.received.map(\.call.sessionUse) == [.opens, .continues, .fallback(.sessionError)], "\(error)")
            #expect(second.command == "echo second")
        }
    }

    /// An error that can come after the model answered, or of a kind that
    /// does not say it came before, ends the retry as the switch-off retry's
    /// error would: no fallback, and the same error goes up.
    @Test func anErrorThatCanFollowAnAnswerIsNoFallback() async throws {
        let errors: [any Error] = [
            GeneratedContent.ParsingError(rawContent: "no json", debugDescription: "Failed to parse generated content."),
            LanguageModelError.refusal(.init(explanation: "no", debugDescription: "refused")),
            LanguageModelError.guardrailViolation(.init(debugDescription: "blocked")),
            LanguageModelError.timeout(.init(debugDescription: "slow")),
            WindfallModelError.refusal, WindfallModelError.guardrailViolation, WindfallModelError.unsupportedLanguage,
            WindfallModelError.generic("Failed to parse generated content."), WindfallModelError.malformedResponse("odd"),
            Broken(),
        ]
        for error in errors {
            let model = FakeSessionModel(["echo first", "echo second"])
            let generator = Self.generator(Self.on, model)
            let first = try await generator.propose(Self.request())
            model.failTurns(with: error)
            await #expect(throws: WindfallModelError.from(error)) { _ = try await generator.propose(Self.retry(after: first)) }
            #expect(model.received.map(\.call.sessionUse) == [.opens, .continues], "\(error)")
        }
    }

    final class Stranger: Sendable {}

    /// A retry after an attempt from another model or endpoint, or with no
    /// session this generator made, goes to a fresh session.
    @Test func aSessionFromAnotherGeneratorIsNotContinued() async throws {
        let other = FakeSessionModel(["echo first"])
        let fromOther = try await Self.generator(Self.on, other, name: "fm/elsewhere").propose(Self.request())
        var custom = Self.generator(Self.on, other)
        custom.model = .custom(SystemLanguageModel.default)
        custom.responder = other.responder
        let fromCustom = try await custom.propose(Self.request())
        #expect((fromCustom.session?.object as? CommandSession)?.owner == "custom on-device")
        var noSession = fromOther
        noSession.session = nil
        var stranger = fromOther
        stranger.session = SessionHandle(Stranger())
        for previous in [fromOther, fromCustom, noSession, stranger] {
            let model = FakeSessionModel(["echo second"])
            let proposal = try await Self.generator(Self.on, model).propose(Self.retry(after: previous))
            let call = try #require(model.received.first?.call)
            #expect(model.received.count == 1)
            #expect(call.sessionUse == .fallback(.otherModel))
            #expect(call.prompt.hasPrefix("request: make the widget summary\n\nYour previous command was: echo first"))
            #expect(proposal.session == call.session.map { SessionHandle($0) })
        }
    }

    /// A cancelled turn (the time limit) is no fallback: the error goes up.
    @Test func aCancelledTurnIsNoFallback() async throws {
        let model = FakeSessionModel(["echo first"])
        let generator = Self.generator(Self.on, model)
        let first = try await generator.propose(Self.request())
        model.failTurns(with: CancellationError())
        await #expect(throws: (any Error).self) { _ = try await generator.propose(Self.retry(after: first)) }
        #expect(model.received.map(\.call.sessionUse) == [.opens, .continues])
    }

    /// An answer is no fallback, even an empty command: the retry fails as
    /// the switch-off retry with an empty command does.
    @Test func anEmptyAnswerIsNoFallback() async throws {
        let model = FakeSessionModel(["echo first", "  "])
        let generator = Self.generator(Self.on, model)
        let first = try await generator.propose(Self.request())
        await #expect(throws: WindfallModelError.malformedResponse("empty command")) {
            _ = try await generator.propose(Self.retry(after: first))
        }
        #expect(model.received.map(\.call.sessionUse) == [.opens, .continues])
    }

    /// With the switch off a session on the request changes nothing.
    @Test func withTheSwitchOffASessionOnTheRequestIsIgnored() async throws {
        let onModel = FakeSessionModel(["echo first"])
        let first = try await Self.generator(Self.on, onModel).propose(Self.request())
        var plain = Self.retry(after: first)
        plain.session = nil
        let withSession = FakeSessionModel(["echo second"])
        let without = FakeSessionModel(["echo second"])
        let a = try await Self.generator(.baseline, withSession).propose(Self.retry(after: first))
        let b = try await Self.generator(.baseline, without).propose(plain)
        let callA = try #require(withSession.received.first?.call)
        let callB = try #require(without.received.first?.call)
        #expect(callA.instructions == callB.instructions && callA.prompt == callB.prompt)
        #expect(callA.session == nil && callA.sessionUse == nil && a.session == nil)
        #expect(a == b)
    }

    // MARK: the session's own turn logic

    final class FakeLive: Sendable {
        let id = UUID()
    }

    /// Turns answered elsewhere (the eval's cache) are sent again, in order,
    /// before the next turn reaches the model, and only once.
    @Test func recordedTurnsAreReplayedOnceBeforeTheNextTurn() async throws {
        let opening = ModelCall(instructions: "be brief", prompt: "first prompt", options: GenerationOptions(), tokenCount: 1,
                                contextSize: 4096, examplesUsed: [], listingCount: 0)
        let session = CommandSession(owner: "system on-device", opening: opening)
        session.record(prompt: "first prompt", draft: RawDraft(command: "echo widget-1", explanation: "e"))
        session.record(prompt: "second prompt", draft: RawDraft(command: "echo widget-2", explanation: "e"))
        let opened = Box(0)
        let sent = Box<[String]>([])
        let checked = Box<[Int]>([])
        func turn(_ prompt: String, answers: [String: String]) async throws -> RawDraft {
            try await session.respond(
                prompt,
                open: { opened.with { $0 += 1 }; return FakeLive() },
                check: { history, _ in checked.with { $0.append(history.count) } },
                send: { _, prompt in
                    sent.with { $0.append(prompt) }
                    return SessionAnswer(draft: RawDraft(command: answers[prompt] ?? "echo new", explanation: "e"),
                                         usage: SessionUsage(cachedTokenCount: prompt.count, totalTokenCount: 3))
                },
                usage: { _ in SessionUsage(cachedTokenCount: 7, totalTokenCount: 9) }
            )
        }
        let answers = ["first prompt": "echo widget-1", "second prompt": "echo widget-2"]
        let third = try await turn("third prompt", answers: answers)
        #expect(third.command == "echo new")
        #expect(opened.current == 1)
        #expect(sent.current == ["first prompt", "second prompt", "third prompt"])
        #expect(checked.current == [0, 1, 2])
        #expect(!session.replayDiverged)
        // The call's own counts are the last response's; the session's are the session's.
        #expect(session.lastUsage == SessionUsage(cachedTokenCount: "third prompt".count, totalTokenCount: 3))
        #expect(session.lastSessionUsage == SessionUsage(cachedTokenCount: 7, totalTokenCount: 9))
        session.record(prompt: "third prompt", draft: third)
        _ = try await turn("fourth prompt", answers: answers)
        #expect(opened.current == 1)
        #expect(sent.current == ["first prompt", "second prompt", "third prompt", "fourth prompt"])

        // A replay that gets another answer marks the session.
        let other = CommandSession(owner: "system on-device", opening: opening)
        other.record(prompt: "first prompt", draft: RawDraft(command: "echo widget-1", explanation: "e"))
        _ = try await other.respond(
            "second prompt", open: { FakeLive() }, check: { _, _ in },
            send: { _, _ in SessionAnswer(draft: RawDraft(command: "echo other", explanation: "e"), usage: nil) }, usage: { _ in nil }
        )
        #expect(other.replayDiverged)
        #expect(other.lastUsage == nil && other.lastSessionUsage == nil)

        // A call that fails leaves no counts behind from the one before it.
        struct Failed: Error {}
        await #expect(throws: Failed.self) {
            _ = try await session.respond(
                "fifth prompt", open: { FakeLive() }, check: { _, _ in },
                send: { _, _ in throw Failed() }, usage: { _ in SessionUsage(cachedTokenCount: 1, totalTokenCount: 1) }
            )
        }
        #expect(session.lastUsage == nil && session.lastSessionUsage == nil)
    }

    /// On a custom model the live responder sends a call with a session
    /// through that session, and the model's check sees the transcript
    /// before the turn. The check refuses, so no session opens and no model runs.
    @Test func theLiveResponderChecksTheTranscriptBeforeATurn() async throws {
        struct Refused: Error {}
        let seen = Box<[String]>([])
        let model = SessionModel.custom(SystemLanguageModel.default) { instructions, prompt, cap in
            seen.with { $0.append("\(instructions)|\(prompt)|\(cap ?? -1)") }
            throw Refused()
        }
        let opening = ModelCall(instructions: "be brief", prompt: "first prompt", options: GenerationOptions(maximumResponseTokens: 300),
                                tokenCount: 1, contextSize: 4096, examplesUsed: [], listingCount: 0)
        let session = CommandSession(owner: "custom lab", opening: opening)
        session.record(prompt: "first prompt", draft: RawDraft(command: "echo widget-1", explanation: "Says one."))
        var turn = opening
        turn.prompt = "the feedback"
        turn.session = session
        turn.sessionUse = .continues
        await #expect(throws: Refused.self) { _ = try await OnDeviceGenerator.responder(for: model)(turn) }
        #expect(seen.current == ["be brief|first prompt|300"])
        #expect(SessionModel.transcriptText(session.turns, prompt: "the feedback") == "first prompt\n\necho widget-1\nSays one.\n\nthe feedback")
        #expect(SessionModel.transcriptText([], prompt: "only") == "only")
    }
}
