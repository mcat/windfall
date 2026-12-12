import Foundation
import WindfallKit
import WindfallSuites

/// One generator attempt: one line of the trace JSONL.
///
/// A trace has every attempt of every case of every run, with the full
/// instructions and prompt, so a failure can be read without rerunning it.
struct AttemptRecord: Codable, Sendable {
    var run: Int
    var caseID: String
    /// 1 for the first attempt.
    var attempt: Int
    /// True for the attempt whose command the agent returned.
    var final: Bool
    var generator: String
    var configSHA256: String
    /// Retrieved recipes in prompt order.
    var retrieved: [TracedRecipe]
    var instructions: String?
    var prompt: String?
    var instructionsSHA256: String?
    var promptSHA256: String?
    var tokenCount: Int?
    var contextSize: Int?
    var examplesInPrompt: Int?
    var listingInPrompt: Int?
    /// "hit", "miss", "off" (cache not used for this call) or "none" (no model call recorded).
    var cache: String
    var rawCommand: String?
    var rawExplanation: String?
    /// The unparsed model output when structured parsing failed.
    var rawContent: String?
    /// The command after output cleanup.
    var command: String?
    /// The command after the agent rewrote it in code (`mechanicalFixes`).
    /// Lint, the verdict and the risk are for this one. Absent when nothing was rewritten.
    var repairedCommand: String?
    var error: String?
    var lintIssues: [TracedIssue]
    var risk: RiskLevel?
    var riskReasons: [String]
    var stages: StageTimings
    var verdict: String
    var passed: Bool
    /// See `FailureCause`.
    var cause: String
    /// An answer case's answer text. Nil, and absent, for command attempts.
    var answer: String? = nil
    /// The sample of an oracle@k run (`--samples`) the attempt belongs to,
    /// from 1. Nil, and absent, for the greedy proposal and in an ordinary run.
    var sample: Int? = nil
    /// That sample's seed. Nil, and absent, when `sample` is.
    var seed: UInt64? = nil
    /// The repair of this attempt's command for piped input
    /// (`HarnessFeatures.stdinRepair`), on the attempt the agent returned.
    /// When it was applied, lint, the verdict and the risk above are for the
    /// repaired command. Nil, and absent, when no repair was made.
    var pipedInputRepair: TracedPipedInputRepair? = nil
    /// The example the model said the command adapts (`HarnessFeatures.exampleChoice`):
    /// "1" to n, the number of its label in the prompt, or "none". Nil, and
    /// absent, when the call asked for no choice (the switch off, no example
    /// in the prompt, a remote attempt), gave no answer, or gave a choice
    /// that could not be read (`basedOnExampleUnreadable`).
    var basedOnExample: String? = nil
    /// The command of that example as the prompt showed it. Nil, and absent,
    /// for "none" and when `basedOnExample` is nil.
    var basedOnExampleCommand: String? = nil
    /// True when the call asked for a choice and the answer had a command
    /// but no choice that could be read as a string (missing, null or a
    /// number). The command was used as generated. Nil, and absent, otherwise.
    var basedOnExampleUnreadable: Bool? = nil
    /// How the attempt used a model session (`HarnessFeatures.sessionRetry`):
    /// "opened" for a first attempt, "turn" for a retry sent as the next turn
    /// of the session of the attempt it follows, "fallback" for a retry sent
    /// to a fresh session instead. Nil, and absent, with the switch off and
    /// for an attempt without an on-device call (a remote one).
    var session: String? = nil
    /// Why a fallback did not continue the session: "context-full",
    /// "session-error" or "other-model". Nil, and absent, otherwise.
    var sessionFallback: String? = nil
    /// The error the same-session turn reported before the fallback. Its
    /// time is in `stages.generate`. Nil, and absent, when no turn was sent.
    var sessionError: String? = nil
    /// The call's own `cachedTokenCount` and total token count, as the SDK
    /// reports them for that response (`Response.usage`): for a turn, the
    /// turn alone, without the session's earlier turns. Nil, and absent,
    /// with the switch off, when the answer came from the cache, after a
    /// call that failed, and when the SDK reports no input count.
    var cachedTokenCount: Int? = nil
    var totalTokenCount: Int? = nil
    /// The session's `cachedTokenCount` and total token count after the call
    /// (`LanguageModelSession.usage`). They add up every response of the
    /// model session: for a turn, the first attempt and every earlier turn
    /// too, and in a cached run the cached turns the session was sent again
    /// before it. Nil, and absent, as `cachedTokenCount` is.
    var sessionCachedTokenCount: Int? = nil
    var sessionTotalTokenCount: Int? = nil
    /// True on a turn whose session, in a cached run, was sent the cached
    /// turns again before it and got another answer to one of them than the
    /// cache gave: the model saw a transcript other than the trace shows.
    /// Nil, and absent, otherwise.
    var sessionReplayDiverged: Bool? = nil
}

