import Testing
import WindfallKit
@testable import WindfallApp

/// Roadmap item 14: broadRetry and mechanicalFixes, each on and off.
@Suite struct AgentRetrySwitchTests {
    let retriever = FakeRetriever(recipes: sampleRecipes())
    let classifier = FakeClassifier()

    func agent(_ primary: FakeGenerator, retriever: (any RecipeRetrieving)? = nil,
               validator: any CommandValidating = RulesValidator(), retry: RetryPolicy = .standard,
               features: HarnessFeatures, repairer: (any CommandRepairing)? = FakeRepairer(),
               advisor: (any RetryAdvising)? = FakeAdvisor()) -> Agent {
        Agent(retriever: retriever ?? self.retriever, primary: primary, validator: validator, classifier: classifier,
              escalation: .never, retry: retry, features: features, repairer: repairer, advisor: advisor)
    }

    // MARK: broadRetry (a): retryable warnings

    @Test func leftoverPlaceholderIsRetried() async throws {
        let primary = FakeGenerator(commands: ["cat <file>", "cat notes.txt"])
        let out = try await agent(primary, features: features(\.broadRetry)).propose("show my notes", context: sampleContext())
        #expect(out.proposal.command == "cat notes.txt")
        #expect(out.attempts == 2)
        #expect(out.retries == 1)
        #expect(primary.requests.current[1].feedback.map(\.message) == ["<file> looks like a placeholder"])
    }

    @Test func warningsAreNotRetriedWithTheSwitchOff() async throws {
        let primary = FakeGenerator(commands: ["cat <file>", "cat notes.txt"])
        let out = try await agent(primary, features: .baseline).propose("show my notes", context: sampleContext())
        #expect(out.proposal.command == "cat <file>")
        #expect(out.attempts == 1)
        #expect(out.retries == 0)
    }

    @Test func placeholderFromTheRequestIsNotRetried() async throws {
        let primary = FakeGenerator(commands: ["dig example.com", "dig other.org"])
        let out = try await agent(primary, features: features(\.broadRetry)).propose("resolve example.com", context: sampleContext())
        #expect(out.proposal.command == "dig example.com")
        #expect(out.attempts == 1)
    }

    @Test func missingRelativePathIsRetried() async throws {
        let primary = FakeGenerator(commands: ["./missing/run.sh", "sh run.sh"])
        let out = try await agent(primary, features: features(\.broadRetry)).propose("run it", context: sampleContext())
        #expect(out.proposal.command == "sh run.sh")
        #expect(out.retries == 1)
    }

    @Test func noAdvisorMeansNoWarningRetry() async throws {
        let primary = FakeGenerator(commands: ["cat <file>", "cat notes.txt"])
        let out = try await agent(primary, features: features(\.broadRetry), advisor: nil).propose("show", context: sampleContext())
        #expect(out.proposal.command == "cat <file>")
        #expect(out.attempts == 1)
    }

    @Test func maxRetriesStillCaps() async throws {
        let primary = FakeGenerator(commands: ["cat <file>", "cat notes.txt"])
        let out = try await agent(primary, retry: RetryPolicy(maxRetries: 0), features: features(\.broadRetry))
            .propose("show", context: sampleContext())
        #expect(out.attempts == 1)
    }

    @Test func progressCountsRetryableWarnings() async throws {
        let seen = Recorder<[AgentProgress]>([])
        let primary = FakeGenerator(commands: ["cat <file>", "cat notes.txt"])
        let agent = Agent(retriever: retriever, primary: primary, validator: RulesValidator(), classifier: classifier,
                          escalation: .never, progress: { p in seen.with { $0.append(p) } },
                          features: features(\.broadRetry), advisor: FakeAdvisor())
        _ = try await agent.propose("show", context: sampleContext())
        #expect(seen.current.contains(.retrying(errors: 1)))
    }

    // MARK: broadRetry (b): keep the better attempt

    @Test func worseRetryKeepsTheFirstAttempt() async throws {
        let primary = FakeGenerator(commands: ["ls bad", "ls bad bad2"])
        let on = try await agent(primary, features: features(\.broadRetry)).propose("list", context: sampleContext())
        #expect(on.proposal.command == "ls bad")
        #expect(on.issues.count == 1)
        #expect(on.attempts == 2)

        let offPrimary = FakeGenerator(commands: ["ls bad", "ls bad bad2"])
        let off = try await agent(offPrimary, features: .baseline).propose("list", context: sampleContext())
        #expect(off.proposal.command == "ls bad bad2")
    }

