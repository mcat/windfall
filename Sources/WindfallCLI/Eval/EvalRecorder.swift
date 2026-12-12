import Foundation
import WindfallKit
import WindfallModel

/// Collects what happens inside one case, fed by the wrappers around each
/// stage (`EvalStages.swift`). Cases run one at a time, so one current case
/// is enough; the lock only keeps the Sendable wrappers honest.
final class EvalRecorder: @unchecked Sendable {
    /// One model call as the responder saw it.
    struct Call: Sendable {
        var instructions: String
        var prompt: String
        var tokenCount: Int
        var contextSize: Int
        var examples: Int
        var listing: Int
        var raw: RawDraft?
        /// The model's text, for a plain-text call (an answer case).
        var text: String? = nil
        var error: String?
        /// The unparsed output when structured parsing failed.
        var rawContent: String?
        /// "hit", "miss" or "off".
        var cache: String
        var seconds: Double
        /// The commands of the examples the prompt labelled for
        /// `exampleChoice`, in label order. Empty when the call asked for no choice.
        var labelledCommands: [String] = []
        /// `SessionUse.name` under `sessionRetry`: "opened", "turn" or
        /// "fallback". Nil with the switch off, and for a plain-text call.
        var session: String? = nil
        /// `SessionFallback.rawValue` of a fallback, nil otherwise.
        var sessionFallback: String? = nil
        /// The error of the same-session turn a fallback replaced, that
        /// turn's seconds and its cache state. Nil when no turn was sent before the fallback.
        var sessionError: String? = nil
        var failedTurnSeconds: Double? = nil
        var failedTurnCache: String? = nil
        /// The token counts of a call that reached the model, that response's
        /// own, and its session's after it, where the SDK reports them
        /// (`CommandSession.lastUsage`, `lastSessionUsage`).
        var cachedTokenCount: Int? = nil
        var totalTokenCount: Int? = nil
        var sessionCachedTokenCount: Int? = nil
        var sessionTotalTokenCount: Int? = nil
        /// True on a call that reached the model in a session whose replay of
        /// cached turns got another answer (`CommandSession.replayDiverged`).
        var sessionReplayDiverged: Bool? = nil

        /// The example the answer says the command adapts, "1" to n or
        /// "none". Nil when the call asked for no choice, has no answer, or
        /// has a choice that could not be read.
        var basedOnExample: String? {
            labelledCommands.isEmpty ? nil : raw?.basedOnExample
        }

        /// True when the call asked for a choice and its answer has a command
        /// but no choice that could be read as a string (missing, null or a
        /// number; `ExampleChoice.draft(from:)`). Nil otherwise.
        var basedOnExampleUnreadable: Bool? {
            guard !labelledCommands.isEmpty, let raw, raw.basedOnExample == nil else { return nil }
            return true
        }

        /// The command of the example `basedOnExample` names, as the prompt
        /// showed it. Nil for "none" and when `basedOnExample` is nil.
        var basedOnExampleCommand: String? {
            guard let choice = basedOnExample, let number = Int(choice), labelledCommands.indices.contains(number - 1) else { return nil }
            return labelledCommands[number - 1]
        }
    }

    /// One generator attempt.
    struct Attempt: Sendable {
        var generator: String
        /// Nil for generators without a responder (remote).
        var call: Call?
        var command: String?
        var error: String?
        /// Whole `propose` time, prompt assembly included.
        var seconds: Double
        var issues: [ValidationIssue] = []
        var lintSeconds: Double = 0
        /// The command lint saw when the agent rewrote `command` before
        /// linting it (`HarnessFeatures.mechanicalFixes`). Nil when it was not rewritten.
        var repairedCommand: String?
        /// True once lint results arrived for this attempt.
        var linted = false

        /// The command the agent went on with: the rewrite when there was one.
        var usedCommand: String? { repairedCommand ?? command }
    }

    /// A repair of the final command for piped input (`HarnessFeatures.stdinRepair`).
    struct PipedInputRepairRecord: Sendable {
        var repair: PipedInputRepair
        /// Lint of the repaired command, the request checker's issues included when it ran.
        var issues: [ValidationIssue] = []
        var lintSeconds: Double = 0
        var linted = false
        /// True when the agent used the repaired command.
        var applied = false
    }

    /// Everything recorded for one case.
    struct Case: Sendable {
        var retrieved: [TracedRecipe] = []
        var retrievedOnce = false
        var retrieveSeconds: Double = 0
        var attempts: [Attempt] = []
        var classifySeconds: Double = 0
        var pending: Call?
        /// Nil unless the agent repaired its final command for piped input.
        var pipedInputRepair: PipedInputRepairRecord?
    }

    private let lock = NSLock()
    private var current = Case()

