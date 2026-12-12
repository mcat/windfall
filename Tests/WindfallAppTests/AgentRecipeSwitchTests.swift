import Testing
import WindfallKit
@testable import WindfallApp

/// Roadmap item 12: exactMatchShortcut and rankOneFallback, each on and off.
@Suite struct AgentRecipeSwitchTests {
    let retriever = FakeRetriever(recipes: sampleRecipes())
    let classifier = FakeClassifier()

    func agent(_ primary: FakeGenerator, remote: FakeGenerator? = nil, escalation: EscalationPolicy = .never,
               retriever: (any RecipeRetrieving)? = nil, validator: any CommandValidating = FakeValidator(),
               features: HarnessFeatures) -> Agent {
        Agent(retriever: retriever ?? self.retriever, primary: primary, remote: remote, validator: validator,
              classifier: classifier, escalation: escalation, features: features)
    }

    // MARK: exactMatchShortcut

    @Test func shortcutReturnsTheRecipeWithoutAModelCall() async throws {
        let primary = FakeGenerator(commands: ["never"])
        let out = try await agent(primary, features: features(\.exactMatchShortcut))
            .propose("  Request   1?  ", context: sampleContext())
        #expect(out.proposal.command == "cmd 1")
        #expect(out.proposal.source == .recipe(reason: "exact match"))
        #expect(out.proposal.examplesUsed.map(\.request) == ["request 1"])
        #expect(out.proposal.explanation == "The saved command for \"request 1\".")
        #expect(out.attempts == 0)
        #expect(out.retries == 0)
        #expect(!out.escalated)
        #expect(primary.calls == 0)
        #expect(classifier.assessed.current == ["cmd 1"])
    }

    @Test func shortcutOffAsksTheModel() async throws {
        let primary = FakeGenerator(commands: ["ls"])
        let out = try await agent(primary, features: .baseline).propose("request 1", context: sampleContext())
        #expect(out.proposal.command == "ls")
        #expect(out.proposal.source == .onDevice)
        #expect(primary.calls == 1)
    }

    @Test func shortcutIgnoresARecipeWithLintErrors() async throws {
        let recipes = [Recipe(request: "list", command: "cmd bad", risk: .safe)] + sampleRecipes()
        let primary = FakeGenerator(commands: ["ls"])
        let out = try await agent(primary, retriever: FakeRetriever(recipes: recipes), features: features(\.exactMatchShortcut))
            .propose("list", context: sampleContext())
        #expect(out.proposal.command == "ls")
        #expect(primary.calls == 1)
        #expect(classifier.assessed.current == ["ls"])
    }

    @Test func shortcutNeedsTheRankOneRecipe() async throws {
        let primary = FakeGenerator(commands: ["ls"])
        let out = try await agent(primary, features: features(\.exactMatchShortcut)).propose("request 2", context: sampleContext())
        #expect(out.proposal.command == "ls")
        #expect(primary.calls == 1)
    }

    @Test func shortcutRanksByScoreNotPosition() async throws {
        let recipes = sampleRecipes().prefix(4).enumerated().map { index, recipe in
            ScoredRecipe(recipe: recipe, score: index == 2 ? 9 : 1)
        }
        let primary = FakeGenerator(commands: ["ls"])
        let out = try await agent(primary, retriever: ScoredRetriever(recipes: recipes), features: features(\.exactMatchShortcut))
            .propose("request 3", context: sampleContext())
        #expect(out.proposal.command == "cmd 3")
        #expect(primary.calls == 0)
    }

    @Test func shortcutStillRatesRisk() async throws {
        let recipes = [Recipe(request: "clean the build", command: "rm -r build", risk: .destructive)]
        let out = try await agent(FakeGenerator(commands: []), retriever: FakeRetriever(recipes: recipes),
                                  features: features(\.exactMatchShortcut))
            .propose("Clean the build.", context: sampleContext())
        #expect(out.proposal.command == "rm -r build")
        #expect(out.risk.level == .destructive)
    }

    @Test func shortcutSkipsTheRemoteToo() async throws {
        let primary = FakeGenerator(commands: [])
        let remote = FakeGenerator(name: "fm/pcc", commands: ["remote"])
        let out = try await agent(primary, remote: remote, escalation: .always, features: features(\.exactMatchShortcut))
            .propose("request 1", context: sampleContext())
        #expect(out.proposal.command == "cmd 1")
        #expect(remote.calls == 0)
        #expect(!out.escalated)
    }