    @Test func tieKeepsTheEarlierAttempt() async throws {
        let primary = FakeGenerator(commands: ["a bad", "b bad"])
        let out = try await agent(primary, features: features(\.broadRetry)).propose("x", context: sampleContext())
        #expect(out.proposal.command == "a bad")

        let offPrimary = FakeGenerator(commands: ["a bad", "b bad"])
        let off = try await agent(offPrimary, features: .baseline).propose("x", context: sampleContext())
        #expect(off.proposal.command == "b bad")
    }

    @Test func fewerWarningsBreaksAnErrorTie() async throws {
        let primary = FakeGenerator(commands: ["cat <file> bad", "cat notes.txt bad"])
        let out = try await agent(primary, features: features(\.broadRetry)).propose("show", context: sampleContext())
        #expect(out.proposal.command == "cat notes.txt bad")
    }

    @Test func warningRetryThatAddsAnErrorIsDropped() async throws {
        let primary = FakeGenerator(commands: ["cat <file>", "cat bad"])
        let out = try await agent(primary, features: features(\.broadRetry)).propose("show", context: sampleContext())
        #expect(out.proposal.command == "cat <file>")
        #expect(!out.hasErrors)
    }

    @Test func secondRetryBuildsOnTheLatestAttempt() async throws {
        let primary = FakeGenerator(commands: ["a bad", "b bad bad2", "c"])
        let out = try await agent(primary, retry: RetryPolicy(maxRetries: 2), features: features(\.broadRetry))
            .propose("x", context: sampleContext())
        #expect(out.proposal.command == "c")
        #expect(primary.requests.current[2].previousCommand == "b bad bad2")
        #expect(out.retries == 2)
    }

    // MARK: broadRetry (c): retrieval again with the fix hints

    @Test func retryGetsExamplesForTheFixHint() async throws {
        let hinted = [Recipe(request: "drop it", command: "cmd hinted", risk: .safe)]
        let scored = ScoredRetriever(recipes: sampleRecipes().map { ScoredRecipe(recipe: $0, score: 1) }, requery: ["drop bad": hinted])
        let primary = FakeGenerator(commands: ["ls bad", "ls"])
        _ = try await agent(primary, retriever: scored, features: features(\.broadRetry)).propose("list", context: sampleContext())
        // The golden rules' hint for "bad" is "drop bad".
        #expect(scored.queries.current == ["list", "list drop bad"])
        #expect(primary.requests.current[1].examples == hinted)
        #expect(primary.requests.current[0].examples.count == 4)
    }

    @Test func noRequeryWithTheSwitchOff() async throws {
        let scored = ScoredRetriever(recipes: sampleRecipes().map { ScoredRecipe(recipe: $0, score: 1) })
        let primary = FakeGenerator(commands: ["ls bad", "ls"])
        _ = try await agent(primary, retriever: scored, features: .baseline).propose("list", context: sampleContext())
        #expect(scored.queries.current == ["list"])
        #expect(primary.requests.current[1].examples == primary.requests.current[0].examples)
    }

    @Test func emptyRequeryKeepsTheOriginalExamples() async throws {
        let scored = ScoredRetriever(recipes: sampleRecipes().map { ScoredRecipe(recipe: $0, score: 1) }, requery: ["drop": []])
        let primary = FakeGenerator(commands: ["ls bad", "ls"])
        _ = try await agent(primary, retriever: scored, features: features(\.broadRetry)).propose("list", context: sampleContext())
        #expect(scored.queries.current.count == 2)
        #expect(primary.requests.current[1].examples == primary.requests.current[0].examples)
    }

    @Test func fallbackUsesTheOriginalRankOne() async throws {
        let hinted = [Recipe(request: "drop it", command: "cmd hinted", risk: .safe)]
        let scored = ScoredRetriever(recipes: sampleRecipes().map { ScoredRecipe(recipe: $0, score: 1) }, requery: ["drop": hinted])
        let primary = FakeGenerator(commands: ["ls bad", "ls bad2"])
        let out = try await agent(primary, retriever: scored, features: features(\.broadRetry, \.rankOneFallback))
            .propose("list", context: sampleContext())
        #expect(out.proposal.command == "cmd 1")
    }

