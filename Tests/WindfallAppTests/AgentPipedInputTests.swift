import Foundation
import Testing
import WindfallKit
@testable import WindfallApp

/// The agent's part of `stdinRepair` and `stdinExamples`
/// (Evals/experiments/stdin-mechanism.md): each acts only with piped input,
/// the repair is used only when it has no lint error (check N4), and the
/// fixed examples come first with two fewer recipes retrieved.
@Suite("Agent piped-input switches")
struct AgentPipedInputTests {
    /// Leaves out every word ending in ".txt", as the real repairer would leave out input files.
    struct TxtRepairer: PipedInputRepairing {
        let seen = Recorder<[String]>([])

        func repair(_ command: String) -> PipedInputRepair? {
            seen.with { $0.append(command) }
            let words = command.split(separator: " ").map(String.init)
            let removed = words.filter { $0.hasSuffix(".txt") }
            guard !removed.isEmpty else { return nil }
            return PipedInputRepair(original: command, command: words.filter { !$0.hasSuffix(".txt") }.joined(separator: " "),
                                    removed: removed)
        }
    }

    /// Records every command it lints; "bad" is an error, "warn" a warning.
    struct LoggingFakeValidator: CommandValidating {
        let validated = Recorder<[String]>([])

        func validate(_ command: String) async -> [ValidationIssue] {
            validated.with { $0.append(command) }
            var issues: [ValidationIssue] = []
            if command.contains("bad") { issues.append(ValidationIssue(severity: .error, message: "bad flag", fixHint: "drop it")) }
            if command.contains("warn") { issues.append(ValidationIssue(severity: .warning, message: "warn looks like a placeholder")) }
            return issues
        }
    }

    static let piped = ShellContext(cwd: "~/p", shell: "/bin/zsh", osVersion: "macOS", dirListing: ["inbox.txt"],
                                    stdinExcerpt: "b\na", stdinIsPiped: true)
    /// The same excerpt as a Ctrl-G fix has it: a failed command's output, not piped input.
    static let fix: ShellContext = {
        var context = piped
        context.stdinIsPiped = false
        return context
    }()

    static func features(repair: Bool = false, examples: Bool = false) -> HarnessFeatures {
        var features = HarnessFeatures.baseline
        features.stdinRepair = repair
        features.stdinExamples = examples
        return features
    }

    static func agent(_ primary: FakeGenerator, features: HarnessFeatures, retriever: any RecipeRetrieving = FakeRetriever(recipes: sampleRecipes()),
                      validator: any CommandValidating = LoggingFakeValidator(), classifier: FakeClassifier = FakeClassifier(),
                      repairer: TxtRepairer = TxtRepairer()) -> Agent {
        Agent(retriever: retriever, primary: primary, validator: validator, classifier: classifier, escalation: .never,
              features: features, stdinRepairer: repairer)
    }

    // MARK: stdinRepair

    @Test func aCleanRepairReplacesTheFinalCommand() async throws {
        let classifier = FakeClassifier()
        let validator = LoggingFakeValidator()
        let primary = FakeGenerator(commands: ["sort -f inbox.txt"])
        let out = try await Self.agent(primary, features: Self.features(repair: true), validator: validator, classifier: classifier)
            .propose("sort the lines", context: Self.piped)
        #expect(out.proposal.command == "sort -f")
        #expect(out.pipedInputRepair == PipedInputRepair(original: "sort -f inbox.txt", command: "sort -f", removed: ["inbox.txt"]))
        #expect(out.issues.isEmpty)
        #expect(out.attempts == 1 && out.retries == 0)
        // Lint and risk are for the command that will run.
        #expect(validator.validated.current == ["sort -f inbox.txt", "sort -f"])
        #expect(classifier.assessed.current == ["sort -f"])
        #expect(ProposalFormatter.pipedInputNote(out) == "windfall left out inbox.txt so the command reads the piped input")
    }

    /// The model's explanation is for the command it wrote, and may name the
    /// file left out, so the line right under it says what windfall changed.
    /// The widget's note says it too.
    @Test func theExplanationSaysWhatWasLeftOut() async throws {
        let primary = FakeGenerator(commands: ["sort -f inbox.txt"])
        let out = try await Self.agent(primary, features: Self.features(repair: true)).propose("sort the lines", context: Self.piped)
        let note = "windfall left out inbox.txt so the command reads the piped input"
        let lines = ProposalFormatter.full(out, style: TerminalStyle(enabled: false)).components(separatedBy: "\n")
        let explanation = try #require(lines.firstIndex(of: "  does sort -f inbox.txt"))
        #expect(lines[explanation + 1] == "  " + note)
        #expect(ProposalFormatter.widgetNote(out).components(separatedBy: "\n").contains(note))
        #expect(ProposalFormatter.compact(out).components(separatedBy: "\n").contains(note))
        #expect(!ProposalFormatter.footer(out).contains("left out"))
    }

    @Test func aRepairWithALintErrorIsNotUsed() async throws {
        let classifier = FakeClassifier()
        let primary = FakeGenerator(commands: ["sort --bad inbox.txt", "sort --bad inbox.txt"])
        let out = try await Self.agent(primary, features: Self.features(repair: true), classifier: classifier)
            .propose("sort the lines", context: Self.piped)
        #expect(out.proposal.command == "sort --bad inbox.txt")
        #expect(out.pipedInputRepair == nil)
        #expect(out.issues.map(\.message) == ["bad flag"])
        #expect(classifier.assessed.current == ["sort --bad inbox.txt"])
        #expect(ProposalFormatter.pipedInputNote(out) == nil)
        #expect(!ProposalFormatter.full(out, style: TerminalStyle(enabled: false)).contains("left out"))
    }

