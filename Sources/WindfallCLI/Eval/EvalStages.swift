import Foundation
import FoundationModels
import WindfallKit
import WindfallModel

/// Wrappers that time each agent stage and report it to an `EvalRecorder`.
/// They never change what the inner stage returns, except that the
/// retriever applies the run's example-order perturbation.

/// Times a closure on the continuous clock.
func timed<T>(_ work: () throws -> T) rethrows -> (T, Double) {
    let clock = ContinuousClock()
    let start = clock.now
    let value = try work()
    return (value, (clock.now - start).secondsValue)
}

struct RecordingRetriever: RecipeRetrieving {
    let inner: any RecipeRetrieving
    let recorder: EvalRecorder
    let perturbation: EvalPerturbation
    let caseID: String

    func top(_ k: Int, for request: String) -> [ScoredRecipe] {
        let (hits, seconds) = timed { inner.top(k, for: request) }
        let ordered = perturbation.examples(Array(hits.enumerated()), caseID: caseID)
        recorder.retrieved(ordered.map { item in
            TracedRecipe(
                id: EvalHash.recipeID(request: item.element.recipe.request, command: item.element.recipe.command),
                request: item.element.recipe.request, command: item.element.recipe.command,
                score: item.element.score, rank: item.offset + 1,
                origin: item.element.recipe.origin == .tldr ? "tldr" : nil
            )
        }, seconds: seconds)
        return ordered.map(\.element)
    }
}

struct RecordingGenerator: CommandGenerating {
    let inner: any CommandGenerating
    let recorder: EvalRecorder

    var name: String { inner.name }

    func propose(_ request: GenerationRequest) async throws -> Proposal {
        let clock = ContinuousClock()
        let start = clock.now
        do {
            let proposal = try await inner.propose(request)
            recorder.attempted(generator: name, command: proposal.command, error: nil, seconds: (clock.now - start).secondsValue)
            return proposal
        } catch {
            recorder.attempted(generator: name, command: nil, error: error.localizedDescription, seconds: (clock.now - start).secondsValue)
            throw error
        }
    }

    func explain(_ text: String, context: ShellContext) async throws -> String {
        try await inner.explain(text, context: context)
    }
}

struct RecordingValidator: CommandValidating {
    let inner: any CommandValidating
    let recorder: EvalRecorder

    func validate(_ command: String) async -> [ValidationIssue] {
        let clock = ContinuousClock()
        let start = clock.now
        let issues = await inner.validate(command)
        recorder.linted(issues, command: command, seconds: (clock.now - start).secondsValue)
        return issues
    }

    func validate(_ command: String, context: ShellContext) async -> [ValidationIssue] {
        let clock = ContinuousClock()
        let start = clock.now
        let issues = await inner.validate(command, context: context)
        recorder.linted(issues, command: command, seconds: (clock.now - start).secondsValue)
        return issues
    }
}

struct RecordingClassifier: RiskClassifying {
    let inner: any RiskClassifying
    let recorder: EvalRecorder

    func assess(_ command: String) -> RiskAssessment {
        let (risk, seconds) = timed { inner.assess(command) }
        recorder.classified(seconds: seconds)
        return risk
    }
}

/// The on-device responder the eval uses: answers from the cache when it
/// can, otherwise from the model, and records every call.
enum EvalResponder {
    /// The same for plain-text calls: the answers of answer cases (`wf ?`'s prompt).
    static func makeText(
        live: @escaping OnDeviceGenerator.TextResponder,
        cache: ResponseCache?,
        sampling: SamplingSettings,
        recorder: EvalRecorder
    ) -> OnDeviceGenerator.TextResponder {
        { call in
            let clock = ContinuousClock()
            let start = clock.now
            let key = cache?.key(for: call, sampling: sampling, text: true)
            func record(_ text: String?, _ error: String?, _ state: String) {
                recorder.called(EvalRecorder.Call(
                    instructions: call.instructions, prompt: call.prompt, tokenCount: call.tokenCount,
                    contextSize: call.contextSize, examples: 0, listing: 0, raw: nil, text: text,
                    error: error, rawContent: nil, cache: state, seconds: (clock.now - start).secondsValue
                ))
            }
            if let cache, let key, let entry = cache.load(key) {
                if let text = entry.text {
                    record(text, nil, "hit")
                    return text
                }
                if let cached = entry.error {
                    record(nil, cached.error.localizedDescription, "hit")
                    throw cached.error
                }
            }
            let state = key == nil ? "off" : "miss"
            do {
                let text = try await live(call)
                if let cache, let key {
                    var entry = ResponseCache.Entry(key: key, call: call, draft: nil, error: nil,
                                                    seconds: (clock.now - start).secondsValue, environment: cache)
                    entry.text = text
                    cache.store(entry)
                }
                record(text, nil, state)
                return text
            } catch {
                let mapped = OnDeviceGenerator.mapError(error)
                if let cache, let key, let cached = CachedModelError(mapped: mapped, raw: error) {
                    cache.store(ResponseCache.Entry(key: key, call: call, draft: nil, error: cached,
                                                    seconds: (clock.now - start).secondsValue, environment: cache))
                }
                record(nil, mapped.localizedDescription, state)
                throw mapped
            }
        }
    }