    // MARK: broadRetry (d): a general hint for unknown commands

    @Test func unknownCommandGetsTheGeneralHint() async throws {
        let primary = FakeGenerator(commands: ["nosuchtool -x", "ls"])
        let out = try await agent(primary, features: features(\.broadRetry)).propose("list", context: sampleContext())
        #expect(out.proposal.command == "ls")
        #expect(primary.requests.current[1].feedback.map(\.fixHint) == ["use a built-in tool"])
    }

    @Test func generalHintIsNotARetrievalQuery() async throws {
        let scored = ScoredRetriever(recipes: sampleRecipes().map { ScoredRecipe(recipe: $0, score: 1) })
        let primary = FakeGenerator(commands: ["nosuchtool -x", "ls"])
        _ = try await agent(primary, retriever: scored, features: features(\.broadRetry)).propose("list", context: sampleContext())
        #expect(scored.queries.current == ["list"])
    }

    @Test func unknownCommandHasNoHintWithTheSwitchOff() async throws {
        let primary = FakeGenerator(commands: ["nosuchtool -x", "ls"])
        _ = try await agent(primary, features: .baseline).propose("list", context: sampleContext())
        #expect(primary.requests.current[1].feedback.map(\.fixHint) == [nil])
    }

    // MARK: mechanicalFixes

    @Test func gnuFlagIsRewrittenBeforeLint() async throws {
        let validator = RulesValidator()
        let repairer = FakeRepairer()
        let primary = FakeGenerator(commands: ["du --max-depth=1 .", "never"])
        let out = try await agent(primary, validator: validator, features: features(\.mechanicalFixes), repairer: repairer)
            .propose("sizes", context: sampleContext())
        #expect(out.proposal.command == "du -d 1 .")
        #expect(out.fixes == [AppliedFix(rule: "du --max-depth", before: "--max-depth=1", after: "-d 1")])
        #expect(out.attempts == 1)
        #expect(out.retries == 0)
        #expect(validator.validated.current == ["du -d 1 ."])
        #expect(classifier.assessed.current == ["du -d 1 ."])
        #expect(repairer.seen.current == ["du --max-depth=1 ."])
    }

    @Test func gnuFlagCostsARetryWithTheSwitchOff() async throws {
        let validator = RulesValidator()
        let repairer = FakeRepairer()
        let primary = FakeGenerator(commands: ["du --max-depth=1 .", "du -d 1 ."])
        let out = try await agent(primary, validator: validator, features: .baseline, repairer: repairer)
            .propose("sizes", context: sampleContext())
        #expect(out.proposal.command == "du -d 1 .")
        #expect(out.fixes.isEmpty)
        #expect(out.attempts == 2)
        #expect(validator.validated.current == ["du --max-depth=1 .", "du -d 1 ."])
        #expect(repairer.seen.current.isEmpty)
    }

    @Test func noRepairerChangesNothing() async throws {
        let primary = FakeGenerator(commands: ["du --max-depth=1 .", "du -d 1 ."])
        let out = try await agent(primary, features: features(\.mechanicalFixes), repairer: nil).propose("sizes", context: sampleContext())
        #expect(out.attempts == 2)
        #expect(out.fixes.isEmpty)
    }

    @Test func fixesDescribeTheFinalCommand() async throws {
        let primary = FakeGenerator(commands: ["du --max-depth=1 bad", "ls"])
        let out = try await agent(primary, features: features(\.mechanicalFixes)).propose("sizes", context: sampleContext())
        #expect(out.proposal.command == "ls")
        #expect(out.fixes.isEmpty)
        #expect(primary.requests.current[1].previousCommand == "du -d 1 bad")
    }

    @Test func everySwitchOnStillAssessesRiskOnce() async throws {
        let primary = FakeGenerator(commands: ["mv bad", "rm -r build"])
        let out = try await agent(primary, features: allAgentSwitches).propose("clean", context: sampleContext())
        #expect(out.proposal.command == "rm -r build")
        #expect(out.risk.level == .destructive)
        #expect(classifier.assessed.current == ["rm -r build"])
    }
}
