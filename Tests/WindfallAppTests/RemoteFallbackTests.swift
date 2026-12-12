import Testing
import WindfallKit
@testable import WindfallApp

/// Under `.always`, a failed remote call (network, quota, a PCC guardrail
/// refusal) falls back to the on-device model instead of failing the request.
@Suite struct RemoteFallbackTests {
    func agent(_ primary: FakeGenerator, remote: FakeGenerator) -> Agent {
        Agent(retriever: FakeRetriever(recipes: sampleRecipes()), primary: primary, remote: remote,
              validator: FakeValidator(), classifier: FakeClassifier(), escalation: .always)
    }

    @Test func remoteFailureFallsBackToOnDevice() async throws {
        let primary = FakeGenerator(commands: ["ls -la"])
        let remote = FakeGenerator(name: "fm/pcc", source: .remote(provider: "fm", model: "pcc"), commands: [nil])
        let out = try await agent(primary, remote: remote).propose("list", context: sampleContext())
        #expect(out.proposal.command == "ls -la")
        #expect(out.proposal.source == .onDevice)
        #expect(!out.escalated)
        #expect(out.escalationError == "fm/pcc: boom")
        #expect(remote.calls == 1)
        #expect(primary.calls == 1)
        #expect(out.attempts == 2)
    }

    @Test func widgetSummaryMentionsTheFallback() async throws {
        let primary = FakeGenerator(commands: ["ls -la"])
        let remote = FakeGenerator(name: "fm/pcc", commands: [nil])
        let out = try await agent(primary, remote: remote).propose("list", context: sampleContext())
        #expect(ProposalFormatter.compact(out).contains("used the on-device model, remote failed: fm/pcc: boom"))
    }

    @Test func retriesAfterFallbackStayOnDevice() async throws {
        let primary = FakeGenerator(commands: ["ls bad", "ls"])
        let remote = FakeGenerator(name: "fm/pcc", commands: [nil, "never"])
        let out = try await agent(primary, remote: remote).propose("list", context: sampleContext())
        #expect(out.proposal.command == "ls")
        #expect(remote.calls == 1)
        #expect(primary.calls == 2)
    }

    @Test func fallbackGetsTheSameExamples() async throws {
        let primary = FakeGenerator(commands: ["ls"])
        let remote = FakeGenerator(name: "fm/pcc", commands: [nil])
        _ = try await agent(primary, remote: remote).propose("list", context: sampleContext())
        let sentRemote = try #require(remote.requests.current.first)
        let sentLocal = try #require(primary.requests.current.first)
        #expect(sentLocal.examples == sentRemote.examples)
        #expect(sentLocal.request == sentRemote.request)
    }

    @Test func bothFailingStillThrows() async {
        let primary = FakeGenerator(commands: [nil])
        let remote = FakeGenerator(name: "fm/pcc", commands: [nil])
        await #expect(throws: (any Error).self) {
            _ = try await agent(primary, remote: remote).propose("list", context: sampleContext())
        }
    }

    @Test func remoteSuccessDoesNotTouchOnDevice() async throws {
        let primary = FakeGenerator(commands: ["never"])
        let remote = FakeGenerator(name: "fm/pcc", commands: ["ls"])
        let out = try await agent(primary, remote: remote).propose("list", context: sampleContext())
        #expect(out.proposal.command == "ls")
        #expect(out.escalated)
        #expect(out.escalationError == nil)
        #expect(primary.calls == 0)
    }

    /// The eval turns the fallback off, so a remote run never scores an on-device answer.
    @Test func fallbackCanBeTurnedOff() async {
        let primary = FakeGenerator(commands: ["ls -la"])
        let remote = FakeGenerator(name: "fm/pcc", source: .remote(provider: "fm", model: "pcc"), commands: [nil])
        let agent = Agent(retriever: FakeRetriever(recipes: sampleRecipes()), primary: primary, remote: remote,
                          validator: FakeValidator(), classifier: FakeClassifier(), escalation: .always,
                          fallsBackOnRemoteError: false)
        await #expect(throws: (any Error).self) {
            _ = try await agent.propose("list", context: sampleContext())
        }
        #expect(primary.calls == 0)
    }
}
