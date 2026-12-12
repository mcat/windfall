import Foundation
import WindfallKit
import WindfallRisk

/// When the agent may hand a request to the remote generator.
public enum EscalationPolicy: String, Sendable, Hashable, CaseIterable {
    /// Stay on device, even when the result still has errors.
    case never
    /// Use the remote generator only after the on-device model fails twice.
    case onFailure
    /// Send every request to the remote generator.
    case always
}

/// When the agent asks the same generator again with lint feedback.
public struct RetryPolicy: Sendable, Hashable {
    /// Extra attempts after the first.
    public var maxRetries: Int
    /// Issue severities that start a retry.
    public var triggers: Set<ValidationIssue.Severity>

    public init(maxRetries: Int = 1, triggers: Set<ValidationIssue.Severity> = [.error]) {
        self.maxRetries = maxRetries
        self.triggers = triggers
    }

    /// One retry, only for errors. What windfall does by default.
    public static let standard = RetryPolicy()

    /// True when any issue has a trigger severity.
    public func shouldRetry(_ issues: [ValidationIssue]) -> Bool {
        issues.contains { triggers.contains($0.severity) }
    }
}

/// A step the agent is working on, for spinners and verbose logs.
public enum AgentProgress: Sendable, Hashable {
    case retrieving
    case generating(attempt: Int, generator: String)
    case validating
    case retrying(errors: Int)
    case escalating(to: String)
    case assessing
}

/// The final proposal plus everything the user should know about it.
public struct AgentResult: Sendable {
    /// `command` for every ordinary result. A request-side signal
    /// (`HarnessFeatures.requestOutcome`) can instead return `decline` or
    /// `clarify`; then `proposal` is empty and nothing may run.
    public var outcome: AgentOutcome
    public var proposal: Proposal
    public var risk: RiskAssessment
    /// Problems still present in the final command. Never hidden.
    public var issues: [ValidationIssue]
    /// How many times a generator was asked for a command.
    public var attempts: Int
    /// True when the final proposal came from the remote generator.
    public var escalated: Bool
    /// Why the `.onFailure` path used the remote: the on-device command still
    /// had errors (`failure`), or the confidence score reached its threshold
    /// (`confidence`, roadmap item 20). Nil for `.always` and when no
    /// escalation was tried.
    public enum EscalationTrigger: String, Sendable, Hashable {
        case failure
        case confidence
    }
    /// Why escalation failed, when it was tried and the on-device result was kept.
    public var escalationError: String?
    /// What started the `.onFailure` escalation, when one was tried.
    public var escalationTrigger: EscalationTrigger?
    /// Wall time from request to result.
    public var latency: Duration
    /// Rewrites applied in code to the final command (`HarnessFeatures.mechanicalFixes`).
    /// Empty when the switch is off or nothing was rewritten.
    public var fixes: [AppliedFix]
    /// Retries the agent asked the first generator for. Escalation is not a retry.
    public var retries: Int
    /// The words left out of the final command so it reads the piped input
    /// (`HarnessFeatures.stdinRepair`). Nil when the switch is off or the
    /// command was not changed; `proposal.command` is then the generator's.
    public var pipedInputRepair: PipedInputRepair?
    /// True when the final command ran once in the read-only sandbox before
    /// approval (`HarnessFeatures.dryRunFeedback`).
    public var dryRunExecuted: Bool
    /// Wall time of that dry run in seconds; nil when none ran.
    public var dryRunSeconds: Double?
    /// True when the dry run's exit status or stderr started the one
    /// on-device retry.
    public var dryRunRetried: Bool
    /// Wall time of the dry-run retry, including a retry that threw; nil when
    /// no retry was started.
    public var dryRunRetrySeconds: Double?
    /// True when a harness-selected read-only probe ran before the first
    /// on-device generation (`HarnessFeatures.probeStep`).
    public var probeExecuted: Bool
    /// The fixed allowlist row that ran, e.g. `listing`; nil when none ran.
    public var probeID: String?
    /// Wall time of the probe in seconds; nil when none ran.
    public var probeSeconds: Double?