    /// Starts a new case and forgets the last one.
    func begin() { lock.withLock { current = Case() } }

    /// Recipes retrieved for the case. The first retrieval is kept: it is
    /// what the first prompt showed, and what failure causes are judged on.
    /// A later one (the `broadRetry` re-query with fix hints) only adds its time.
    func retrieved(_ hits: [TracedRecipe], seconds: Double) {
        lock.withLock {
            if !current.retrievedOnce {
                current.retrieved = hits
                current.retrievedOnce = true
            }
            current.retrieveSeconds += seconds
        }
    }

    /// A model call finished. It belongs to the attempt that finishes next.
    /// Under `sessionRetry` one attempt can make two calls: a same-session
    /// turn that failed, then its fallback. The fallback keeps the turn's
    /// error and seconds, so the attempt's model time counts both.
    func called(_ call: Call) {
        lock.withLock {
            var call = call
            if call.session == SessionUse.fallback(.sessionError).name, let failed = current.pending,
               failed.session == SessionUse.continues.name, failed.error != nil {
                call.sessionError = failed.error
                call.failedTurnSeconds = failed.seconds
                call.failedTurnCache = failed.cache
            }
            current.pending = call
        }
    }

    func attempted(generator: String, command: String?, error: String?, seconds: Double) {
        lock.withLock {
            current.attempts.append(Attempt(generator: generator, call: current.pending, command: command, error: error, seconds: seconds))
            current.pending = nil
        }
    }

    /// Lint results for the attempt being linted. The agent lints each
    /// attempt right after generating it, so they belong to the latest
    /// attempt when it has a command and no lint results yet. A different
    /// command there is that attempt's command after a rewrite in code
    /// (`mechanicalFixes`). Otherwise they go to the latest attempt with this
    /// command, as before; a recipe's command that no attempt returned
    /// (`rankOneFallback`, `exactMatchShortcut`) is not an attempt and is dropped.
    func linted(_ issues: [ValidationIssue], command: String, seconds: Double) {
        lock.withLock {
            // After a piped-input repair, the agent lints the repaired command once.
            if var record = current.pipedInputRepair, record.repair.command == command {
                record.issues = issues
                record.lintSeconds += seconds
                record.linted = true
                current.pipedInputRepair = record
                return
            }
            let index: Int
            if let last = current.attempts.indices.last, current.attempts[last].command != nil, !current.attempts[last].linted {
                index = last
                if current.attempts[last].command != command { current.attempts[last].repairedCommand = command }
            } else if let match = current.attempts.lastIndex(where: { $0.command == command }) {
                index = match
            } else {
                return
            }
            current.attempts[index].issues = issues
            current.attempts[index].lintSeconds += seconds
            current.attempts[index].linted = true
        }
    }

    func classified(seconds: Double) { lock.withLock { current.classifySeconds += seconds } }

    /// The issues recorded so far for `command`: the piped-input repair's when
    /// it is that command, else the latest attempt's that used it.
    func lintIssues(for command: String) -> [ValidationIssue] {
        lock.withLock {
            if let record = current.pipedInputRepair, record.repair.command == command { return record.issues }
            return current.attempts.last { $0.usedCommand == command }?.issues ?? []
        }
    }

    /// The agent repaired its final command for piped input; its lint comes next.
    func pipedInputRepairMade(_ repair: PipedInputRepair) {
        lock.withLock { current.pipedInputRepair = PipedInputRepairRecord(repair: repair) }
    }

    /// Whether the agent used the repaired command, from its result.
    func pipedInputRepairApplied(_ applied: Bool) {
        lock.withLock { current.pipedInputRepair?.applied = applied }
    }

    /// The case so far.
    func finish() -> Case { lock.withLock { current } }
}

/// A retrieved recipe as the trace shows it, in prompt order.
struct TracedRecipe: Codable, Sendable, Hashable {
    var id: String
    var request: String
    var command: String
    var score: Double
    /// Retrieval rank, 1 is best. Differs from the list position when a perturbed run shuffled the examples.
    var rank: Int
    /// "tldr" for a recipe from the tldr import (roadmap item 18). Nil, and absent
    /// from the trace, for every other recipe.
    var origin: String? = nil
}

struct TracedIssue: Codable, Sendable, Hashable {
    var severity: String
    var message: String
    var fixHint: String?

    init(_ issue: ValidationIssue) {
        severity = issue.severity.rawValue
        message = issue.message
        fixHint = issue.fixHint
    }
}

/// Seconds spent in each stage. Retrieval is counted on the first attempt,
/// classification on the final one.
struct StageTimings: Codable, Sendable, Hashable {
    var retrieve: Double = 0
    /// Prompt assembly, token counting included.
    var build: Double = 0
    var generate: Double = 0
    var lint: Double = 0
    var classify: Double = 0
}
