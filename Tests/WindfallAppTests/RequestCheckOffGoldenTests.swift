import CryptoKit
import Foundation
import Testing
import WindfallKit
@testable import WindfallApp

/// The off path of roadmap item 17 in the agent. With `requestRules` and
/// `slotCoverage` off, the agent must make the same calls and return the same
/// result as before the request checker was wired in, whatever the other
/// agent switches are, and whether or not a checker is passed.
///
/// `RequestCheckOffGoldenData` holds one digest per set of other agent
/// switches, over every scenario's transcript digest, recorded from the agent
/// before item 17 changed it (the baseline itself is pinned by `AgentGoldenTests`).
@Suite struct RequestCheckOffGoldenTests {
    /// Feature sets with other agent switches on and both item 17 switches off.
    static let otherSets: [(name: String, features: HarnessFeatures)] = [
        ("broadRetry", features(\.broadRetry)),
        ("mechanicalFixes", features(\.mechanicalFixes)),
        ("rankOneFallback", features(\.rankOneFallback)),
        ("exactMatchShortcut", features(\.exactMatchShortcut)),
        ("allAgent", allAgentSwitches),
    ]

    /// The agent for a scenario with `features`, the fakes for items 12 and 14, and `checker`.
    static func builder(_ features: HarnessFeatures, checker: (any RequestChecking)?) -> GoldenAgentBuilder {
        { scenario, parts in
            Agent(
                retriever: parts.retriever, primary: parts.primary, remote: parts.remote,
                validator: parts.validator, classifier: parts.classifier, escalation: scenario.escalation,
                progress: parts.progress, exampleLimit: scenario.exampleLimit, retry: scenario.retry,
                fallsBackOnRemoteError: scenario.fallsBackOnRemoteError, features: features,
                repairer: FakeRepairer(), advisor: FakeAdvisor(), requestChecker: checker
            )
        }
    }

    /// `set digest` lines: for each other set, the SHA-256 of its scenarios'
    /// `name digest` lines, with `checker` passed to the agent and `features`
    /// changed by `adjust` (to turn item 17 switches on that must not matter).
    static func setDigests(
        checker: (any RequestChecking)?, adjust: (inout HarnessFeatures) -> Void = { _ in }
    ) async -> [String] {
        var out: [String] = []
        for set in otherSets {
            var features = set.features
            adjust(&features)
            var lines: [String] = []
            for scenario in Golden.scenarios() {
                let text = await Golden.transcript(scenario, builder: builder(features, checker: checker))
                lines.append("\(scenario.name) \(Golden.digest(text))")
            }
            let hash = SHA256.hash(data: Data(lines.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
            out.append("\(set.name) \(hash)")
        }
        return out
    }

    /// The recorded digests, as `set digest` lines.
    static var recorded: [String] {
        RequestCheckOffGoldenData.digests.split(separator: "\n").map(String.init)
    }

    @Test func recordedDataCoversEverySet() {
        #expect(Self.recorded.map { String($0.split(separator: " ")[0]) } == Self.otherSets.map(\.name))
    }

    @Test func otherSwitchesWithoutCheckerMatchGolden() async {
        #expect(await Self.setDigests(checker: nil) == Self.recorded)
    }

    /// A checker that would turn every command into an error changes nothing while both switches are off.
    @Test func otherSwitchesWithCheckerMatchGolden() async {
        let checker = CountingChecker(issues: [ValidationIssue(severity: .error, message: "request check", fixHint: "fix it")])
        #expect(await Self.setDigests(checker: checker) == Self.recorded)
        #expect(checker.calls.current == 0)
    }

    /// Switches outside the agent (prompt, retrieval, lint) on as well, item 17's off.
    @Test func nonAgentSwitchesWithCheckerMatchGolden() async {
        let checker = CountingChecker(issues: [ValidationIssue(severity: .error, message: "request check", fixHint: nil)])
        let digests = await Self.setDigests(checker: checker) { features in
            features.untrustedInPrompt = true
            features.redactSecrets = true
            features.splitSynonymGroups = true
            features.fileFolderRanking = true
            features.exampleRuleV2 = true
            features.dropListingForPaths = true
            features.flagTable = true
            features.tldrLibrary = true
        }
        #expect(digests == Self.recorded)
        #expect(checker.calls.current == 0)
    }

    /// The baseline transcripts (`AgentGoldenData`) with a checker passed and both switches off.
    @Test func baselineWithCheckerMatchesGolden() async {
        let checker = CountingChecker(issues: [ValidationIssue(severity: .error, message: "request check", fixHint: nil)])
        await AgentGoldenTests().expectGolden(Self.builder(.baseline, checker: checker))
        #expect(checker.calls.current == 0)
    }

    /// Writes RequestCheckOffGoldenData.swift when WINDFALL_RULES_GOLDEN_RECORD names a file.
    /// It was run once, on the agent before item 17 used its checker.
    @Test func recordWhenAsked() async throws {
        guard let path = ProcessInfo.processInfo.environment["WINDFALL_RULES_GOLDEN_RECORD"] else { return }
        let lines = await Self.setDigests(checker: nil)
        let file = """
        // Generated by RequestCheckOffGoldenTests.recordWhenAsked from the agent before
        // roadmap item 17 used its request checker. Do not edit by hand. Each line is
        // a feature set name and the SHA-256 of its scenarios' transcript digests.

        enum RequestCheckOffGoldenData {
            static let digests = #\"\"\"
        \(lines.joined(separator: "\n"))
        \"\"\"#
        }

        """
        try file.write(toFile: path, atomically: true, encoding: .utf8)
    }
}

/// A request checker that returns fixed issues and counts its calls.
struct CountingChecker: RequestChecking {
    let issues: [ValidationIssue]
    let calls = Recorder<Int>(0)
    let seen = Recorder<[String]>([])

    func check(request: String, command: String) -> [ValidationIssue] {
        calls.with { $0 += 1 }
        seen.with { $0.append("\(request) => \(command)") }
        return issues
    }
}
