import Foundation
import Testing
import WindfallKit
@testable import WindfallApp

/// The agent with every agent switch off must make the same calls, in the same
/// order and with the same arguments, and return the same result as the agent
/// before roadmap items 12 and 14. AgentGoldenData holds that agent's transcripts.
@Suite struct AgentGoldenTests {
    /// Checks every scenario against the golden digests and reports the first mismatches in full.
    func expectGolden(_ builder: GoldenAgentBuilder, sourceLocation: SourceLocation = #_sourceLocation) async {
        let golden = Golden.parseDigests(AgentGoldenData.digests)
        let scenarios = Golden.scenarios()
        #expect(golden.count == scenarios.count, sourceLocation: sourceLocation)
        var mismatches: [String] = []
        for scenario in scenarios {
            let text = await Golden.transcript(scenario, builder: builder)
            if golden[scenario.name] != Golden.digest(text) {
                mismatches.append("\(scenario.name)\n\(text)")
            }
        }
        #expect(mismatches.isEmpty, "\(mismatches.count) scenarios changed; first:\n\(mismatches.prefix(3).joined(separator: "\n---\n"))",
                sourceLocation: sourceLocation)
    }

    /// Writes the golden data when WINDFALL_GOLDEN_RECORD names a file. It was run
    /// once, on the agent before items 12 and 14; recording again would compare the
    /// agent with itself, so a change that alters these transcripts needs a reason
    /// and a fresh capture from the code it replaces.
    @Test func recordWhenAsked() async throws {
        guard let path = ProcessInfo.processInfo.environment["WINDFALL_GOLDEN_RECORD"] else { return }
        try await Golden.record(to: path)
    }

    @Test func scenarioNamesAreUnique() {
        let names = Golden.scenarios().map(\.name)
        #expect(Set(names).count == names.count)
    }

    @Test func readableTranscriptsMatchTheirDigests() async {
        let golden = Golden.parseDigests(AgentGoldenData.digests)
        #expect(AgentGoldenData.transcripts.count == Golden.readable.count)
        for (name, text) in AgentGoldenData.transcripts {
            #expect(golden[name] == Golden.digest(text), "\(name)")
        }
    }

    @Test func legacyArgumentsMatchGolden() async {
        await expectGolden(Golden.legacyBuilder)
    }

    @Test func baselineFeaturesMatchGolden() async {
        await expectGolden { scenario, parts in
            Agent(
                retriever: parts.retriever, primary: parts.primary, remote: parts.remote,
                validator: parts.validator, classifier: parts.classifier, escalation: scenario.escalation,
                progress: parts.progress, exampleLimit: scenario.exampleLimit, retry: scenario.retry,
                fallsBackOnRemoteError: scenario.fallsBackOnRemoteError, features: .baseline
            )
        }
    }

    /// Switches that live outside the agent (prompt and retrieval) must not change what the agent does.
    @Test func nonAgentSwitchesMatchGolden() async {
        var features = HarnessFeatures.baseline
        features.untrustedInPrompt = true
        features.redactSecrets = true
        features.splitSynonymGroups = true
        features.fileFolderRanking = true
        features.exampleRuleV2 = true
        features.dropListingForPaths = true
        let others = features
        await expectGolden { scenario, parts in
            Agent(
                retriever: parts.retriever, primary: parts.primary, remote: parts.remote,
                validator: parts.validator, classifier: parts.classifier, escalation: scenario.escalation,
                progress: parts.progress, exampleLimit: scenario.exampleLimit, retry: scenario.retry,
                fallsBackOnRemoteError: scenario.fallsBackOnRemoteError, features: others
            )
        }
    }
}

/// The same golden check with the new dependencies injected and every switch
/// off, plus the fields added to AgentResult.
@Suite struct AgentGoldenWithDependenciesTests {
    @Test func injectedDependenciesWithSwitchesOffMatchGolden() async {
        await AgentGoldenTests().expectGolden { scenario, parts in
            Agent(
                retriever: parts.retriever, primary: parts.primary, remote: parts.remote,
                validator: parts.validator, classifier: parts.classifier, escalation: scenario.escalation,
                progress: parts.progress, exampleLimit: scenario.exampleLimit, retry: scenario.retry,
                fallsBackOnRemoteError: scenario.fallsBackOnRemoteError, features: .baseline,
                repairer: FakeRepairer(), advisor: FakeAdvisor()
            )
        }
    }

    /// With every switch off nothing is rewritten, and `retries` counts the retry steps the transcript shows.
    @Test func newResultFieldsWithSwitchesOff() async {
        for scenario in Golden.scenarios() {
            let (text, result) = await Golden.run(scenario) { scenario, parts in
                Agent(
                    retriever: parts.retriever, primary: parts.primary, remote: parts.remote,
                    validator: parts.validator, classifier: parts.classifier, escalation: scenario.escalation,
                    progress: parts.progress, exampleLimit: scenario.exampleLimit, retry: scenario.retry,
                    fallsBackOnRemoteError: scenario.fallsBackOnRemoteError, features: .baseline,
                    repairer: FakeRepairer(), advisor: FakeAdvisor()
                )
            }
            guard let result else { continue }
            let retrySteps = text.split(separator: "\n").filter { $0.hasPrefix("progress retrying") }.count
            #expect(result.fixes.isEmpty, "\(scenario.name)")
            #expect(result.retries == retrySteps, "\(scenario.name)")
        }
    }
}
