import Foundation
import Testing
import WindfallKit
@testable import WindfallApp

/// The agent with roadmap item 17 on: the request checker's issues join the
/// linter's after each attempt and drive the retry like lint errors.
@Suite struct RequestCheckAgentTests {
    /// Commands containing "slow" miss the request's detail.
    struct DetailChecker: RequestChecking {
        let requests = Recorder<[String]>([])

        func check(request: String, command: String) -> [ValidationIssue] {
            requests.with { $0.append(request) }
            guard command.contains("slow") else { return [] }
            return [ValidationIssue(severity: .error, message: "the request says fast", fixHint: "use fast")]
        }
    }

    static func agent(
        _ generator: FakeGenerator, features: HarnessFeatures, checker: (any RequestChecking)?,
        retry: RetryPolicy = .standard
    ) -> Agent {
        Agent(
            retriever: FakeRetriever(recipes: [Recipe(request: "list files", command: "ls", risk: .safe)]),
            primary: generator, validator: FakeValidator(), classifier: FakeClassifier(),
            escalation: .never, retry: retry, features: features, requestChecker: checker
        )
    }

    static let context = ShellContext(cwd: "~/project", shell: "/bin/zsh", osVersion: "macOS 27.2.0")

    static func on(_ key: WritableKeyPath<HarnessFeatures, Bool>) -> HarnessFeatures {
        var features = HarnessFeatures.baseline
        features[keyPath: key] = true
        return features
    }

    @Test(arguments: ["requestRules", "slotCoverage"])
    func checkerErrorStartsTheRetry(_ name: String) async throws {
        let generator = FakeGenerator(commands: ["ls slow", "ls fast"])
        let checker = DetailChecker()
        let features = Self.on(name == "requestRules" ? \.requestRules : \.slotCoverage)
        let result = try await Self.agent(generator, features: features, checker: checker).propose("list files fast", context: Self.context)
        #expect(result.proposal.command == "ls fast")
        #expect(result.issues.isEmpty)
        #expect(result.attempts == 2)
        #expect(result.retries == 1)
        let retry = try #require(generator.requests.current.last)
        #expect(retry.previousCommand == "ls slow")
        #expect(retry.feedback == [ValidationIssue(severity: .error, message: "the request says fast", fixHint: "use fast")])
        // The checker always sees the request as typed, never the retry's feedback.
        #expect(checker.requests.current == ["list files fast", "list files fast"])
    }

    @Test func remainingCheckerErrorStaysInTheResult() async throws {
        let generator = FakeGenerator(commands: ["ls slow", "ls slow -a"])
        let result = try await Self.agent(generator, features: Self.on(\.slotCoverage), checker: DetailChecker())
            .propose("list files fast", context: Self.context)
        #expect(result.proposal.command == "ls slow -a")
        #expect(result.hasErrors)
        #expect(result.issues.map(\.message) == ["the request says fast"])
    }

    @Test func lintAndCheckerErrorsAreBothFedBack() async throws {
        let generator = FakeGenerator(commands: ["ls bad slow", "ls fast"])
        _ = try await Self.agent(generator, features: Self.on(\.requestRules), checker: DetailChecker())
            .propose("list files fast", context: Self.context)
        let feedback = try #require(generator.requests.current.last).feedback.map(\.message)
        #expect(feedback == ["bad flag", "the request says fast"])
    }

    @Test func switchOnWithoutCheckerIsLikeOff() async throws {
        let on = FakeGenerator(commands: ["ls slow", "ls fast"])
        let off = FakeGenerator(commands: ["ls slow", "ls fast"])
        let a = try await Self.agent(on, features: Self.on(\.slotCoverage), checker: nil).propose("list files fast", context: Self.context)
        let b = try await Self.agent(off, features: .baseline, checker: nil).propose("list files fast", context: Self.context)
        #expect(a.proposal.command == b.proposal.command)
        #expect(a.attempts == b.attempts)
        #expect(on.calls == off.calls)
    }

    @Test func switchesOffNeverCallTheChecker() async throws {
        let generator = FakeGenerator(commands: ["ls slow", "ls fast"])
        let checker = DetailChecker()
        let result = try await Self.agent(generator, features: .baseline, checker: checker).propose("list files fast", context: Self.context)
        #expect(result.proposal.command == "ls slow")
        #expect(result.attempts == 1)
        #expect(checker.requests.current.isEmpty)
    }

    // MARK: - merged

    static let lintError = ValidationIssue(severity: .error, message: "lint error")
    static let lintWarning = ValidationIssue(severity: .warning, message: "lint warning")
    static let checkError = ValidationIssue(severity: .error, message: "check error")
    static let checkWarning = ValidationIssue(severity: .warning, message: "check warning")

    @Test func mergedWithNothingKeepsTheLintListAsItIs() {
        let odd = [Self.lintWarning, Self.lintError]
        #expect(Agent.merged(odd, []) == odd)
        #expect(Agent.merged(odd, [Self.lintError]) == odd)
    }

    @Test func mergedPutsErrorsFirst() {
        let merged = Agent.merged([Self.lintError, Self.lintWarning], [Self.checkWarning, Self.checkError])
        #expect(merged == [Self.lintError, Self.checkError, Self.lintWarning, Self.checkWarning])
    }
}
