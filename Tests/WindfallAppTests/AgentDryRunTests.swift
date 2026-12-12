import Foundation
import Testing
import WindfallKit
@testable import WindfallApp

private final class FakeDryRunner: DryRunning, @unchecked Sendable {
    private let script: Recorder<[DryRunObservation?]>
    let calls = Recorder<[(command: String, context: ShellContext)]>([])

    init(_ observations: [DryRunObservation?]) {
        script = Recorder(observations)
    }

    func dryRun(_ command: String, context: ShellContext) async -> DryRunObservation? {
        calls.with { $0.append((command, context)) }
        return script.with { $0.isEmpty ? nil : $0.removeFirst() }
    }
}

/// Returns destructive for a chosen command, so eligibility can be tested
/// independently of the allowlist.
private struct StubClassifier: RiskClassifying {
    var unsafe: String
    func assess(_ command: String) -> RiskAssessment {
        command == unsafe ? RiskAssessment(level: .destructive, reasons: ["test"]) : RiskAssessment(level: .safe)
    }
}

@Suite struct AgentDryRunTests {
    let retriever = FakeRetriever(recipes: sampleRecipes())

    var features: HarnessFeatures {
        var features = HarnessFeatures.baseline
        features.dryRunFeedback = true
        return features
    }

    func agent(
        _ primary: FakeGenerator, remote: FakeGenerator? = nil,
        escalation: EscalationPolicy = .never,
        features: HarnessFeatures? = nil,
        classifier: any RiskClassifying = FakeClassifier(),
        dryRunner: (any DryRunning)? = nil,
        dryRunOptIn: Bool = true
    ) -> Agent {
        Agent(
            retriever: retriever, primary: primary, remote: remote,
            validator: FakeValidator(), classifier: classifier, escalation: escalation,
            features: features ?? self.features, dryRunner: dryRunner, dryRunOptIn: dryRunOptIn
        )
    }

    static let success = DryRunObservation(exitStatus: "0", stdout: "ok", durationSeconds: 0.01)

    @Test func switchOffDoesNotDryRun() async throws {
        let primary = FakeGenerator(commands: ["ls -la"])
        let runner = FakeDryRunner([Self.success])
        var off = HarnessFeatures.baseline
        off.dryRunFeedback = false
        let out = try await agent(primary, features: off, dryRunner: runner).propose("list", context: sampleContext())
        #expect(out.proposal.command == "ls -la")
        #expect(runner.calls.current.isEmpty)
        #expect(!out.dryRunExecuted && out.dryRunSeconds == nil && !out.dryRunRetried)
    }

    @Test func optOutDoesNotDryRun() async throws {
        let primary = FakeGenerator(commands: ["ls -la"])
        let runner = FakeDryRunner([Self.success])
        let out = try await agent(primary, dryRunner: runner, dryRunOptIn: false).propose("list", context: sampleContext())
        #expect(runner.calls.current.isEmpty)
        #expect(!out.dryRunExecuted)
    }

    @Test func successRunsOnceAndMakesNoExtraModelCall() async throws {
        let primary = FakeGenerator(commands: ["ls -la"])
        let runner = FakeDryRunner([Self.success])
        let out = try await agent(primary, dryRunner: runner).propose("list", context: sampleContext())
        #expect(out.proposal.command == "ls -la")
        #expect(out.attempts == 1)
        #expect(primary.calls == 1)
        #expect(runner.calls.current.map(\.command) == ["ls -la"])
        #expect(out.dryRunExecuted)
        #expect(out.dryRunSeconds == 0.01)
        #expect(!out.dryRunRetried)
        #expect(out.dryRunRetrySeconds == nil)
    }

    @Test func nonzeroExitMakesExactlyOneRetryWithTheObservation() async throws {
        let primary = FakeGenerator(commands: ["ls -la", "ls -lb"])
        let runner = FakeDryRunner([
            DryRunObservation(exitStatus: "2", stdout: "", stderr: "bad flag", durationSeconds: 0.02),
            Self.success,
        ])
        let out = try await agent(primary, dryRunner: runner).propose("list", context: sampleContext())
        #expect(out.proposal.command == "ls -lb")
        #expect(out.attempts == 2)
        #expect(primary.calls == 2)
        #expect(runner.calls.current.map(\.command) == ["ls -la"])
        #expect(out.dryRunExecuted)
        #expect(out.dryRunRetried)
        #expect(out.dryRunSeconds == 0.02)
        #expect(out.dryRunRetrySeconds != nil)
        let retry = primary.requests.current[1]
        #expect(retry.previousCommand == "ls -la")
        #expect(retry.dryRunObservation?.exitStatus == "2")
        #expect(retry.dryRunObservation?.stderr == "bad flag")
    }

