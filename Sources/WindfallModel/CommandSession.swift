import Foundation
import FoundationModels
import WindfallKit

// Roadmap item 24, first part: the retry as a second turn of the first
// attempt's session (`HarnessFeatures.sessionRetry`, pre-registered in
// Evals/experiments/session-retry.md). With the switch off none of this is
// used: every call opens a session of its own and drops it.

/// How a command call uses a model session under `HarnessFeatures.sessionRetry`.
public enum SessionUse: Sendable, Hashable {
    /// A first attempt. It opens a session that a retry can continue.
    case opens
    /// A retry sent as the next turn of the session of the attempt it follows.
    case continues
    /// A retry sent to a fresh session, the call the switch-off retry makes,
    /// for this reason. That session can be continued like a first attempt's.
    case fallback(SessionFallback)

    /// The name the eval's trace gives it: "opened", "turn" or "fallback".
    public var name: String {
        switch self {
        case .opens: "opened"
        case .continues: "turn"
        case .fallback: "fallback"
        }
    }

    /// The reason of a fallback, nil otherwise.
    public var fallback: SessionFallback? {
        if case .fallback(let reason) = self { return reason }
        return nil
    }
}

/// Why a retry went to a fresh session instead of the next turn.
public enum SessionFallback: String, Sendable, Hashable, CaseIterable {
    /// The session reported that the turn does not fit its context window.
    case contextFull = "context-full"
    /// The session reported another error that comes before any answer:
    /// the model is rate limited, busy with another request of the session,
    /// or not available.
    case sessionError = "session-error"
    /// The attempt came from another model or endpoint, or from no session
    /// this generator can continue.
    case otherModel = "other-model"

    /// The reason to fall back for an error the turn threw, or nil when the
    /// error does not show that it came before the model answered. A nil
    /// ends the retry with that error, as the same error ends the
    /// switch-off retry.
    ///
    /// Only these fall back: the context window is full (`contextFull`),
    /// and a rate limit, concurrent requests in the session or a model that
    /// is not available (`sessionError`), as the SDK throws them or as
    /// `WindfallModelError` maps them. An answer that cannot be read into
    /// the schema, a refusal, a guardrail violation (the SDK does not say
    /// whether it blocked the prompt or the answer), a time-out and any
    /// other error do not.
    public static func reason(for error: any Error) -> SessionFallback? {
        switch error {
        case let error as LanguageModelError:
            switch error {
            case .contextSizeExceeded: return .contextFull
            case .rateLimited: return .sessionError
            default: return nil
            }
        case let error as LanguageModelSession.Error:
            return error == .concurrentRequests ? .sessionError : nil
        case let error as SystemLanguageModel.Error:
            switch error {
            case .assetsUnavailable: return .sessionError
            @unknown default: return nil
            }
        case let error as WindfallModelError:
            switch error {
            case .contextSizeExceeded: return .contextFull
            case .rateLimited, .modelUnavailable: return .sessionError
            default: return nil
            }
        default:
            return nil
        }
    }
}

/// Token counts the SDK reports for a response (`Response.usage`) or for a
/// session (`LanguageModelSession.usage`).
public struct SessionUsage: Sendable, Hashable, Codable {
    /// `input.cachedTokenCount`: input tokens the model did not process again.
    public var cachedTokenCount: Int
    /// `totalTokenCount`: input and output tokens.
    public var totalTokenCount: Int

    public init(cachedTokenCount: Int, totalTokenCount: Int) {
        self.cachedTokenCount = cachedTokenCount
        self.totalTokenCount = totalTokenCount
    }

    /// The counts in `usage`, or nil when its input count is 0. The SDK
    /// counts the output tokens of a streamed answer by itself, so an input
    /// count of 0 means the model reported no usage, and the total would
    /// hold the output alone.
    init?(_ usage: LanguageModelSession.Usage) {
        guard usage.input.totalTokenCount > 0 else { return nil }
        self.init(cachedTokenCount: usage.input.cachedTokenCount, totalTokenCount: usage.totalTokenCount)
    }
}

/// A response's draft, with the token counts the SDK reports for that
/// response alone, nil when it reports none.
struct SessionAnswer: Sendable {
    var draft: RawDraft
    var usage: SessionUsage?
}

/// One turn of a session: the prompt sent and the answer that came back.
public struct SessionTurn: Sendable, Hashable {
    public var prompt: String
    public var draft: RawDraft

    public init(prompt: String, draft: RawDraft) {
        self.prompt = prompt
        self.draft = draft
    }
}

