import Testing
import WindfallKit
@testable import WindfallApp

@Suite struct AgentTests {
    let retriever = FakeRetriever(recipes: sampleRecipes())
    let classifier = FakeClassifier()

    func agent(_ primary: FakeGenerator, remote: FakeGenerator? = nil, escalation: EscalationPolicy) -> Agent {
        Agent(retriever: retriever, primary: primary, remote: remote, validator: FakeValidator(),
              classifier: classifier, escalation: escalation)
    }

    @Test func cleanFirstAttemptStopsThere() async throws {
        let primary = FakeGenerator(commands: ["ls -la"])
        let remote = FakeGenerator(name: "fm/pcc", commands: ["never"])
        let out = try await agent(primary, remote: remote, escalation: .onFailure).propose("list", context: sampleContext())
        #expect(out.proposal.command == "ls -la")
        #expect(out.attempts == 1)
        #expect(!out.escalated)
        #expect(out.issues.isEmpty)
        #expect(remote.calls == 0)
        #expect(retriever.askedK.current == [4])
        #expect(primary.requests.current[0].examples.count == 4)
    }

    @Test func retriesOnceWithFeedback() async throws {
        let primary = FakeGenerator(commands: ["ls bad", "ls"])
        let out = try await agent(primary, escalation: .never).propose("list", context: sampleContext())
        #expect(out.proposal.command == "ls")
        #expect(out.attempts == 2)
        let retry = primary.requests.current[1]
        #expect(retry.previousCommand == "ls bad")
        #expect(retry.feedback.map(\.message) == ["bad flag"])
        #expect(retry.examples.count == 4)
    }

    @Test func escalatesAfterTwoFailuresWithSameExamplesAndFeedback() async throws {
        let primary = FakeGenerator(commands: ["du bad", "du bad2"])
        let remote = FakeGenerator(name: "fm/pcc", source: .remote(provider: "fm", model: "pcc"), commands: ["du -d 1"])
        let out = try await agent(primary, remote: remote, escalation: .onFailure).propose("sizes", context: sampleContext())
        #expect(out.proposal.command == "du -d 1")
        #expect(out.escalated)
        #expect(out.attempts == 3)
        #expect(out.issues.isEmpty)
        #expect(primary.calls == 2)
        let sent = remote.requests.current[0]
        #expect(sent.previousCommand == "du bad2")
        #expect(sent.feedback.count == 1)
        #expect(sent.examples == primary.requests.current[0].examples)
    }

    @Test func neverEscalationSurfacesRemainingIssues() async throws {
        let primary = FakeGenerator(commands: ["x bad", "x bad"])
        let remote = FakeGenerator(name: "fm/pcc", commands: ["fixed"])
        let out = try await agent(primary, remote: remote, escalation: .never).propose("x", context: sampleContext())
        #expect(out.attempts == 2)
        #expect(!out.escalated)
        #expect(out.hasErrors)
        #expect(out.issues.first?.fixHint == "drop it")
        #expect(remote.calls == 0)
    }

    @Test func onFailureWithoutRemoteSurfacesIssues() async throws {
        let primary = FakeGenerator(commands: ["x bad", "y bad"])
        let out = try await agent(primary, escalation: .onFailure).propose("x", context: sampleContext())
        #expect(out.proposal.command == "y bad")
        #expect(out.hasErrors)
        #expect(!out.escalated)
    }

    @Test func remoteStillBrokenIsReturnedWithIssues() async throws {
        let primary = FakeGenerator(commands: ["a bad", "b bad"])
        let remote = FakeGenerator(name: "fm/pcc", commands: ["c bad"])
        let out = try await agent(primary, remote: remote, escalation: .onFailure).propose("x", context: sampleContext())
        #expect(out.proposal.command == "c bad")
        #expect(out.escalated)
        #expect(out.hasErrors)
    }

