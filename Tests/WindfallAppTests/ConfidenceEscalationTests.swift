import Foundation
import Testing
import WindfallKit
@testable import WindfallApp

/// Fixed retrieval hits, so the score's boundaries are exact.
private struct FixedRetriever: RecipeRetrieving {
    let hits: [ScoredRecipe]
    func top(_ k: Int, for request: String) -> [ScoredRecipe] { Array(hits.prefix(k)) }
}

/// Every command has one warning and no error.
private struct WarningValidator: CommandValidating {
    func validate(_ command: String) async -> [ValidationIssue] {
        [ValidationIssue(severity: .warning, message: "careful")]
    }
}

/// "warn" has a warning, "bad" an error, everything else is clean.
private struct MixedValidator: CommandValidating {
    func validate(_ command: String) async -> [ValidationIssue] {
        if command.contains("bad") { return [ValidationIssue(severity: .error, message: "bad flag")] }
        if command.contains("warn") { return [ValidationIssue(severity: .warning, message: "careful")] }
        return []
    }
}

private final class FakeDryRunner: DryRunning, @unchecked Sendable {
    private let script: Recorder<[DryRunObservation?]>
    let calls = Recorder<[String]>([])

    init(_ observations: [DryRunObservation?]) { script = Recorder(observations) }

    func dryRun(_ command: String, context: ShellContext) async -> DryRunObservation? {
        calls.with { $0.append(command) }
        return script.with { $0.isEmpty ? nil : $0.removeFirst() }
    }
}

@Suite struct ConfidenceEscalationTests {
    static let lowRecipe = Recipe(request: "unrelated words", command: "zzz", tags: ["misc"], risk: .safe)
    static let lowHits = [
        ScoredRecipe(recipe: lowRecipe, score: 1),
        ScoredRecipe(recipe: Recipe(request: "another", command: "yyy", risk: .safe), score: 0.5),
    ]

    var on: HarnessFeatures {
        var features = HarnessFeatures.baseline
        features.confidenceEscalation = true
        return features
    }

    func agent(
        _ primary: FakeGenerator, remote: FakeGenerator? = nil,
        retriever: any RecipeRetrieving, validator: any CommandValidating = FakeValidator(),
        escalation: EscalationPolicy = .onFailure, features: HarnessFeatures? = nil,
        dryRunner: (any DryRunning)? = nil
    ) -> Agent {
        Agent(
            retriever: retriever, primary: primary, remote: remote, validator: validator,
            classifier: FakeClassifier(), escalation: escalation, features: features ?? on,
            dryRunner: dryRunner, dryRunOptIn: dryRunner != nil
        )
    }

    // MARK: - Signals

    @Test func scoreBoundariesAreStrict() {
        let top = ScoredRecipe(
            recipe: Recipe(request: "alpha", command: "x", risk: .safe), score: 8.0
        )
        let signals = ConfidenceEscalation.signals(
            request: "alpha beta gamma delta", retrieved: [top], issues: [], risk: .safe,
            finalCommand: "x"
        )
        #expect(signals.topScore == 8.0)
        #expect(signals.queryTermCoverage == 0.25)
        #expect(signals.score == 0)
        #expect(!signals.shouldEscalate)
    }

    @Test func lowRetrievalNeedsCorroboration() {
        let signals = ConfidenceEscalation.signals(
            request: "alpha beta", retrieved: Self.lowHits, issues: [], risk: .safe,
            finalCommand: "ls"
        )
        #expect(signals.topScore == 1)
        #expect(signals.queryTermCoverage == 0)
        #expect(signals.score == 2)
        #expect(!signals.shouldEscalate)
    }

    @Test func eachSignalAddsItsPoints() {
        let warning = [ValidationIssue(severity: .warning, message: "w")]
        let error = [ValidationIssue(severity: .error, message: "e")]
        func score(
            _ issues: [ValidationIssue] = [], risk: RiskLevel = .safe, nonTop: Bool = false
        ) -> Int {
            ConfidenceSignals(
                topScore: 20, queryTermCoverage: 1, lintErrors: issues.filter { $0.severity == .error }.count,
                lintWarnings: issues.filter { $0.severity == .warning }.count,
                risk: risk, nonTopExample: nonTop
            ).score
        }
        #expect(score() == 0)
        #expect(score(warning) == 1)
        #expect(score(error) == 3)
        #expect(score(risk: .caution) == 1)
        #expect(score(risk: .destructive) == 2)
        #expect(score(nonTop: true) == 1)
        #expect(score(warning, risk: .caution, nonTop: true) == 3)
    }