/// A repair of the final command for piped input, as the trace shows it.
struct TracedPipedInputRepair: Codable, Sendable, Hashable {
    /// The command with the words left out.
    var command: String
    /// The words left out, as the command had them.
    var removed: [String]
    /// True when the agent used the repaired command; false when lint found an error in it.
    var applied: Bool
    /// Lint of the repaired command.
    var lintIssues: [TracedIssue]
}

/// Labels for why an attempt failed, from the error-analysis codes in the
/// research report (section 5.1). Only what a trace can tell on its own:
///
/// - pass: the attempt passed.
/// - no-command: the generator produced nothing.
/// - bad-pattern: a regex in the eval file does not compile.
/// - lint-errors: the patterns matched, but the linter still has errors.
/// - selection: a retrieved example's command passes the case as written, but this attempt does not.
/// - adaptation: no example passes as written, but one has the reference's
///   command template (same commands and options, other operands), so the
///   model had the right shape and did not adapt it.
/// - same-command: an example uses one of the reference's base commands,
///   with other options.
/// - gap: no example uses any of the reference's base commands (a library
///   gap or a retrieval miss). Also used when the case has no reference.
///
/// Case patterns name request-specific operands such as `users.csv`, so a
/// right-shaped example with other file names fails them. Comparing
/// templates keeps that "needs adapting" case out of `gap`.
enum FailureCause {
    static func label(_ verdict: EvalVerdict, retrieved: [TracedRecipe], testCase: EvalCase) -> String {
        switch verdict {
        case .pass: "pass"
        case .error: "no-command"
        case .badPattern: "bad-pattern"
        case .lintErrors: "lint-errors"
        case .execMismatch: "exec-mismatch"
        case .caseRule: "case-rule"
        case .answerMiss: "answer-miss"
        case .noAcceptMatch, .rejected: missLabel(retrieved: retrieved.map(\.command), testCase: testCase)
        }
    }

    /// The label for a command that fails its patterns, from the retrieved example commands.
    static func missLabel(retrieved: [String], testCase: EvalCase) -> String {
        if retrieved.contains(where: { EvalScorer.verdict(for: $0, in: testCase).passed }) { return "selection" }
        guard let reference = testCase.reference, !reference.isEmpty else { return "gap" }
        let template = CommandTemplate(reference).key
        if retrieved.contains(where: { CommandTemplate($0).key == template }) { return "adaptation" }
        let names = BaseCommands.of(reference)
        if retrieved.contains(where: { !BaseCommands.of($0).isDisjoint(with: names) }) { return "same-command" }
        return "gap"
    }
}

extension AttemptRecord {
    /// The record of an answer case's one call: the output prompt and the
    /// answer, with no command. Without a recorded call (the case failed
    /// before the model was asked) it records the verdict alone.
    static func answer(_ call: EvalRecorder.Call?, testCase: EvalCase, run: Int, configSHA256: String, verdict: EvalVerdict,
                       seconds: Double, generator: String) -> AttemptRecord {
        var stages = StageTimings()
        stages.generate = call?.seconds ?? 0
        stages.build = max(0, seconds - (call?.seconds ?? 0))
        return AttemptRecord(
            run: run, caseID: testCase.id, attempt: 1, final: true, generator: generator, configSHA256: configSHA256,
            retrieved: [], instructions: call?.instructions, prompt: call?.prompt,
            instructionsSHA256: call.map { EvalHash.sha256($0.instructions) }, promptSHA256: call.map { EvalHash.sha256($0.prompt) },
            tokenCount: call?.tokenCount, contextSize: call?.contextSize, examplesInPrompt: 0, listingInPrompt: 0,
            cache: call?.cache ?? "none", rawCommand: nil, rawExplanation: nil, rawContent: nil, command: nil,
            repairedCommand: nil, error: call?.error, lintIssues: [], risk: nil, riskReasons: [], stages: stages,
            verdict: verdict.summary, passed: verdict.passed,
            cause: verdict.passed ? "pass" : call?.text == nil ? "no-answer" : "answer-miss", answer: call?.text
        )
    }