    @Test func alwaysGoesStraightToRemote() async throws {
        let primary = FakeGenerator(commands: ["local"])
        let remote = FakeGenerator(name: "fm/pcc", commands: ["remote"])
        let out = try await agent(primary, remote: remote, escalation: .always).propose("x", context: sampleContext())
        #expect(out.proposal.command == "remote")
        #expect(out.escalated)
        #expect(primary.calls == 0)
    }

    @Test func alwaysWithoutRemoteFallsBackToPrimary() async throws {
        let primary = FakeGenerator(commands: ["local"])
        let out = try await agent(primary, escalation: .always).propose("x", context: sampleContext())
        #expect(out.proposal.command == "local")
        #expect(!out.escalated)
    }

    @Test func failedEscalationKeepsLocalResult() async throws {
        let primary = FakeGenerator(commands: ["a bad", "b bad"])
        let remote = FakeGenerator(name: "fm/pcc", commands: [nil])
        let out = try await agent(primary, remote: remote, escalation: .onFailure).propose("x", context: sampleContext())
        #expect(out.proposal.command == "b bad")
        #expect(!out.escalated)
        #expect(out.escalationError == "fm/pcc: boom")
        #expect(out.hasErrors)
    }

    @Test func primaryErrorEscalatesOnFailure() async throws {
        let primary = FakeGenerator(commands: [nil])
        let remote = FakeGenerator(name: "fm/pcc", commands: ["ok"])
        let out = try await agent(primary, remote: remote, escalation: .onFailure).propose("x", context: sampleContext())
        #expect(out.proposal.command == "ok")
        #expect(out.escalated)
    }

    @Test func primaryErrorThrowsWhenNeverEscalating() async {
        let primary = FakeGenerator(commands: [nil])
        await #expect(throws: FakeError.self) {
            _ = try await agent(primary, escalation: .never).propose("x", context: sampleContext())
        }
    }

    @Test func failedRetryKeepsFirstAttempt() async throws {
        let primary = FakeGenerator(commands: ["a bad", nil])
        let out = try await agent(primary, escalation: .never).propose("x", context: sampleContext())
        #expect(out.proposal.command == "a bad")
        #expect(out.attempts == 2)
        #expect(out.hasErrors)
    }

    @Test func riskIsAssessedOnFinalCommand() async throws {
        let primary = FakeGenerator(commands: ["mv bad", "rm -r build"])
        let out = try await agent(primary, escalation: .never).propose("clean", context: sampleContext())
        #expect(out.risk.level == .destructive)
        #expect(classifier.assessed.current == ["rm -r build"])
    }

    @Test func progressIsReported() async throws {
        let seen = Recorder<[AgentProgress]>([])
        let primary = FakeGenerator(commands: ["ls bad", "ls"])
        let agent = Agent(retriever: retriever, primary: primary, validator: FakeValidator(), classifier: classifier,
                          escalation: .never, progress: { p in seen.with { $0.append(p) } })
        _ = try await agent.propose("x", context: sampleContext())
        #expect(seen.current.first == .retrieving)
        #expect(seen.current.contains(.retrying(errors: 1)))
        #expect(seen.current.last == .assessing)
    }

    @Test func explainFallsBackToRemote() async throws {
        let primary = FakeGenerator(commands: [], explanation: nil)
        let remote = FakeGenerator(name: "fm/pcc", commands: [], explanation: "remote says")
        let text = try await agent(primary, remote: remote, escalation: .onFailure).explain("ls", context: sampleContext())
        #expect(text == "remote says")
    }

    @Test func explainNeverEscalatingThrows() async {
        let primary = FakeGenerator(commands: [], explanation: nil)
        let remote = FakeGenerator(name: "fm/pcc", commands: [], explanation: "remote says")
        await #expect(throws: FakeError.self) {
            _ = try await agent(primary, remote: remote, escalation: .never).explain("ls", context: sampleContext())
        }
    }
}