    @Test func nonTopMeansStrictlyBelowTheTopScore() {
        let top = ScoredRecipe(recipe: Recipe(request: "a", command: "top", risk: .safe), score: 10)
        let tied = ScoredRecipe(recipe: Recipe(request: "b", command: "tied", risk: .safe), score: 10)
        let lower = ScoredRecipe(recipe: Recipe(request: "c", command: "lower", risk: .safe), score: 9)
        #expect(!ConfidenceEscalation.signals(
            request: "x", retrieved: [top, tied], issues: [], risk: .safe, finalCommand: "tied"
        ).nonTopExample)
        #expect(ConfidenceEscalation.signals(
            request: "x", retrieved: [top, tied, lower], issues: [], risk: .safe, finalCommand: "lower"
        ).nonTopExample)
        #expect(!ConfidenceEscalation.signals(
            request: "x", retrieved: [top, lower], issues: [], risk: .safe, finalCommand: "top"
        ).nonTopExample)
    }

    @Test func noRetrievedRecipeIsLowOnBothRetrievalSignals() {
        let signals = ConfidenceEscalation.signals(
            request: "alpha", retrieved: [], issues: [], risk: .safe, finalCommand: "ls"
        )
        #expect(signals.topScore == 0)
        #expect(signals.queryTermCoverage == 0)
        #expect(signals.score == 2)
    }

    @Test func queryTermCoverageUsesContentTerms() {
        let recipe = Recipe(request: "list files", command: "ls -la", tags: ["files"], risk: .safe)
        #expect(QueryTermCoverage.coverage(request: "list files", recipe: recipe) == 1)
        #expect(QueryTermCoverage.coverage(request: "the files", recipe: recipe) == 1)
        #expect(QueryTermCoverage.coverage(request: "list files sorted", recipe: recipe) == 2.0 / 3.0)
        #expect(QueryTermCoverage.coverage(request: "the and", recipe: recipe) == 1)
    }

    // MARK: - Decisions

    @Test func lowConfidenceEscalatesOnce() async throws {
        let primary = FakeGenerator(commands: ["ls -la"])
        let remote = FakeGenerator(name: "fm/pcc", source: .remote(provider: "fm", model: "pcc"), commands: ["ls -lb"])
        let out = try await agent(
            primary, remote: remote, retriever: FixedRetriever(hits: Self.lowHits),
            validator: WarningValidator()
        ).propose("list files", context: sampleContext())
        #expect(out.escalated)
        #expect(out.escalationTrigger == .confidence)
        #expect(out.proposal.command == "ls -lb")
        #expect(primary.calls == 1)
        #expect(remote.calls == 1)
        #expect(remote.requests.current.first?.dryRunObservation == nil)
    }

    @Test func switchOffDoesNotEscalate() async throws {
        let primary = FakeGenerator(commands: ["ls -la"])
        let remote = FakeGenerator(name: "fm/pcc", source: .remote(provider: "fm", model: "pcc"), commands: ["ls -lb"])
        var off = HarnessFeatures.baseline
        off.confidenceEscalation = false
        let out = try await agent(
            primary, remote: remote, retriever: FixedRetriever(hits: Self.lowHits),
            validator: WarningValidator(), features: off
        ).propose("list files", context: sampleContext())
        #expect(!out.escalated)
        #expect(out.escalationTrigger == nil)
        #expect(remote.calls == 0)
    }

    @Test func neverAndNoRemoteDoNotEscalate() async throws {
        let primary = FakeGenerator(commands: ["ls -la"])
        let remote = FakeGenerator(name: "fm/pcc", source: .remote(provider: "fm", model: "pcc"), commands: ["ls -lb"])
        let never = try await agent(
            primary, remote: remote, retriever: FixedRetriever(hits: Self.lowHits),
            validator: WarningValidator(), escalation: .never
        ).propose("list files", context: sampleContext())
        #expect(!never.escalated && remote.calls == 0)

        let noRemote = try await agent(
            FakeGenerator(commands: ["ls -la"]), retriever: FixedRetriever(hits: Self.lowHits),
            validator: WarningValidator()
        ).propose("list files", context: sampleContext())
        #expect(!noRemote.escalated)
        #expect(noRemote.escalationTrigger == nil)
    }

    @Test func failureEscalationTakesPrecedence() async throws {
        let primary = FakeGenerator(commands: ["bad"])
        let remote = FakeGenerator(name: "fm/pcc", source: .remote(provider: "fm", model: "pcc"), commands: ["ls"])
        let out = try await agent(
            primary, remote: remote, retriever: FixedRetriever(hits: Self.lowHits)
        ).propose("list files", context: sampleContext())
        #expect(out.escalated)
        #expect(out.escalationTrigger == .failure)
    }

    @Test func highConfidenceStaysOnDevice() async throws {
        let recipe = Recipe(request: "list files", command: "ls -la", tags: ["files"], risk: .safe)
        let hits = [ScoredRecipe(recipe: recipe, score: 20)]
        let primary = FakeGenerator(commands: ["ls -la"])
        let remote = FakeGenerator(name: "fm/pcc", source: .remote(provider: "fm", model: "pcc"), commands: ["other"])
        let out = try await agent(
            primary, remote: remote, retriever: FixedRetriever(hits: hits)
        ).propose("list files", context: sampleContext())
        #expect(!out.escalated)
        #expect(out.escalationTrigger == nil)
        #expect(remote.calls == 0)
    }

    @Test func alwaysFallbackIsNotSentBackToTheRemote() async throws {
        let primary = FakeGenerator(commands: ["ls -la"])
        let remote = FakeGenerator(name: "fm/pcc", source: .remote(provider: "fm", model: "pcc"), commands: [nil])
        let out = try await agent(
            primary, remote: remote, retriever: FixedRetriever(hits: Self.lowHits),
            validator: WarningValidator(), escalation: .always
        ).propose("list files", context: sampleContext())
        #expect(!out.escalated)
        #expect(out.escalationTrigger == nil)
        #expect(primary.calls == 1)
        #expect(remote.calls == 1)
    }

    @Test func dryRunRetryDoesNotEscalate() async throws {
        let primary = FakeGenerator(commands: ["ls -la", "ls warn"])
        let remote = FakeGenerator(name: "fm/pcc", source: .remote(provider: "fm", model: "pcc"), commands: ["remote"])
        let runner = FakeDryRunner([
            DryRunObservation(exitStatus: "2", stderr: "bad flag", durationSeconds: 0.01),
        ])
        var features = on
        features.dryRunFeedback = true
        let out = try await agent(
            primary, remote: remote, retriever: FixedRetriever(hits: Self.lowHits),
            validator: MixedValidator(), features: features, dryRunner: runner
        ).propose("list files", context: sampleContext())
        #expect(out.dryRunRetried)
        #expect(out.proposal.command == "ls warn")
        #expect(!out.escalated)
        #expect(out.escalationTrigger == nil)
        #expect(remote.calls == 0)
    }

    @Test func escalationRequestClearsDryRunObservation() {
        let observation = DryRunObservation(exitStatus: "1", stdout: "secret", stderr: "probe", durationSeconds: 0.1)
        let request = GenerationRequest(
            request: "list", context: sampleContext(), feedback: [],
            previousCommand: "ls", dryRunObservation: observation
        )
        let cleared = Agent.escalationRequest(from: request)
        #expect(cleared.dryRunObservation == nil)
        #expect(cleared.request == "list")
        #expect(cleared.previousCommand == "ls")
    }

    @Test func remoteProfileRetryAppliesOnlyToTheRemoteFirstGenerator() async throws {
        let primary = FakeGenerator(commands: ["local"])
        let remote = FakeGenerator(name: "fm/pcc", source: .remote(provider: "fm", model: "pcc"), commands: ["bad", "good"])
        let agent = Agent(
            retriever: FixedRetriever(hits: Self.lowHits), primary: primary, remote: remote,
            validator: FakeValidator(), classifier: FakeClassifier(), escalation: .always,
            retry: RetryPolicy(maxRetries: 1, triggers: [.error]),
            remoteRetry: RetryPolicy(maxRetries: 0, triggers: [])
        )
        let out = try await agent.propose("list files", context: sampleContext())
        #expect(out.proposal.command == "bad")
        #expect(out.attempts == 1)
        #expect(out.retries == 0)
        #expect(remote.calls == 1)
        #expect(primary.calls == 0)
    }

    @Test func remoteProfileRetryRetriesTheEscalationCall() async throws {
        let primary = FakeGenerator(commands: ["bad"])
        let remote = FakeGenerator(name: "fm/pcc", source: .remote(provider: "fm", model: "pcc"), commands: ["bad", "good"])
        let agent = Agent(
            retriever: FixedRetriever(hits: Self.lowHits), primary: primary, remote: remote,
            validator: FakeValidator(), classifier: FakeClassifier(), escalation: .onFailure,
            retry: RetryPolicy(maxRetries: 0, triggers: []),
            remoteRetry: RetryPolicy(maxRetries: 1, triggers: [.error])
        )
        let out = try await agent.propose("list files", context: sampleContext())
        #expect(out.proposal.command == "good")
        #expect(out.escalated)
        #expect(out.escalationTrigger == .failure)
        #expect(out.attempts == 3)
        #expect(out.retries == 1)
        #expect(primary.calls == 1)
        #expect(remote.calls == 2)
    }

    @Test func aFailedRemoteRetryKeepsTheEarlierRemoteAttempt() async throws {
        let primary = FakeGenerator(commands: ["bad"])
        let remote = FakeGenerator(name: "fm/pcc", source: .remote(provider: "fm", model: "pcc"), commands: ["bad", nil])
        let agent = Agent(
            retriever: FixedRetriever(hits: Self.lowHits), primary: primary, remote: remote,
            validator: FakeValidator(), classifier: FakeClassifier(), escalation: .onFailure,
            retry: RetryPolicy(maxRetries: 0, triggers: []),
            remoteRetry: RetryPolicy(maxRetries: 1, triggers: [.error])
        )
        let out = try await agent.propose("list files", context: sampleContext())
        #expect(out.proposal.command == "bad")
        #expect(out.escalated)
        #expect(out.attempts == 3)
        #expect(out.retries == 1)
        #expect(remote.calls == 2)
    }
}