/// A command session that a retry can continue (`HarnessFeatures.sessionRetry`).
///
/// `OnDeviceGenerator` makes one for each first attempt and each fallback,
/// from the call that opens it, and records the prompt and answer of every
/// turn. The live responder opens the model session on the first call that
/// reaches the model and keeps it for the next turn. An answer can also come
/// from elsewhere, such as the eval's response cache. The next turn that
/// reaches the model then first sends the recorded turns the model session
/// lacks, in order, and sets `replayDiverged` when an answer differs from
/// the recorded one, so the eval stores nothing more for that session and
/// marks its turns in the trace (`sessionReplayDiverged`).
public final class CommandSession: @unchecked Sendable {
    /// The generator that opened it: its model kind and name. A retry from
    /// any other generator does not continue it.
    public let owner: String
    /// The call that opened it, without a session. Every turn keeps its
    /// instructions, its options and its schema (`labelledExamples`).
    public let opening: ModelCall

    private let lock = NSLock()
    private var recorded: [SessionTurn] = []
    /// The model session, a `LanguageModelSession` outside tests.
    private var live: (any AnyObject & Sendable)?
    private var liveTurns = 0
    private var diverged = false
    private var callUsage: SessionUsage?
    private var sessionUsage: SessionUsage?

    public init(owner: String, opening: ModelCall) {
        var opening = opening
        opening.session = nil
        opening.sessionUse = nil
        self.owner = owner
        self.opening = opening
    }

    /// The turns so far, the opening one first.
    public var turns: [SessionTurn] { lock.withLock { recorded } }

    /// True once a replayed turn got another answer than the one recorded.
    public var replayDiverged: Bool { lock.withLock { diverged } }

    /// The counts the SDK reported for the last call that reached the model,
    /// that response's own (`Response.usage`), without earlier turns or the
    /// turns it sent again first. Nil before such a call, while one runs,
    /// after one that failed, and when the SDK reports no input count.
    public var lastUsage: SessionUsage? { lock.withLock { callUsage } }

    /// The session's counts after that call (`LanguageModelSession.usage`),
    /// which add up every response of the model session: the earlier turns
    /// and any recorded turns sent again. Nil as `lastUsage` is.
    public var lastSessionUsage: SessionUsage? { lock.withLock { sessionUsage } }

    /// Sets what the SDK reported for a call that reached the model and for
    /// its session after it.
    func reported(call: SessionUsage?, session: SessionUsage?) {
        lock.withLock {
            callUsage = call
            sessionUsage = session
        }
    }

    /// Records a turn's prompt and answer, wherever the answer came from.
    public func record(prompt: String, draft: RawDraft) {
        lock.withLock { recorded.append(SessionTurn(prompt: prompt, draft: draft)) }
    }

    /// Sends `call.prompt` as the next turn on `model`, with the opening's
    /// schema and options, after opening the model session and sending any
    /// recorded turns it lacks. On a custom model its check runs before each
    /// of these sends, and a refusal stops the call before a session opens.
    /// The caller records the answer.
    func respond(_ call: ModelCall, on model: SessionModel) async throws -> RawDraft {
        let opening = opening
        return try await respond(
            call.prompt,
            open: { model.openSession(instructions: opening.instructions) },
            check: { history, prompt in
                try await model.checkTurn(instructions: opening.instructions, history: history, prompt: prompt,
                                          maximumResponseTokens: opening.options.maximumResponseTokens)
            },
            send: { session, prompt in
                try await model.respond(in: session, prompt: prompt, options: opening.options,
                                        exampleChoices: opening.labelledExamples.count)
            },
            usage: { model.usage(of: $0) }
        )
    }

    /// The turn logic of `respond(_:on:)` over any model session, so a test
    /// can pass a fake one. `check` gets the turns before a prompt and the
    /// prompt, before that prompt is sent. `send` answers with that
    /// response's own counts, `usage` gives the session's.
    func respond<Live: AnyObject & Sendable>(
        _ prompt: String,
        open: () -> Live,
        check: ([SessionTurn], String) async throws -> Void,
        send: (Live, String) async throws -> SessionAnswer,
        usage: (Live) -> SessionUsage?
    ) async throws -> RawDraft {
        let (existing, history, held) = lock.withLock {
            callUsage = nil
            sessionUsage = nil
            return (live as? Live, recorded, liveTurns)
        }
        var session = existing
        func opened() -> Live {
            if let session { return session }
            let fresh = open()
            session = fresh
            lock.withLock {
                live = fresh
                liveTurns = 0
            }
            return fresh
        }
        var sent = existing == nil ? 0 : min(held, history.count)
        while sent < history.count {
            let turn = history[sent]
            try await check(Array(history.prefix(sent)), turn.prompt)
            let answer = try await send(opened(), turn.prompt)
            sent += 1
            lock.withLock {
                liveTurns = sent
                if answer.draft != turn.draft { diverged = true }
            }
        }
        try await check(history, prompt)
        let current = opened()
        let answer = try await send(current, prompt)
        let total = usage(current)
        lock.withLock {
            liveTurns = history.count + 1
            callUsage = answer.usage
            sessionUsage = total
        }
        return answer.draft
    }
}