    public init(
        proposal: Proposal, risk: RiskAssessment, issues: [ValidationIssue], attempts: Int,
escalated: Bool, escalationError: String? = nil, escalationTrigger: EscalationTrigger? = nil,
        latency: Duration = .zero, fixes: [AppliedFix] = [], retries: Int = 0,
        pipedInputRepair: PipedInputRepair? = nil,
        dryRunExecuted: Bool = false, dryRunSeconds: Double? = nil,
        dryRunRetried: Bool = false, dryRunRetrySeconds: Double? = nil,
        probeExecuted: Bool = false, probeID: String? = nil, probeSeconds: Double? = nil,
        outcome: AgentOutcome = .command
    ) {
        self.outcome = outcome
        self.proposal = proposal
        self.risk = risk
        self.issues = issues
        self.attempts = attempts
        self.escalated = escalated
        self.escalationError = escalationError
        self.escalationTrigger = escalationTrigger
        self.latency = latency
        self.fixes = fixes
        self.retries = retries
        self.pipedInputRepair = pipedInputRepair
        self.dryRunExecuted = dryRunExecuted
        self.dryRunSeconds = dryRunSeconds
        self.dryRunRetried = dryRunRetried
        self.dryRunRetrySeconds = dryRunRetrySeconds
        self.probeExecuted = probeExecuted
        self.probeID = probeID
        self.probeSeconds = probeSeconds
    }

    /// A result with no command: the request-side signal declined or asked for
    /// clarification. There is nothing to validate, rate or run.
    public init(outcome: AgentOutcome, latency: Duration = .zero) {
        self.init(
            proposal: Proposal(command: "", explanation: "", source: .onDevice),
            risk: RiskAssessment(level: .safe), issues: [], attempts: 0, escalated: false,
            latency: latency, outcome: outcome
        )
    }

    /// True for an ordinary command result.
    public var isCommand: Bool {
        if case .command = outcome { return true }
        return false
    }

    /// True when any remaining issue is an error.
    public var hasErrors: Bool { issues.contains { $0.severity == .error } }

    /// True when the command is the rank-1 recipe offered because every model
    /// command still had lint errors (`HarnessFeatures.rankOneFallback`). The
    /// recipe was saved for another request, so approval treats it like the
    /// command with errors it replaced.
    public var isFallback: Bool {
        if case .recipe(let reason) = proposal.source { return reason == Agent.fallbackReason }
        return false
    }
}

/// The request loop: retrieve examples, generate, validate, retry with
/// feedback (once, on errors, by default), optionally escalate, then assess
/// risk on the final command.
///
/// Four switches in `features` change the loop (roadmap items 12 and 14). With
/// all of them off it makes the same calls and returns the same result as
/// before they existed:
/// - `exactMatchShortcut`: a request equal to the rank-1 recipe's request
///   returns that recipe without a model call, when every value in its
///   command comes from the request (AgentRecipes.swift, RecipeValues.swift);
/// - `rankOneFallback`: a final command with lint errors is replaced by a
///   lint-clean rank-1 recipe, which approval then treats like the command it
///   replaced (AgentRecipes.swift, `AgentResult.isFallback`);
/// - `broadRetry`: retryable warnings also start a retry, the better attempt
///   is kept, the retry gets examples retrieved with the fix hints, and unknown
///   commands get a general hint (AgentRetry.swift);
/// - `mechanicalFixes`: known GNU-only options are rewritten in code before
///   lint (`repairer`).
///
/// Two more (roadmap item 17) add the request checker's issues to the
/// linter's after each attempt, so they drive the retry, escalation and the
/// fallback like lint errors: `requestRules` and `slotCoverage`. With both
/// off, or with no `requestChecker`, the checker is never called.
///
/// `confidenceEscalation` (roadmap item 20) may spend the `.onFailure`
/// remote call on a lint-clean on-device command whose deterministic
/// retrieval, lint, risk and non-top-example signals reach the
/// pre-registered score. It adds no model call and never reads a dry-run
/// observation. `remoteRetry` is a per-backend profile's retry policy for the
/// remote generator; nil leaves both generators on `retry`.
///
/// Two act only when the request has piped input (`ShellContext.hasPipedInput`,
/// Evals/experiments/stdin-mechanism.md), so any other request makes the same
/// calls and gets the same result with them on:
/// - `stdinExamples`: two fixed examples that read standard input
///   (`pipedInputExamples`) come before the retrieved ones, and two fewer
///   recipes are retrieved, also for the broadRetry re-query (AgentPipedInput.swift);
/// - `stdinRepair`: after the retry and any escalation, the final command
///   loses the file operands and `<` redirections that keep its first simple
///   command from reading the piped input (`stdinRepairer`), when the result
///   has no lint error. The risk is assessed on the command that will run.
public struct Agent: Sendable {
    /// How many recipes are passed to the generator as examples.
    public static let exampleCount = 4

