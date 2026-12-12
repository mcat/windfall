import Foundation
import Testing
import WindfallKit
@testable import WindfallApp

private final class FakeProbeRunner: ProbeRunning, @unchecked Sendable {
    private let script: Recorder<[ProbeObservation?]>
    let calls = Recorder<[(probe: Probe, context: ShellContext)]>([])

    init(_ observations: [ProbeObservation?]) {
        script = Recorder(observations)
    }

    func probe(_ probe: Probe, context: ShellContext) async -> ProbeObservation? {
        calls.with { $0.append((probe, context)) }
        return script.with { $0.isEmpty ? nil : $0.removeFirst() }
    }
}

/// Roadmap item 27: one harness-selected probe before the first on-device
/// generation, with no extra model call and no forwarding.
@Suite struct AgentProbeTests {
    static let observation = ProbeObservation(
        probeID: "listing", command: "ls -la", exitStatus: "0",
        stdout: "todo.txt\n", durationSeconds: 0.02
    )

    private func features() -> HarnessFeatures {
        var features = HarnessFeatures.baseline
        features.probeStep = true
        return features
    }

    private func agent(
        _ primary: FakeGenerator,
        retriever: any RecipeRetrieving = FakeRetriever(recipes: sampleRecipes()),
        remote: FakeGenerator? = nil,
        escalation: EscalationPolicy = .never,
        features: HarnessFeatures? = nil,
        probeRunner: (any ProbeRunning)? = nil
    ) -> Agent {
        Agent(
            retriever: retriever, primary: primary, remote: remote,
            validator: FakeValidator(), classifier: FakeClassifier(),
            escalation: escalation, features: features ?? self.features(),
            probeRunner: probeRunner
        )
    }

    @Test func switchOffMakesNoProbeCall() async throws {
        let primary = FakeGenerator(commands: ["ls -lt"])
        let runner = FakeProbeRunner([Self.observation])
        var off = HarnessFeatures.baseline
        off.probeStep = false
        let out = try await agent(primary, features: off, probeRunner: runner)
            .propose("which file in this folder is newest?", context: sampleContext())
        #expect(out.proposal.command == "ls -lt")
        #expect(runner.calls.current.isEmpty)
        #expect(!out.probeExecuted && out.probeID == nil && out.probeSeconds == nil)
        #expect(primary.requests.current.allSatisfy { $0.probeObservation == nil })
    }

    @Test func oneProbeAndOneModelCall() async throws {
        let primary = FakeGenerator(commands: ["ls -lt"])
        let runner = FakeProbeRunner([Self.observation])
        let out = try await agent(primary, probeRunner: runner)
            .propose("which file in this folder is newest?", context: sampleContext())
        #expect(out.proposal.command == "ls -lt")
        #expect(out.attempts == 1)
        #expect(primary.calls == 1)
        #expect(runner.calls.current.map(\.probe.id) == ["listing"])
        #expect(primary.requests.current[0].probeObservation == Self.observation)
        #expect(out.probeExecuted)
        #expect(out.probeID == "listing")
        #expect(out.probeSeconds == 0.02)
    }

    @Test func retriesClearTheObservation() async throws {
        let primary = FakeGenerator(commands: ["ls bad", "ls -lt"])
        let runner = FakeProbeRunner([Self.observation])
        let out = try await agent(primary, probeRunner: runner)
            .propose("which file in this folder is newest?", context: sampleContext())
        #expect(out.proposal.command == "ls -lt")
        #expect(out.attempts == 2)
        #expect(primary.calls == 2)
        #expect(primary.requests.current[0].probeObservation != nil)
        #expect(primary.requests.current[1].probeObservation == nil)
        #expect(runner.calls.current.count == 1)
    }

    @Test func exactMatchShortcutRunsNoProbe() async throws {
        let recipe = Recipe(request: "list files", command: "ls -la", risk: .safe)
        let primary = FakeGenerator(commands: ["ls -lt"])
        let runner = FakeProbeRunner([Self.observation])
        var features = features()
        features.exactMatchShortcut = true
        let out = try await agent(
            primary, retriever: FakeRetriever(recipes: [recipe]),
            features: features, probeRunner: runner
        ).propose("list files", context: sampleContext())
        #expect(out.proposal.source == .recipe(reason: Agent.exactMatchReason))
        #expect(out.attempts == 0)
        #expect(primary.calls == 0)
        #expect(runner.calls.current.isEmpty)
        #expect(!out.probeExecuted)
    }

    @Test func remoteFirstNeverProbes() async throws {
        let primary = FakeGenerator(commands: ["ls -lt"])
        let remote = FakeGenerator(
            name: "fm/pcc", source: .remote(provider: "fm", model: "pcc"), commands: ["ls -la"]
        )
        let runner = FakeProbeRunner([Self.observation])
        let out = try await agent(primary, remote: remote, escalation: .always, probeRunner: runner)
            .propose("which file in this folder is newest?", context: sampleContext())
        #expect(out.escalated)
        #expect(out.proposal.command == "ls -la")
        #expect(runner.calls.current.isEmpty)
        #expect(!out.probeExecuted)
        #expect(remote.requests.current.allSatisfy { $0.probeObservation == nil })
    }

    @Test func escalationNeverReceivesTheObservation() async throws {
        let primary = FakeGenerator(commands: ["ls bad", "ls bad"])
        let remote = FakeGenerator(
            name: "fm/pcc", source: .remote(provider: "fm", model: "pcc"), commands: ["ls -la"]
        )
        let runner = FakeProbeRunner([Self.observation])
        let out = try await agent(primary, remote: remote, escalation: .onFailure, probeRunner: runner)
            .propose("which file in this folder is newest?", context: sampleContext())
        #expect(out.escalated)
        #expect(out.proposal.command == "ls -la")
        #expect(primary.requests.current[0].probeObservation != nil)
        #expect(primary.requests.current[1].probeObservation == nil)
        #expect(remote.requests.current.allSatisfy { $0.probeObservation == nil })
        #expect(out.probeExecuted)
    }

    @Test func runnerReturningNilLeavesTheRequestAlone() async throws {
        let primary = FakeGenerator(commands: ["ls -lt"])
        let runner = FakeProbeRunner([nil])
        let out = try await agent(primary, probeRunner: runner)
            .propose("which file in this folder is newest?", context: sampleContext())
        #expect(out.attempts == 1)
        #expect(primary.calls == 1)
        #expect(runner.calls.current.count == 1)
        #expect(primary.requests.current[0].probeObservation == nil)
        #expect(!out.probeExecuted)
    }

    @Test func selectorMissRunsNoProbe() async throws {
        let primary = FakeGenerator(commands: ["echo hi"])
        let runner = FakeProbeRunner([Self.observation])
        let out = try await agent(primary, probeRunner: runner)
            .propose("make me a sandwich", context: sampleContext())
        #expect(runner.calls.current.isEmpty)
        #expect(!out.probeExecuted)
        #expect(primary.requests.current[0].probeObservation == nil)
    }
}