    /// A warning is not an error, so the repair is used and the warning shown.
    @Test func aRepairWithAWarningIsUsed() async throws {
        let primary = FakeGenerator(commands: ["sort warn inbox.txt"])
        let out = try await Self.agent(primary, features: Self.features(repair: true)).propose("sort", context: Self.piped)
        #expect(out.proposal.command == "sort warn")
        #expect(out.issues.map(\.severity) == [.warning])
    }

    /// The repair comes after the retry: the retried command is the one repaired.
    @Test func theRepairActsOnTheFinalAttempt() async throws {
        let repairer = TxtRepairer()
        let primary = FakeGenerator(commands: ["sort --bad", "sort -g inbox.txt"])
        let out = try await Self.agent(primary, features: Self.features(repair: true), repairer: repairer)
            .propose("sort", context: Self.piped)
        #expect(out.proposal.command == "sort -g")
        #expect(out.retries == 1)
        #expect(repairer.seen.current == ["sort -g inbox.txt"])
    }

    /// With a clean repair, the rank-1 fallback has nothing to replace.
    @Test func aCleanRepairComesBeforeTheFallback() async throws {
        var features = Self.features(repair: true)
        features.rankOneFallback = true
        let primary = FakeGenerator(commands: ["sort inbox.txt bad.txt", "sort inbox.txt bad.txt"])
        let out = try await Self.agent(primary, features: features).propose("sort", context: Self.piped)
        #expect(out.proposal.command == "sort")
        #expect(!out.isFallback)
    }

    @Test(arguments: [false, true])
    func noRepairWithoutPipedInputOrWithTheSwitchOff(_ switchOn: Bool) async throws {
        for context in switchOn ? [Self.fix, sampleContext()] : [Self.piped, Self.fix] {
            let repairer = TxtRepairer()
            let validator = LoggingFakeValidator()
            let primary = FakeGenerator(commands: ["sort -f inbox.txt"])
            let out = try await Self.agent(primary, features: Self.features(repair: switchOn), validator: validator, repairer: repairer)
                .propose("sort the lines", context: context)
            #expect(out.proposal.command == "sort -f inbox.txt")
            #expect(out.pipedInputRepair == nil)
            #expect(repairer.seen.current.isEmpty)
            #expect(validator.validated.current == ["sort -f inbox.txt"])
        }
    }

    // MARK: stdinExamples

    @Test func theFixedExamplesComeFirstAndTwoFewerAreRetrieved() async throws {
        let retriever = FakeRetriever(recipes: sampleRecipes())
        let primary = FakeGenerator(commands: ["sort"])
        _ = try await Self.agent(primary, features: Self.features(examples: true), retriever: retriever)
            .propose("sort the lines", context: Self.piped)
        #expect(retriever.askedK.current == [Agent.exampleCount - 2])
        let examples = try #require(primary.requests.current.first?.examples)
        #expect(examples.map(\.request) == ["number each line", "join the lines with commas", "request 1", "request 2"])
        #expect(examples.prefix(2).map(\.command) == ["nl -ba", "paste -sd, -"])
    }

    /// The text is the pre-registration's, word for word.
    @Test func theFixedExamplesAreThePreRegistered() {
        #expect(Agent.pipedInputExamples.map(\.request) == ["number each line", "join the lines with commas"])
        #expect(Agent.pipedInputExamples.map(\.command) == ["nl -ba", "paste -sd, -"])
    }

    @Test(arguments: [false, true])
    func noFixedExamplesWithoutPipedInputOrWithTheSwitchOff(_ switchOn: Bool) async throws {
        for context in switchOn ? [Self.fix, sampleContext()] : [Self.piped, Self.fix] {
            let retriever = FakeRetriever(recipes: sampleRecipes())
            let primary = FakeGenerator(commands: ["sort"])
            _ = try await Self.agent(primary, features: Self.features(examples: switchOn), retriever: retriever)
                .propose("sort the lines", context: context)
            #expect(retriever.askedK.current == [Agent.exampleCount])
            #expect(primary.requests.current.first?.examples == Array(sampleRecipes().prefix(Agent.exampleCount)))
        }
    }

    /// The broadRetry re-query keeps the fixed examples first and asks for two fewer.
    @Test func theRetryReQueryKeepsTheFixedExamples() async throws {
        var features = Self.features(examples: true)
        features.broadRetry = true
        let requery = [Recipe(request: "drop it 1", command: "x 1", risk: .safe), Recipe(request: "drop it 2", command: "x 2", risk: .safe),
                       Recipe(request: "drop it 3", command: "x 3", risk: .safe)]
        let retriever = ScoredRetriever(recipes: sampleRecipes().map { ScoredRecipe(recipe: $0, score: 1) }, requery: ["drop it": requery])
        let primary = FakeGenerator(commands: ["sort --bad", "sort"])
        _ = try await Self.agent(primary, features: features, retriever: retriever).propose("sort", context: Self.piped)
        let requests = primary.requests.current
        #expect(requests.count == 2)
        #expect(requests[1].examples.map(\.request) == ["number each line", "join the lines with commas", "drop it 1", "drop it 2"])
    }

    /// The rank-1 recipe of the fallback is still the best retrieved one, not a fixed example.
    @Test func theFallbackIsStillTheRankOneRecipe() async throws {
        var features = Self.features(examples: true)
        features.rankOneFallback = true
        let primary = FakeGenerator(commands: ["sort --bad", "sort --bad"])
        let out = try await Self.agent(primary, features: features).propose("sort", context: Self.piped)
        #expect(out.isFallback)
        #expect(out.proposal.command == "cmd 1")
    }
}