    let retriever: any RecipeRetrieving
    let primary: any CommandGenerating
    let remote: (any CommandGenerating)?
    let validator: any CommandValidating
    let classifier: any RiskClassifying
    let escalation: EscalationPolicy
    let progress: @Sendable (AgentProgress) -> Void
    /// How many recipes this agent retrieves. Defaults to `exampleCount`.
    public let exampleLimit: Int
    public let retry: RetryPolicy
    /// Retry policy for the remote backend under test (a per-backend profile,
    /// roadmap item 20). Nil keeps the old behavior: the base `retry` policy
    /// when the remote is the first generator under `.always`, and one
    /// escalation attempt under `.onFailure`. The on-device policy is never
    /// changed by this.
    public let remoteRetry: RetryPolicy?
    /// Under `.always`, use the on-device model when the remote fails. The
    /// eval turns this off so a remote run measures only the remote.
    public let fallsBackOnRemoteError: Bool
    /// Harness changes under evaluation that live in the agent loop (roadmap items 12 and 14).
    public let features: HarnessFeatures
    /// Rewrites GNU-only options before lint when `features.mechanicalFixes` is on.
    let repairer: (any CommandRepairing)?
    /// Says which warnings start a retry and adds general fix hints when `features.broadRetry` is on.
    let advisor: (any RetryAdvising)?
    /// Request-versus-command checks (roadmap item 17), used when `features.requestRules` or `features.slotCoverage` is on.
    /// Its issues are added to the linter's after each attempt (see `merged`).
    let requestChecker: (any RequestChecking)?
    /// Leaves out what keeps the final command from reading piped input, when `features.stdinRepair` is on.
    let stdinRepairer: (any PipedInputRepairing)?
    /// Runs one read-only dry run for roadmap item 19. Nil in normal use
    /// until the user opts in, and nil in the eval unless its config does.
    let dryRunner: (any DryRunning)?
    /// Runs the one harness-selected read-only probe of roadmap item 27.
    /// Nil in normal use while `probeStep` is off in production, and nil in
    /// the eval unless its config turns the switch on.
    let probeRunner: (any ProbeRunning)?
    /// The user's `ModelConfig.dryRunFeedback` opt-in. The eval passes its
    /// config's `features.dryRunFeedback`; normal use passes the config key.
    public let dryRunOptIn: Bool

    public init(
        retriever: any RecipeRetrieving,
        primary: any CommandGenerating,
        remote: (any CommandGenerating)? = nil,
        validator: any CommandValidating,
        classifier: any RiskClassifying,
        escalation: EscalationPolicy = .onFailure,
        progress: @escaping @Sendable (AgentProgress) -> Void = { _ in },
        exampleLimit: Int = Agent.exampleCount,
        retry: RetryPolicy = .standard,
        remoteRetry: RetryPolicy? = nil,
        fallsBackOnRemoteError: Bool = true,
        features: HarnessFeatures = .baseline,
        repairer: (any CommandRepairing)? = nil,
        advisor: (any RetryAdvising)? = nil,
        requestChecker: (any RequestChecking)? = nil,
        stdinRepairer: (any PipedInputRepairing)? = nil,
        dryRunner: (any DryRunning)? = nil,
        probeRunner: (any ProbeRunning)? = nil,
        dryRunOptIn: Bool = false
    ) {
        self.retriever = retriever
        self.primary = primary
        self.remote = remote
        self.validator = validator
        self.classifier = classifier
        self.escalation = escalation
        self.progress = progress
        self.exampleLimit = exampleLimit
        self.retry = retry
        self.remoteRetry = remoteRetry
        self.fallsBackOnRemoteError = fallsBackOnRemoteError
        self.features = features
        self.repairer = repairer
        self.advisor = advisor
        self.requestChecker = requestChecker
        self.stdinRepairer = stdinRepairer
        self.dryRunner = dryRunner
        self.probeRunner = probeRunner
        self.dryRunOptIn = dryRunOptIn
    }

