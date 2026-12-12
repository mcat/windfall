import Foundation
import WindfallKit

// Roadmap item 24, first part: `HarnessFeatures.sessionRetry`
// (Evals/experiments/session-retry.md). With the switch off `propose` never
// comes here.
//
// With it on, every command proposal goes through a `CommandSession`:
// - a first attempt (a request without feedback) is the call the switch-off
//   path makes, in a session kept for the retry;
// - a retry is sent as the next turn of the session of the attempt it
//   follows (`GenerationRequest.session`, set by the agent): the prompt is the
//   feedback text the switch-off retry puts after the request line, alone
//   (`PromptBuilder.retryFeedback`), and the instructions, options and schema
//   are the ones that session opened with;
// - the retry falls back to the switch-off retry, in a fresh session that a
//   later retry can continue, when the turn cannot be sent: the session reports
//   that it does not fit the context window (`contextFull`) or reports another
//   error that comes before any answer, a rate limit, concurrent requests or
//   a model that is not available (`sessionError`), or the attempt came from
//   another model or endpoint (`otherModel`). `SessionFallback.reason(for:)`
//   decides. Any other error ends the retry as it would end the switch-off
//   retry: an answer that cannot be read, a refusal, a guardrail violation, a
//   time-out. So does a cancelled turn, the time limit's.
// An answer that came back is never a fallback, even an empty command.

extension OnDeviceGenerator {
    /// What a session records as its owner: the model kind and the generator's name.
    var sessionOwner: String { (model.isSystem ? "system " : "custom ") + name }

    /// `propose` under `sessionRetry`.
    func proposeInSession(_ request: GenerationRequest) async throws -> Proposal {
        guard request.previousCommand != nil || !request.feedback.isEmpty else {
            return try await proposeFresh(request, use: .opens)
        }
        guard let session = request.session?.object as? CommandSession, session.owner == sessionOwner else {
            return try await proposeFresh(request, use: .fallback(.otherModel))
        }
        let call = try await turnCall(in: session, for: request)
        let draft: RawDraft
        do {
            draft = try await responder(call)
        } catch {
            if Task.isCancelled || error is CancellationError { throw error }
            // Only an error that came before any answer falls back; any other ends the retry.
            guard let reason = SessionFallback.reason(for: error) else { throw error }
            return try await proposeFresh(request, use: .fallback(reason))
        }
        session.record(prompt: call.prompt, draft: draft)
        return try proposal(from: draft, examples: session.opening.examplesUsed, session: session)
    }

    /// The switch-off call for `request`, in a new session that a retry can continue.
    func proposeFresh(_ request: GenerationRequest, use: SessionUse) async throws -> Proposal {
        var call = try await commandCall(for: request)
        let session = CommandSession(owner: sessionOwner, opening: call)
        call.session = session
        call.sessionUse = use
        let draft = try await responder(call)
        session.record(prompt: call.prompt, draft: draft)
        return try proposal(from: draft, examples: call.examplesUsed, session: session)
    }

    /// The next turn of `session` for a retry: the opening call's
    /// instructions, options, schema, examples and listing, with the feedback
    /// alone as the prompt. The token count is the prompt's alone, by the
    /// builder's counter, and the context size the window read now.
    func turnCall(in session: CommandSession, for request: GenerationRequest) async throws -> ModelCall {
        var call = session.opening
        call.prompt = builder.retryFeedback(for: request)
        call.tokenCount = try await builder.counter.tokenCount(call.prompt)
        call.contextSize = contextSize()
        call.session = session
        call.sessionUse = .continues
        return call
    }
}
