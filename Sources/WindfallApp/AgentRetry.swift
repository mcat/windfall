import Foundation
import WindfallKit

// Roadmap item 14, broadRetry. With the switch off every function here gives
// the old behaviour: retry on the policy's severities, feed back the last
// attempt with the original examples, and let the retry replace the attempt.
//
// With it on:
// - a retryable warning also starts a retry: a relative path that does not
//   exist, or a placeholder the request did not contain (the advisor decides);
// - the retry's examples are retrieved again for the request plus the fix
//   hints, so a hint such as "use du -d 1" can bring in a du recipe. Only the
//   linter's own hints are used: the advisor's general hint for an unknown
//   command names no command, and its words ("installed", "macOS") retrieve
//   recipes about Homebrew and the OS version instead;
// - the better of the kept attempt and the retry wins: fewer errors first,
//   then fewer retryable warnings. On a full tie the earlier attempt stays.
//   Lint cannot tell tied attempts apart, and the first answer is the one the
//   model gave without being pushed by a warning that may be a false alarm
//   (a placeholder the user wants, or a path checked from another folder), so
//   a retry changes the answer only when lint says it is better;
// - unknown commands get a general hint (see `Agent.attempt`).

extension Agent {
    /// True when the attempt should be retried.
    func shouldRetry(_ attempt: Attempt, request: String) -> Bool {
        if retry.shouldRetry(attempt.issues) { return true }
        return features.broadRetry && retryableWarnings(attempt, request: request) > 0
    }

    /// The count the progress line shows: errors, plus retryable warnings under broadRetry.
    func retryCount(_ attempt: Attempt, request: String) -> Int {
        features.broadRetry ? attempt.errorCount + retryableWarnings(attempt, request: request) : attempt.errorCount
    }

    /// Warnings the advisor says are worth a retry. Zero without an advisor.
    func retryableWarnings(_ attempt: Attempt, request: String) -> Int {
        guard let advisor else { return 0 }
        return attempt.issues.filter { $0.severity == .warning && advisor.isRetryableWarning($0, request: request) }.count
    }

    /// The request for the retry after `attempt`. Under broadRetry its examples
    /// come from retrieval for the request plus the linter's fix hints, when
    /// there are hints and that retrieval finds anything. Under sessionRetry
    /// (roadmap item 24) it carries the session `attempt` came from, which the
    /// generator continues; escalation builds its request without it.
    func retryRequest(after attempt: Attempt, base: GenerationRequest) -> GenerationRequest {
        var next = attempt.retryRequest(from: base)
        // A probe observation belongs only to the first generation prompt
        // (roadmap item 27); every retry clears it.
        next.probeObservation = nil
        if features.sessionRetry { next.session = attempt.proposal.session }
        guard features.broadRetry else { return next }
        var hints: [String] = []
        for hint in attempt.lintHints where !hints.contains(hint) { hints.append(hint) }
        guard !hints.isEmpty else { return next }
        let query = ([base.request] + hints).joined(separator: " ")
        let examples = retriever.top(retrievalLimit(base.context), for: query).map(\.recipe)
        if !examples.isEmpty { next.examples = withPipedInputExamples(examples, context: base.context) }
        return next
    }

    /// The better of the attempt kept so far and a retry, by the rule above.
    func better(_ kept: Attempt?, _ retried: Attempt, request: String) -> Attempt {
        guard let kept else { return retried }
        if retried.errorCount != kept.errorCount { return retried.errorCount < kept.errorCount ? retried : kept }
        let retriedWarnings = retryableWarnings(retried, request: request)
        let keptWarnings = retryableWarnings(kept, request: request)
        return retriedWarnings < keptWarnings ? retried : kept
    }
}