    /// Turns a natural-language request into a checked, risk-assessed command.
    /// Throws only when no generator produced any proposal at all.
    public func propose(_ request: String, context: ShellContext) async throws -> AgentResult {
        let clock = ContinuousClock()
        let start = clock.now
        // Roadmap item 23: a deterministic request-side signal can decline or
        // ask one question before retrieval, generation, lint or risk. It never
        // changes a command and never lowers a risk level.
        if features.requestOutcome, let outcome = RequestOutcomeSignal.outcome(for: request) {
            return AgentResult(outcome: outcome, latency: clock.now - start)
        }
        progress(.retrieving)
        let retrieved = retriever.top(retrievalLimit(context), for: request)
        let examples = withPipedInputExamples(retrieved.map(\.recipe), context: context)
        var base = GenerationRequest(request: request, context: context, examples: examples)
        let rankOne = Self.rankOne(retrieved)

        if features.exactMatchShortcut, let recipe = rankOne, Self.answersAsIs(recipe, request: request),
           var shortcut = await recipeResult(recipe, reason: Self.exactMatchReason, context: context) {
            shortcut.latency = clock.now - start
            return shortcut
        }

        var attempts = 0
        var escalated = false
        var escalationError: String?
        var escalationTrigger: AgentResult.EscalationTrigger?
        var best: Attempt?

        var first: any CommandGenerating = (escalation == .always ? remote : nil) ?? primary
        var firstIsRemote = escalation == .always && remote != nil
        escalated = firstIsRemote

        // Roadmap item 27: one harness-selected read-only probe before the
        // first on-device generation. It adds no model call and never runs
        // when the first generator is remote. The observation goes only on
        // this first request; retries and escalation clear it.
        var probeExecuted = false
        var probeID: String?
        var probeSeconds: Double?
        if features.probeStep, let probeRunner, !firstIsRemote,
           let probe = ProbeSelector.select(request, context: context),
           let observation = await probeRunner.probe(probe, context: context) {
            probeExecuted = true
            probeID = probe.id
            probeSeconds = observation.durationSeconds
            base.probeObservation = observation
        }

        var firstError: (any Error)?
        do {
            best = try await attempt(first, base, number: &attempts)
        } catch {
            firstError = error
        }
        // Under .always, a remote failure (network, quota, a guardrail refusal)
        // falls back to the on-device model, as Apple advises for PCC. Retries
        // then stay on device too, since that is where the answer came from.
        if escalated, fallsBackOnRemoteError, let remoteError = firstError, let remote {
            escalationError = "\(remote.name): \(remoteError.localizedDescription)"
            escalated = false
            first = primary
            firstIsRemote = false
            firstError = nil
            do {
                best = try await attempt(primary, base, number: &attempts)
            } catch {
                firstError = error
            }
        }
        var retries = 0
        // A per-backend remote profile's retry policy applies only while the
        // remote is the first generator. The on-device policy is untouched.
        let firstRetry = firstIsRemote ? (remoteRetry ?? retry) : retry
        let firstRetryIsProfile = firstIsRemote && remoteRetry != nil
        // `latest` feeds the next retry; `best` is the result. They differ only
        // under broadRetry, which keeps the better attempt.
        var latest = best
        while retries < firstRetry.maxRetries, let current = latest,
              firstRetryIsProfile ? firstRetry.shouldRetry(current.issues) : shouldRetry(current, request: request) {
            progress(.retrying(errors: firstRetryIsProfile
                ? current.issues.filter { firstRetry.triggers.contains($0.severity) }.count
                : retryCount(current, request: request)))
            retries += 1
            // A failed retry keeps the earlier attempt rather than losing it.
            guard let retried = try? await attempt(first, retryRequest(after: current, base: base), number: &attempts) else { break }
            latest = retried
            best = features.broadRetry ? better(best, retried, request: request) : retried
        }

        if escalation == .onFailure, let remote {
            var trigger: AgentResult.EscalationTrigger?
            if best?.hasErrors ?? true {
                trigger = .failure
            } else if features.confidenceEscalation, let current = best,
                      current.proposal.source == .onDevice, base.dryRunObservation == nil {
                let signals = ConfidenceEscalation.signals(
                    request: request, retrieved: retrieved, issues: current.issues,
                    risk: classifier.assess(current.proposal.command).level,
                    finalCommand: current.proposal.command
                )
                if signals.shouldEscalate { trigger = .confidence }
            }
            if let trigger {
                escalationTrigger = trigger
                progress(.escalating(to: remote.name))
                let escalationRequest = Self.escalationRequest(from: best?.retryRequest(from: base) ?? base)
                var remoteBest: Attempt?
                var remoteRetries = 0
                while true {
                    let request = remoteBest?.retryRequest(from: escalationRequest) ?? escalationRequest
                    do {
                        let remoteAttempt = try await attempt(remote, request, number: &attempts)
                        remoteBest = remoteAttempt
                        if let policy = remoteRetry, remoteRetries < policy.maxRetries,
                           policy.shouldRetry(remoteAttempt.issues) {
                            remoteRetries += 1
                            retries += 1
                            progress(.retrying(errors: remoteAttempt.issues.filter { policy.triggers.contains($0.severity) }.count))
                            continue
                        }
                        break
                    } catch {
                        // A failed retry keeps the earlier remote attempt. A
                        // first failure keeps the on-device result, as before.
                        if remoteBest == nil {
                            guard best != nil else { throw error }
                            escalationError = "\(remote.name): \(error.localizedDescription)"
                        }
                        break
                    }
                }
                if let remoteBest {
                    best = remoteBest
                    escalated = true
                }
            }
        }

        guard var final = best else { throw firstError ?? AgentError.noProposal }
        var pipedInputRepair: PipedInputRepair?
        if let repaired = await repairedForPipedInput(final, base: base) {
            final = repaired.attempt
            pipedInputRepair = repaired.repair
        }
        if features.rankOneFallback, final.hasErrors, let recipe = rankOne,
           var fallback = await recipeResult(recipe, reason: Self.fallbackReason, context: context) {
            fallback.attempts = attempts
            fallback.retries = retries
            fallback.escalationError = escalationError
            fallback.probeExecuted = probeExecuted
            fallback.probeID = probeID
            fallback.probeSeconds = probeSeconds
            fallback.latency = clock.now - start
            return fallback
        }

        // Roadmap item 19: one read-only dry run of an eligible on-device
        // command, then at most one on-device retry with the observation.
        var dryRunExecuted = false
        var dryRunSeconds: Double?
        var dryRunRetried = false
        var dryRunRetrySeconds: Double?
        if features.dryRunFeedback, dryRunOptIn, let dryRunner, !escalated,
           final.proposal.source == .onDevice, !final.hasErrors,
           classifier.assess(final.proposal.command).level == .safe,
           DryRunAllowlist.allows(final.proposal.command),
           let observation = await dryRunner.dryRun(final.proposal.command, context: context) {
            dryRunExecuted = true
            dryRunSeconds = observation.durationSeconds
            if observation.indicatesFailure {
                var request = retryRequest(after: final, base: base)
                request.dryRunObservation = observation
                dryRunRetried = true
                let retryStart = Date()
                // The retry is not dry-run again and gets no extra lint
                // retry. A throw keeps the original command.
                if let retried = try? await attempt(primary, request, number: &attempts) {
                    final = retried
                    pipedInputRepair = nil
                }
                dryRunRetrySeconds = Date().timeIntervalSince(retryStart)
            }
        }

        progress(.assessing)
        let risk = classifier.assess(final.proposal.command)
        return AgentResult(
            proposal: final.proposal, risk: risk, issues: final.issues, attempts: attempts,
            escalated: escalated, escalationError: escalationError, escalationTrigger: escalationTrigger,
            latency: clock.now - start, fixes: final.fixes, retries: retries,
            pipedInputRepair: pipedInputRepair,
            dryRunExecuted: dryRunExecuted, dryRunSeconds: dryRunSeconds,
            dryRunRetried: dryRunRetried, dryRunRetrySeconds: dryRunRetrySeconds,
            probeExecuted: probeExecuted, probeID: probeID, probeSeconds: probeSeconds
        )
    }