    @Test func stderrWithExitZeroAlsoRetries() async throws {
        let primary = FakeGenerator(commands: ["ls -la", "ls -lb"])
        let runner = FakeDryRunner([
            DryRunObservation(exitStatus: "0", stderr: "warning"),
        ])
        let out = try await agent(primary, dryRunner: runner).propose("list", context: sampleContext())
        #expect(out.proposal.command == "ls -lb")
        #expect(out.dryRunRetried)
        #expect(primary.requests.current[1].dryRunObservation != nil)
    }

    @Test func retryThrowKeepsTheOriginal() async throws {
        let primary = FakeGenerator(commands: ["ls -la", nil])
        let runner = FakeDryRunner([
            DryRunObservation(exitStatus: "1", stderr: "nope", durationSeconds: 0.03),
        ])
        let out = try await agent(primary, dryRunner: runner).propose("list", context: sampleContext())
        #expect(out.proposal.command == "ls -la")
        #expect(out.attempts == 2)
        #expect(primary.calls == 2)
        #expect(out.dryRunExecuted && out.dryRunRetried)
        #expect(out.dryRunRetrySeconds != nil)
        #expect(runner.calls.current.count == 1)
    }

    @Test func remoteFinalCommandIsNeverDryRun() async throws {
        let primary = FakeGenerator(commands: ["ls bad", "ls bad"])
        let remote = FakeGenerator(name: "fm/pcc", source: .remote(provider: "fm", model: "pcc"), commands: ["ls -la"])
        let runner = FakeDryRunner([Self.success])
        let out = try await agent(primary, remote: remote, escalation: .onFailure, dryRunner: runner)
            .propose("list", context: sampleContext())
        #expect(out.escalated)
        #expect(out.proposal.command == "ls -la")
        #expect(runner.calls.current.isEmpty)
        #expect(!out.dryRunExecuted)
        #expect(remote.requests.current.allSatisfy { $0.dryRunObservation == nil })
    }

    @Test func unsafeCommandIsNeverDryRun() async throws {
        let primary = FakeGenerator(commands: ["ls -la"])
        let runner = FakeDryRunner([Self.success])
        let out = try await agent(
            primary, classifier: StubClassifier(unsafe: "ls -la"), dryRunner: runner
        ).propose("list", context: sampleContext())
        #expect(runner.calls.current.isEmpty)
        #expect(!out.dryRunExecuted)
        #expect(out.risk.level == .destructive)
    }

    @Test func notAllowlistedCommandIsNeverDryRun() async throws {
        let primary = FakeGenerator(commands: ["sort names.txt"])
        let runner = FakeDryRunner([Self.success])
        let out = try await agent(primary, dryRunner: runner).propose("sort", context: sampleContext())
        #expect(runner.calls.current.isEmpty)
        #expect(!out.dryRunExecuted)
    }

    @Test func noObservationReachesAnEscalationRequest() async throws {
        // The remote fails under `.always`, the primary answers, and the dry
        // run's retry throws. The remote request was already made and must
        // carry no observation.
        let primary = FakeGenerator(commands: ["ls -la", nil])
        let remote = FakeGenerator(name: "fm/pcc", source: .remote(provider: "fm", model: "pcc"), commands: [nil])
        let runner = FakeDryRunner([
            DryRunObservation(exitStatus: "1", stderr: "nope", durationSeconds: 0.01),
        ])
        let out = try await agent(primary, remote: remote, escalation: .always, dryRunner: runner)
            .propose("list", context: sampleContext())
        #expect(out.proposal.command == "ls -la")
        #expect(!out.escalated)
        #expect(out.dryRunRetried)
        #expect(remote.requests.current.allSatisfy { $0.dryRunObservation == nil })
        #expect(primary.requests.current[1].dryRunObservation != nil)
    }

    @Test func finalRiskIsAssessedOnTheRetryCommand() async throws {
        let primary = FakeGenerator(commands: ["ls -la", "mv a b"])
        let classifier = FakeClassifier()
        let runner = FakeDryRunner([
            DryRunObservation(exitStatus: "1", stderr: "nope"),
        ])
        let out = try await agent(primary, classifier: classifier, dryRunner: runner)
            .propose("move", context: sampleContext())
        #expect(out.proposal.command == "mv a b")
        #expect(classifier.assessed.current.last == "mv a b")
        #expect(out.risk.level == .caution)
        // The retry is not dry-run again, even though it is allowlist-adjacent.
        #expect(runner.calls.current.count == 1)
    }
}