    @Test func requestNormalization() {
        #expect(Agent.normalizedRequest("  Find   BIG files?! ") == "find big files")
        #expect(Agent.normalizedRequest("list files .") == "list files")
        #expect(Agent.normalizedRequest("what's in ~/src") == "what's in ~/src")
        #expect(Agent.normalizedRequest("tabs\tand\nnewlines") == "tabs and newlines")
        #expect(!Agent.sameRequest("?", "!"))
        #expect(!Agent.sameRequest("list files", "list the files"))
    }

    // MARK: rankOneFallback

    @Test func fallbackReplacesACommandThatStillHasErrors() async throws {
        let primary = FakeGenerator(commands: ["x bad", "y bad"])
        let out = try await agent(primary, features: features(\.rankOneFallback)).propose("list", context: sampleContext())
        #expect(out.proposal.command == "cmd 1")
        #expect(out.proposal.source == .recipe(reason: "fallback"))
        #expect(out.proposal.explanation.hasPrefix("The model's command had errors"))
        #expect(out.issues.isEmpty)
        #expect(!out.hasErrors)
        #expect(out.attempts == 2)
        #expect(out.retries == 1)
        #expect(classifier.assessed.current == ["cmd 1"])
    }

    @Test func fallbackOffKeepsTheBrokenCommand() async throws {
        let primary = FakeGenerator(commands: ["x bad", "y bad"])
        let out = try await agent(primary, features: .baseline).propose("list", context: sampleContext())
        #expect(out.proposal.command == "y bad")
        #expect(out.hasErrors)
    }

    @Test func fallbackNeverRunsWithoutARecipe() async throws {
        let primary = FakeGenerator(commands: ["x bad", "y bad"])
        let out = try await agent(primary, retriever: FakeRetriever(recipes: []), features: features(\.rankOneFallback))
            .propose("list", context: sampleContext())
        #expect(out.proposal.command == "y bad")
        #expect(out.hasErrors)
    }

    @Test func fallbackNeedsALintCleanRecipe() async throws {
        let recipes = [Recipe(request: "r", command: "cmd bad", risk: .safe)] + sampleRecipes()
        let primary = FakeGenerator(commands: ["x bad", "y bad"])
        let out = try await agent(primary, retriever: FakeRetriever(recipes: recipes), features: features(\.rankOneFallback))
            .propose("list", context: sampleContext())
        #expect(out.proposal.command == "y bad")
        #expect(classifier.assessed.current == ["y bad"])
    }

    @Test func fallbackLeavesACleanCommandAlone() async throws {
        let primary = FakeGenerator(commands: ["x bad", "ls"])
        let out = try await agent(primary, features: features(\.rankOneFallback)).propose("list", context: sampleContext())
        #expect(out.proposal.command == "ls")
        #expect(out.proposal.source == .onDevice)
    }

    @Test func fallbackRunsAfterEscalation() async throws {
        let primary = FakeGenerator(commands: ["a bad", "b bad"])
        let remote = FakeGenerator(name: "fm/pcc", source: .remote(provider: "fm", model: "pcc"), commands: ["c bad"])
        let out = try await agent(primary, remote: remote, escalation: .onFailure, features: features(\.rankOneFallback))
            .propose("list", context: sampleContext())
        #expect(remote.calls == 1)
        #expect(out.proposal.command == "cmd 1")
        #expect(!out.escalated)
        #expect(out.attempts == 3)
    }

    @Test func fallbackDoesNotHideAGeneratorFailure() async {
        let primary = FakeGenerator(commands: [nil])
        await #expect(throws: FakeError.self) {
            _ = try await agent(primary, features: features(\.rankOneFallback)).propose("list", context: sampleContext())
        }
    }

    @Test func fallbackReportsTheRecipesWarnings() async throws {
        let recipes = [Recipe(request: "r", command: "cat <file>", risk: .safe)]
        let primary = FakeGenerator(commands: ["x bad", "y bad"])
        let out = try await agent(primary, retriever: FakeRetriever(recipes: recipes), validator: RulesValidator(),
                                  features: features(\.rankOneFallback))
            .propose("list", context: sampleContext())
        #expect(out.proposal.command == "cat <file>")
        #expect(out.issues.map(\.message) == ["<file> looks like a placeholder"])
    }
}