    static func make(
        live: @escaping OnDeviceGenerator.Responder,
        cache: ResponseCache?,
        sampling: SamplingSettings,
        recorder: EvalRecorder
    ) -> OnDeviceGenerator.Responder {
        { call in
            let clock = ContinuousClock()
            let start = clock.now
            let key = cache?.key(for: call, sampling: sampling)
            func record(_ raw: RawDraft?, _ error: String?, _ state: String, rawContent: String? = nil, live: Bool = false) {
                var recorded = EvalRecorder.Call(
                    instructions: call.instructions, prompt: call.prompt, tokenCount: call.tokenCount,
                    contextSize: call.contextSize, examples: call.examplesUsed.count, listing: call.listingCount,
                    raw: raw, error: error, rawContent: rawContent, cache: state, seconds: (clock.now - start).secondsValue,
                    labelledCommands: call.labelledExamples.map(\.command)
                )
                // sessionRetry: how the call used its session, the SDK's counts
                // for the call and its session when it reached the model, and
                // whether the session's replay of cached turns got other
                // answers. Nil with the switch off.
                recorded.session = call.sessionUse?.name
                recorded.sessionFallback = call.sessionUse?.fallback?.rawValue
                if live, let session = call.session {
                    recorded.cachedTokenCount = session.lastUsage?.cachedTokenCount
                    recorded.totalTokenCount = session.lastUsage?.totalTokenCount
                    recorded.sessionCachedTokenCount = session.lastSessionUsage?.cachedTokenCount
                    recorded.sessionTotalTokenCount = session.lastSessionUsage?.totalTokenCount
                }
                if state != "hit", call.session?.replayDiverged == true { recorded.sessionReplayDiverged = true }
                recorder.called(recorded)
            }
            if let cache, let key, let entry = cache.load(key) {
                if let draft = entry.draft {
                    record(draft, nil, "hit")
                    return draft
                }
                if let cached = entry.error {
                    record(nil, cached.error.localizedDescription, "hit", rawContent: entry.rawContent)
                    throw cached.error
                }
            }
            let state = key == nil ? "off" : "miss"
            do {
                let draft = try await live(call)
                let seconds = (clock.now - start).secondsValue
                // A session whose replayed turns got other answers than the
                // cache gave holds another transcript than its key says.
                let stores = call.session?.replayDiverged != true
                if let cache, let key, stores {
                    cache.store(ResponseCache.Entry(key: key, call: call, draft: draft, error: nil, seconds: seconds, environment: cache))
                }
                record(draft, nil, state, live: true)
                return draft
            } catch {
                let mapped = OnDeviceGenerator.mapError(error)
                let rawContent = (error as? GeneratedContent.ParsingError)?.rawContent
                if let cache, let key, call.session?.replayDiverged != true, let cached = CachedModelError(mapped: mapped, raw: error) {
                    let seconds = (clock.now - start).secondsValue
                    var entry = ResponseCache.Entry(key: key, call: call, draft: nil, error: cached, seconds: seconds, environment: cache)
                    entry.rawContent = rawContent
                    cache.store(entry)
                }
                record(nil, mapped.localizedDescription, state, rawContent: rawContent)
                // A same-session turn's error goes up as thrown, so the generator
                // tells an error before any answer from one after it, as it does
                // outside the eval (`SessionFallback.reason(for:)`). `propose`
                // maps it as it maps every error.
                if call.sessionUse == .continues { throw error }
                throw mapped
            }
        }
    }
}
