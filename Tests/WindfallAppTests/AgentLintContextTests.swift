import Foundation
import Testing
import WindfallKit
@testable import WindfallApp

/// The agent lints every command with the request's context, so a rule that
/// needs it (`stdinLint`, Evals/experiments/stdin-input.md) can drive the retry.
@Suite("Agent lint context")
struct AgentLintContextTests {
    /// An error for a command naming notes.txt when the context has piped input; records what it validates.
    struct PipedValidator: CommandValidating {
        let contexts = Recorder<[ShellContext]>([])
        let commands = Recorder<[String]>([])

        func validate(_ command: String) async -> [ValidationIssue] { [] }

        func validate(_ command: String, context: ShellContext) async -> [ValidationIssue] {
            contexts.with { $0.append(context) }
            commands.with { $0.append(command) }
            guard context.hasPipedInput, command.contains("notes.txt") else { return [] }
            return [ValidationIssue(severity: .error, message: "the command reads notes.txt from this folder, but the input is piped in",
                                    fixHint: "the input arrives on standard input: leave out notes.txt and read standard input")]
        }
    }

    static let piped = ShellContext(cwd: "~/p", shell: "/bin/zsh", osVersion: "macOS", dirListing: ["notes.txt"],
                                    stdinExcerpt: "b\na", stdinIsPiped: true)

    static func agent(_ primary: FakeGenerator, validator: PipedValidator, features: HarnessFeatures = .baseline,
                      recipes: [Recipe] = sampleRecipes()) -> Agent {
        Agent(retriever: FakeRetriever(recipes: recipes), primary: primary, validator: validator, classifier: FakeClassifier(),
              escalation: .never, features: features)
    }

    @Test func everyAttemptIsLintedWithTheRequestsContext() async throws {
        let primary = FakeGenerator(commands: ["sort notes.txt", "sort"])
        let validator = PipedValidator()
        let out = try await Self.agent(primary, validator: validator).propose("sort the lines", context: Self.piped)
        #expect(out.proposal.command == "sort")
        #expect(out.retries == 1)
        #expect(validator.contexts.current == [Self.piped, Self.piped])
        #expect(primary.requests.current[1].feedback.first?.fixHint?.contains("standard input") == true)
    }

    @Test func theSameCommandWithoutPipedInputIsNotRetried() async throws {
        var fix = Self.piped
        fix.stdinIsPiped = false
        let primary = FakeGenerator(commands: ["sort notes.txt", "sort"])
        let out = try await Self.agent(primary, validator: PipedValidator()).propose("sort the lines", context: fix)
        #expect(out.proposal.command == "sort notes.txt")
        #expect(out.retries == 0)
    }

    /// The exact-match shortcut and the rank-1 fallback lint the recipe with the context too.
    @Test func recipeAnswersAreLintedWithTheContext() async throws {
        let recipe = Recipe(request: "sort notes.txt", command: "sort notes.txt", risk: .safe)
        var features = HarnessFeatures.baseline
        features.exactMatchShortcut = true
        features.rankOneFallback = true
        let validator = PipedValidator()
        let primary = FakeGenerator(commands: ["sort"])
        let out = try await Self.agent(primary, validator: validator, features: features, recipes: [recipe])
            .propose("sort notes.txt", context: Self.piped)
        // The recipe has a lint error with this context, so the model answers instead.
        #expect(out.proposal.command == "sort")
        #expect(validator.commands.current == ["sort notes.txt", "sort"])
        #expect(validator.contexts.current == [Self.piped, Self.piped])

        // Without piped input the same recipe is the answer, with no model call.
        var plain = Self.piped
        plain.stdinIsPiped = false
        let unused = FakeGenerator(commands: ["sort"])
        let shortcut = try await Self.agent(unused, validator: PipedValidator(), features: features, recipes: [recipe])
            .propose("sort notes.txt", context: plain)
        #expect(shortcut.proposal.command == "sort notes.txt")
        #expect(unused.calls == 0)
    }
}