    /// Explains a command, or an error passed in `context.stdinExcerpt`.
    /// Uses the remote generator for `.always`, and as a fallback for `.onFailure`.
    public func explain(_ text: String, context: ShellContext) async throws -> String {
        if escalation == .always, let remote {
            return try await remote.explain(text, context: context)
        }
        do {
            return try await primary.explain(text, context: context)
        } catch {
            guard escalation == .onFailure, let remote else { throw error }
            progress(.escalating(to: remote.name))
            return try await remote.explain(text, context: context)
        }
    }

    /// One generate-and-validate round. Under mechanicalFixes the command is
    /// rewritten before lint; under broadRetry the issues get general hints.
    private func attempt(_ generator: any CommandGenerating, _ request: GenerationRequest, number: inout Int) async throws -> Attempt {
        number += 1
        progress(.generating(attempt: number, generator: generator.name))
        var proposal = try await generator.propose(request)
        var fixes: [AppliedFix] = []
        if features.mechanicalFixes, let repairer {
            let repair = repairer.repair(proposal.command)
            if !repair.fixes.isEmpty {
                proposal.command = repair.command
                fixes = repair.fixes
            }
        }
        progress(.validating)
        let (issues, linted) = await checked(proposal.command, request: request)
        return Attempt(proposal: proposal, issues: issues, fixes: fixes, lintHints: linted.compactMap(\.fixHint))
    }

