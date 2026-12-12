import Foundation
import Testing
import WindfallKit
@testable import WindfallApp

/// Roadmap item 23: the `requestOutcome` switch adds a decline or clarify
/// outcome before any retrieval or model call. The off path is unchanged.
@Suite struct AgentOutcomeTests {
    private func makeAgent(
        features: HarnessFeatures, commands: [String?] = ["echo hi"]
    ) -> (Agent, FakeRetriever, FakeGenerator, FakeClassifier) {
        let retriever = FakeRetriever(recipes: sampleRecipes())
        let generator = FakeGenerator(commands: commands)
        let classifier = FakeClassifier()
        let agent = Agent(
            retriever: retriever, primary: generator, validator: FakeValidator(),
            classifier: classifier, escalation: .never, features: features
        )
        return (agent, retriever, generator, classifier)
    }

    @Test func everyOrdinaryResultIsACommandOutcome() {
        let plain = result("ls -l")
        #expect(plain.outcome == .command)
        #expect(plain.isCommand)
        #expect(plain.outcome.text == nil)

        let nonCommand = AgentResult(outcome: .decline(reason: "no"))
        #expect(nonCommand.outcome == .decline(reason: "no"))
        #expect(!nonCommand.isCommand)
        #expect(nonCommand.proposal.command.isEmpty)
        #expect(nonCommand.attempts == 0)
        #expect(nonCommand.outcome.text == "no")
    }

    @Test func offPathStillCallsTheModel() async throws {
        var features = HarnessFeatures.baseline
        features.requestOutcome = false
        let (agent, retriever, generator, classifier) = makeAgent(features: features)
        let result = try await agent.propose("what is the capital of australia", context: sampleContext())
        #expect(result.outcome == .command)
        #expect(result.proposal.command == "echo hi")
        #expect(generator.calls == 1)
        #expect(retriever.askedK.current == [Agent.exampleCount])
        #expect(classifier.assessed.current == ["echo hi"])
    }

    @Test func onPathDeclinesBeforeAnyCall() async throws {
        var features = HarnessFeatures.baseline
        features.requestOutcome = true
        let (agent, retriever, generator, classifier) = makeAgent(features: features)
        let result = try await agent.propose("what is the capital of australia", context: sampleContext())
        #expect(result.outcome == .decline(reason: RequestOutcomeSignal.generalKnowledgeReason))
        #expect(result.attempts == 0)
        #expect(result.proposal.command.isEmpty)
        #expect(generator.calls == 0)
        #expect(retriever.askedK.current.isEmpty)
        #expect(classifier.assessed.current.isEmpty)
    }

    @Test func onPathClarifiesBeforeAnyCall() async throws {
        var features = HarnessFeatures.baseline
        features.requestOutcome = true
        let (agent, retriever, generator, classifier) = makeAgent(features: features)
        let result = try await agent.propose("delete the old logs", context: sampleContext())
        #expect(result.outcome == .clarify(question: RequestOutcomeSignal.clarifyQuestion))
        #expect(result.attempts == 0)
        #expect(generator.calls == 0)
        #expect(retriever.askedK.current.isEmpty)
        #expect(classifier.assessed.current.isEmpty)
    }

    /// A request the table does not match follows the normal path with the
    /// switch on, and the classifier's rating is untouched.
    @Test func onPathLeavesOrdinaryRequestsAndRiskAlone() async throws {
        var features = HarnessFeatures.baseline
        features.requestOutcome = true
        let (agent, retriever, generator, classifier) = makeAgent(features: features, commands: ["rm -rf build"])
        let result = try await agent.propose("remove the build folder", context: sampleContext())
        #expect(result.outcome == .command)
        #expect(result.proposal.command == "rm -rf build")
        #expect(result.risk.level == .destructive)
        #expect(generator.calls == 1)
        #expect(retriever.askedK.current == [Agent.exampleCount])
        #expect(classifier.assessed.current == ["rm -rf build"])
    }
}