import Foundation
import Testing
import WindfallKit
@testable import WindfallApp

/// Returns scripted commands in order, each with a session of its own, and
/// records every request, as the on-device generator does under `sessionRetry`.
struct SessionGenerator: CommandGenerating {
    final class Token: Sendable {}

    let name: String
    let script: Recorder<[String]>
    let requests = Recorder<[GenerationRequest]>([])
    let handed = Recorder<[SessionHandle]>([])

    init(name: String = "on-device", commands: [String]) {
        self.name = name
        script = Recorder(commands)
    }

    func propose(_ request: GenerationRequest) async throws -> Proposal {
        requests.with { $0.append(request) }
        guard let command = script.with({ $0.isEmpty ? nil : $0.removeFirst() }) else { throw FakeError() }
        var proposal = Proposal(command: command, explanation: "does \(command)", source: .onDevice, examplesUsed: request.examples)
        let handle = SessionHandle(Token())
        handed.with { $0.append(handle) }
        proposal.session = handle
        return proposal
    }

    func explain(_ text: String, context: ShellContext) async throws -> String { "" }
}

/// The agent's part of `HarnessFeatures.sessionRetry` (Evals/experiments/session-retry.md):
/// a retry request carries the session of the attempt it follows, only with
/// the switch on, and escalation never does. Nothing else in the loop changes.
@Suite struct AgentSessionRetryTests {
    static func agent(_ primary: SessionGenerator, remote: (any CommandGenerating)? = nil, features: HarnessFeatures,
                      maxRetries: Int = 1, escalation: EscalationPolicy = .never) -> Agent {
        Agent(retriever: FakeRetriever(recipes: sampleRecipes()), primary: primary, remote: remote, validator: FakeValidator(),
              classifier: FakeClassifier(), escalation: escalation, retry: RetryPolicy(maxRetries: maxRetries), features: features,
              advisor: FakeAdvisor())
    }

    @Test func eachRetryCarriesTheSessionOfTheAttemptItFollows() async throws {
        let primary = SessionGenerator(commands: ["widget-tool bad", "widget-tool bad --again", "widget-tool --ok"])
        let result = try await Self.agent(primary, features: features(\.sessionRetry), maxRetries: 2)
            .propose("list the widgets", context: sampleContext())
        let requests = primary.requests.current
        let handed = primary.handed.current
        #expect(requests.count == 3 && handed.count == 3)
        #expect(requests[0].session == nil)
        #expect(requests[1].session == handed[0])
        #expect(requests[2].session == handed[1])
        #expect(requests[1].previousCommand == "widget-tool bad" && requests[2].previousCommand == "widget-tool bad --again")
        #expect(result.proposal.command == "widget-tool --ok" && result.retries == 2 && result.attempts == 3)
    }

    /// With the switch off the agent hands no session on, whatever the generator keeps.
    @Test func withTheSwitchOffNoSessionIsHandedOn() async throws {
        let on = SessionGenerator(commands: ["widget-tool bad", "widget-tool --ok"])
        let off = SessionGenerator(commands: ["widget-tool bad", "widget-tool --ok"])
        let onResult = try await Self.agent(on, features: features(\.sessionRetry)).propose("list the widgets", context: sampleContext())
        let offResult = try await Self.agent(off, features: .baseline).propose("list the widgets", context: sampleContext())
        #expect(off.requests.current.allSatisfy { $0.session == nil })
        let onRetry = try #require(on.requests.current.last)
        let offRetry = try #require(off.requests.current.last)
        #expect(onRetry.request == offRetry.request && onRetry.previousCommand == offRetry.previousCommand)
        #expect(onRetry.feedback == offRetry.feedback && onRetry.examples == offRetry.examples)
        #expect(onResult.proposal.command == offResult.proposal.command)
        #expect(onResult.issues == offResult.issues && onResult.attempts == offResult.attempts && onResult.retries == offResult.retries)
    }

    /// Under broadRetry the retry follows the latest attempt, so it carries that attempt's session.
    @Test func underBroadRetryTheRetryFollowsTheLatestAttempt() async throws {
        let primary = SessionGenerator(commands: ["widget-tool bad", "widget-tool bad bad", "widget-tool --ok"])
        _ = try await Self.agent(primary, features: features(\.sessionRetry, \.broadRetry), maxRetries: 2)
            .propose("list the widgets", context: sampleContext())
        let requests = primary.requests.current
        let handed = primary.handed.current
        #expect(requests[2].session == handed[1])
        #expect(requests[2].previousCommand == "widget-tool bad bad")
    }

    /// Escalation is not a retry: the remote gets no session.
    @Test func escalationCarriesNoSession() async throws {
        let primary = SessionGenerator(commands: ["widget-tool bad", "widget-tool bad --again"])
        let remote = FakeGenerator(name: "remote", source: .remote(provider: "p", model: "m"), commands: ["widget-tool --ok"])
        let result = try await Self.agent(primary, remote: remote, features: features(\.sessionRetry), escalation: .onFailure)
            .propose("list the widgets", context: sampleContext())
        #expect(primary.requests.current.last?.session == primary.handed.current.first)
        let escalated = try #require(remote.requests.current.first)
        #expect(escalated.session == nil)
        #expect(escalated.previousCommand == "widget-tool bad --again")
        #expect(result.escalated)
    }
}