    /// Builds the records for one finished case.
    /// - Parameters:
    ///   - finalCommand: the command the agent returned, nil when it threw.
    ///   - classifier: rates every attempt, not just the final one.
    static func records(
        for recorded: EvalRecorder.Case, testCase: EvalCase, run: Int, configSHA256: String,
        finalCommand: String?, classifier: any RiskClassifying
    ) -> [AttemptRecord] {
        var finalIndex = finalCommand.flatMap { command in recorded.attempts.lastIndex { $0.usedCommand == command } }
        // A piped-input repair belongs to the attempt whose command it repaired.
        let repair = recorded.pipedInputRepair
        let repaired = repair.flatMap { record in recorded.attempts.lastIndex { $0.usedCommand == record.repair.original } }
        if let repair, repair.applied, let repaired { finalIndex = repaired }
        return recorded.attempts.enumerated().map { index, attempt in
            let applied = index == repaired && repair?.applied == true
            let usedCommand = applied ? repair?.repair.command : attempt.usedCommand
            let issues = applied ? repair?.issues ?? [] : attempt.issues
            let errors = issues.filter { $0.severity == .error }.map(\.message)
            let verdict: EvalVerdict = usedCommand.map {
                EvalScorer.verdict(for: $0, in: testCase, lintErrors: errors)
            } ?? .error(attempt.error ?? "no command")
            let risk = usedCommand.map(classifier.assess)
            let call = attempt.call
            var stages = StageTimings()
            stages.retrieve = index == 0 ? recorded.retrieveSeconds : 0
            // A failed same-session turn before a fallback is model time too (sessionRetry).
            let modelSeconds = call.map { $0.seconds + ($0.failedTurnSeconds ?? 0) }
            stages.generate = modelSeconds ?? attempt.seconds
            stages.build = modelSeconds.map { max(0, attempt.seconds - $0) } ?? 0
            stages.lint = attempt.lintSeconds + (index == repaired ? repair?.lintSeconds ?? 0 : 0)
            stages.classify = index == finalIndex ? recorded.classifySeconds : 0
            return AttemptRecord(
                run: run, caseID: testCase.id, attempt: index + 1, final: index == finalIndex,
                generator: attempt.generator, configSHA256: configSHA256, retrieved: recorded.retrieved,
                instructions: call?.instructions, prompt: call?.prompt,
                instructionsSHA256: call.map { EvalHash.sha256($0.instructions) },
                promptSHA256: call.map { EvalHash.sha256($0.prompt) },
                tokenCount: call?.tokenCount, contextSize: call?.contextSize,
                examplesInPrompt: call?.examples, listingInPrompt: call?.listing,
                cache: call?.cache ?? "none",
                rawCommand: call?.raw?.command, rawExplanation: call?.raw?.explanation, rawContent: call?.rawContent,
                command: attempt.command, repairedCommand: attempt.repairedCommand, error: attempt.error ?? call?.error,
                lintIssues: issues.map(TracedIssue.init),
                risk: risk?.level, riskReasons: risk?.reasons ?? [],
                stages: stages, verdict: verdict.summary, passed: verdict.passed,
                cause: FailureCause.label(verdict, retrieved: recorded.retrieved, testCase: testCase),
                pipedInputRepair: index == repaired ? repair.map {
                    TracedPipedInputRepair(command: $0.repair.command, removed: $0.repair.removed, applied: $0.applied,
                                           lintIssues: $0.issues.map(TracedIssue.init))
                } : nil,
                basedOnExample: call?.basedOnExample, basedOnExampleCommand: call?.basedOnExampleCommand,
                basedOnExampleUnreadable: call?.basedOnExampleUnreadable,
                session: call?.session, sessionFallback: call?.sessionFallback, sessionError: call?.sessionError,
                cachedTokenCount: call?.cachedTokenCount, totalTokenCount: call?.totalTokenCount,
                sessionCachedTokenCount: call?.sessionCachedTokenCount, sessionTotalTokenCount: call?.sessionTotalTokenCount,
                sessionReplayDiverged: call?.sessionReplayDiverged
            )
        }
    }
}