    /// Lint for `command`, with general hints under broadRetry and the request
    /// checker's issues under item 17, and the linter's own issues.
    func checked(_ command: String, request: GenerationRequest) async -> (issues: [ValidationIssue], linted: [ValidationIssue]) {
        let linted = await validator.validate(command, context: request.context)
        var issues = linted
        if features.broadRetry, let advisor { issues = linted.map(advisor.remediated) }
        if checksRequest, let requestChecker {
            issues = Self.merged(issues, requestChecker.check(request: request.request, command: command))
        }
        return (issues, linted)
    }

    /// True when a switch of roadmap item 17 asks for the request checker.
    var checksRequest: Bool { features.requestRules || features.slotCoverage }

    /// The linter's issues with the request checker's added: errors first,
    /// then warnings, each group in that order, without duplicates. With no
    /// checker issues the linter's list comes back as it was. The checker's
    /// fix hints are not lint hints, so the broadRetry re-query never uses them.
    static func merged(_ linted: [ValidationIssue], _ checked: [ValidationIssue]) -> [ValidationIssue] {
        let extra = checked.filter { !linted.contains($0) }
        guard !extra.isEmpty else { return linted }
        var out: [ValidationIssue] = []
        for severity in [ValidationIssue.Severity.error, .warning] {
            for issue in linted + extra where issue.severity == severity && !out.contains(issue) { out.append(issue) }
        }
        return out
    }

    /// The request an escalation may send. A dry-run observation belongs only
    /// to the one on-device dry-run retry, and a probe observation only to the
    /// first on-device generation; neither is forwarded to a remote endpoint
    /// (roadmap items 19, 20 and 27).
    static func escalationRequest(from request: GenerationRequest) -> GenerationRequest {
        var out = request
        out.dryRunObservation = nil
        out.probeObservation = nil
        return out
    }
}

/// Errors the agent raises itself.
public enum AgentError: Error, LocalizedError, Sendable {
    case noProposal

    public var errorDescription: String? {
        switch self {
        case .noProposal: "no generator produced a command"
        }
    }
}

/// One generate-and-validate round.
struct Attempt {
    var proposal: Proposal
    var issues: [ValidationIssue]
    /// Rewrites applied to `proposal.command` before it was validated.
    var fixes: [AppliedFix] = []
    /// The fix hints the validator wrote, before the advisor added any general ones.
    var lintHints: [String] = []

    var errorCount: Int { issues.filter { $0.severity == .error }.count }
    var hasErrors: Bool { errorCount > 0 }

    /// The base request with this attempt's command and issues as feedback.
    func retryRequest(from base: GenerationRequest) -> GenerationRequest {
        var next = base
        next.feedback = issues
        next.previousCommand = proposal.command
        return next
    }
}
