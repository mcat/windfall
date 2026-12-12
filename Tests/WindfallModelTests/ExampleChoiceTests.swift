import Foundation
import FoundationModels
import Testing
import WindfallKit
@testable import WindfallModel

/// Roadmap item 21, `exampleChoice` (Evals/experiments/example-choice.md):
/// the labels, the schema and its allowed values for n = 0 to 4 examples,
/// trimming, the retry and the Ctrl-G fix prompts, and the paths that must
/// not change (the switch off, no example, a remote endpoint). No model is
/// called: the generator's responder is a fake.
@Suite struct ExampleChoiceTests {
    static let examples = (1...4).map { Recipe(request: "example request \($0)", command: "echo \($0)", risk: .safe) }

    static let context = ShellContext(
        cwd: "~/work", shell: "/bin/zsh", osVersion: "macOS 27.2", gitBranch: "main", gitDirty: false,
        dirListing: ["notes.txt", "src/"]
    )

    /// A failed command and its output, as the Ctrl-G fix sends them.
    static let fixContext = ShellContext(
        cwd: "~/work", shell: "/bin/zsh", osVersion: "macOS 27.2", dirListing: ["notes.txt"],
        lastCommand: "echo broken --flag", lastExitStatus: 1, stdinExcerpt: "echo: unknown option"
    )

    static var on: HarnessFeatures {
        var features = HarnessFeatures.baseline
        features.exampleChoice = true
        return features
    }

    static func request(_ count: Int, context: ShellContext = context) -> GenerationRequest {
        GenerationRequest(request: "do the thing", context: context, examples: Array(examples.prefix(count)))
    }

    static func builder(_ features: HarnessFeatures = on, budget: Int = 100_000) -> WindfallModel.PromptBuilder {
        var builder = WindfallModel.PromptBuilder(counter: CharacterCounter(), budget: budget)
        builder.features = features
        return builder
    }

    /// The label lines of a text, in order, as numbers.
    static func labels(_ text: String) -> [Int] {
        text.split(separator: "\n", omittingEmptySubsequences: false).compactMap { line in
            guard line.hasPrefix("Example "), line.hasSuffix(":") else { return nil }
            return Int(line.dropFirst("Example ".count).dropLast())
        }
    }

    /// `text` without its label lines.
    static func unlabelled(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !($0.hasPrefix("Example ") && $0.hasSuffix(":") && Int($0.dropFirst(8).dropLast()) != nil) }
            .joined(separator: "\n")
    }

    /// A decoded schema's property order, and its choice property's enum and description.
    static func shape(_ json: String) throws -> (order: [String], choices: [String]?, guide: String?) {
        let object = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let order = try #require(object["x-order"] as? [String])
        let properties = try #require(object["properties"] as? [String: [String: Any]])
        let choice = properties[ExampleChoice.property]
        return (order, choice?["enum"] as? [String], choice?["description"] as? String)
    }

    // MARK: the schema

    @Test func withoutAChoiceTheSchemaIsCommandDraftsOwn() {
        #expect(ExampleChoice.json(ExampleChoice.commandSchema(choices: nil)) == OnDeviceGenerator.commandSchemaJSON)
        #expect(ExampleChoice.values(count: 0).isEmpty)
    }

    @Test(arguments: 1...4)
    func theSchemaAllowsExactlyOneToNAndNone(count: Int) throws {
        let values = ExampleChoice.values(count: count)
        #expect(values == (1...count).map(String.init) + ["none"])
        let json = ExampleChoice.schemaJSON(count: count)
        let shape = try Self.shape(json)
        #expect(shape.order == ["basedOnExample", "command", "explanation"])
        #expect(shape.choices == values)
        #expect(shape.guide == "The number of the example the command adapts, or none.")
        // Command and explanation are as in CommandDraft.
        let base = try #require(try JSONSerialization.jsonObject(with: Data(OnDeviceGenerator.commandSchemaJSON.utf8)) as? [String: Any])
        let object = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let baseProperties = try #require(base["properties"] as? [String: Any])
        let properties = try #require(object["properties"] as? [String: Any])
        for name in ["command", "explanation"] {
            #expect(NSDictionary(dictionary: try #require(properties[name] as? [String: Any]))
                .isEqual(to: try #require(baseProperties[name] as? [String: Any])))
        }
        #expect(object["title"] as? String == base["title"] as? String)
        #expect(object["required"] as? [String] == ["basedOnExample", "command", "explanation"])
    }

    @Test func aDraftIsReadFromGeneratedContent() throws {
        let content = try GeneratedContent(json: #"{"basedOnExample": "2", "command": "echo 2", "explanation": "Says two."}"#)
        #expect(try ExampleChoice.draft(from: content) == RawDraft(command: "echo 2", explanation: "Says two.", basedOnExample: "2"))
    }

    /// Answers whose choice is missing, null or a number, with a good command.
    static let unreadableChoices = [
        #"{"command": "echo 2", "explanation": "Says two."}"#,
        #"{"basedOnExample": null, "command": "echo 2", "explanation": "Says two."}"#,
        #"{"basedOnExample": 2, "command": "echo 2", "explanation": "Says two."}"#,
    ]

    /// A choice that cannot be read as a string leaves the choice nil and
    /// keeps the command, which is used as generated, as `CommandDraft` reads
    /// the same answer with the switch off.
    @Test(arguments: unreadableChoices)
    func anUnreadableChoiceKeepsTheCommand(json: String) throws {
        let content = try GeneratedContent(json: json)
        let off = try CommandDraft(content)
        #expect(try ExampleChoice.draft(from: content) == RawDraft(command: off.command, explanation: off.explanation))
    }

    /// A missing command or explanation still fails, as it does without the choice.
    @Test(arguments: [#"{"basedOnExample": "1", "explanation": "Says two."}"#, #"{"basedOnExample": "1", "command": "echo 2"}"#])
    func aMissingCommandOrExplanationStillFails(json: String) throws {
        let content = try GeneratedContent(json: json)
        #expect(throws: (any Error).self) { try ExampleChoice.draft(from: content) }
        #expect(throws: (any Error).self) { try CommandDraft(content) }
    }

    // MARK: the labels, n = 0 to 4

    @Test(arguments: 0...4)
    func examplesAreLabelledOneToN(count: Int) async throws {
        let labelled = try await Self.builder().commandPrompt(for: Self.request(count), labelsExamples: true)
        let plain = try await Self.builder().commandPrompt(for: Self.request(count))
        #expect(Self.labels(labelled.instructions + "\n" + labelled.prompt) == Array(0..<count).map { $0 + 1 })
        #expect(labelled.labelledExamples == Array(Self.examples.prefix(count)))
        #expect(labelled.examplesUsed == plain.examplesUsed)
        #expect(Self.unlabelled(labelled.instructions) == plain.instructions)
        #expect(labelled.prompt == plain.prompt)
        #expect(plain.labelledExamples.isEmpty)
        if count == 0 { #expect(labelled == plain) }
    }

    @Test func theLabelSitsOnTheLineBeforeEachPair() async throws {
        let p = try await Self.builder().commandPrompt(for: Self.request(2), labelsExamples: true)
        #expect(p.instructions.hasSuffix(
            "Examples:\nExample 1:\nrequest: example request 1\ncommand: echo 1\n\nExample 2:\nrequest: example request 2\ncommand: echo 2"))
    }

    /// Labels count toward the budget, and n is what is left after trimming.
    @Test func labelsCountOnlyTheExamplesLeftAfterTrimming() async throws {
        let bare = ShellContext(cwd: "~/work", shell: "/bin/zsh", osVersion: "macOS 27.2")
        // The budget of three unlabelled examples, which three labelled ones exceed.
        let plainThree = try await Self.builder().commandPrompt(for: Self.request(3, context: bare))
        let labelledThree = try await Self.builder().commandPrompt(for: Self.request(3, context: bare), labelsExamples: true)
        let budget = plainThree.tokenCount
        #expect(labelledThree.tokenCount > budget)
        let trimmed = try await Self.builder(budget: budget).commandPrompt(for: Self.request(4, context: bare), labelsExamples: true)
        #expect(trimmed.tokenCount <= budget)
        #expect(trimmed.examplesUsed.count == 2)
        #expect(trimmed.labelledExamples == Array(Self.examples.prefix(2)))
        #expect(Self.labels(trimmed.instructions) == [1, 2])
        // Unlabelled, the same budget keeps three: the labels cost the third.
        let plain = try await Self.builder(budget: budget).commandPrompt(for: Self.request(4, context: bare))
        #expect(plain.examplesUsed.count == 3)
    }

    /// When trimming drops the last example, nothing is labelled and the call
    /// asks for no choice.
    @Test func noExampleLeftMeansNoLabelAndNoChoice() async throws {
        let empty = try await Self.builder().commandPrompt(for: Self.request(0), labelsExamples: true)
        let p = try await Self.builder(budget: empty.tokenCount).commandPrompt(for: Self.request(1), labelsExamples: true)
        #expect(p.examplesUsed.isEmpty)
        #expect(p.labelledExamples.isEmpty)
        #expect(Self.labels(p.instructions).isEmpty)
    }

    /// Under untrustedInPrompt the bundled examples in the instructions come
    /// first, then the personal ones in the prompt, numbered on.
    @Test func untrustedInPromptNumbersBundledThenHistory() async throws {
        var features = Self.on
        features.untrustedInPrompt = true
        let personal = Recipe(request: "my own request", command: "echo mine", risk: .safe, origin: .personal)
        let examples = [Self.examples[0], personal, Self.examples[1]]
        let request = GenerationRequest(request: "do the thing", context: Self.context, examples: examples)
        let p = try await Self.builder(features).commandPrompt(for: request, labelsExamples: true)
        #expect(Self.labels(p.instructions) == [1, 2])
        #expect(Self.labels(p.prompt) == [3])
        #expect(p.labelledExamples == [Self.examples[0], Self.examples[1], personal])
        #expect(p.prompt.contains("Examples from the user's history:\nExample 3:\nrequest: my own request\ncommand: echo mine"))
        let plain = try await Self.builder(features).commandPrompt(for: request)
        #expect(Self.unlabelled(p.instructions) == plain.instructions)
        #expect(Self.unlabelled(p.prompt) == plain.prompt)
    }

    // MARK: the generator

    /// A generator whose responder records each call and answers `choice`.
    static func generator(_ features: HarnessFeatures, choice: String? = "1") -> (OnDeviceGenerator, Box<[ModelCall]>) {
        let calls = Box<[ModelCall]>([])
        var generator = OnDeviceGenerator(budget: 100_000, counter: CharacterCounter(), contextSize: { 4096 })
        generator.builder.features = features
        generator.responder = { call in
            calls.with { $0.append(call) }
            return RawDraft(command: "echo done", explanation: "Says done.", basedOnExample: call.labelledExamples.isEmpty ? nil : choice)
        }
        return (generator, calls)
    }

    @Test(arguments: 0...4)
    func theGeneratorAsksForAChoiceOnlyWithExamples(count: Int) async throws {
        let (generator, calls) = Self.generator(Self.on)
        _ = try await generator.propose(Self.request(count))
        let call = try #require(calls.current.first)
        #expect(call.labelledExamples == Array(Self.examples.prefix(count)))
        #expect(Self.labels(call.instructions) == Array(0..<count).map { $0 + 1 })
        #expect(ExampleChoice.values(count: call.labelledExamples.count) == (count == 0 ? [] : (1...count).map(String.init) + ["none"]))
    }

    @Test func withTheSwitchOffNothingIsLabelled() async throws {
        let (off, offCalls) = Self.generator(.baseline)
        let (on, onCalls) = Self.generator(Self.on)
        _ = try await off.propose(Self.request(3))
        _ = try await on.propose(Self.request(0))
        let offCall = try #require(offCalls.current.first)
        #expect(offCall.labelledExamples.isEmpty)
        #expect(Self.labels(offCall.instructions).isEmpty)
        let plain = try await WindfallModel.PromptBuilder(counter: CharacterCounter(), budget: 100_000).commandPrompt(for: Self.request(3))
        #expect(offCall.instructions == plain.instructions && offCall.prompt == plain.prompt)
        #expect(try #require(onCalls.current.first).labelledExamples.isEmpty)
    }

    /// The retry prompt carries the same labels, and the choice does not reach the proposal.
    @Test func theRetryIsLabelledAndTheProposalIgnoresTheChoice() async throws {
        let (generator, calls) = Self.generator(Self.on, choice: "2")
        var retry = Self.request(3)
        retry.previousCommand = "echo bad"
        retry.feedback = [ValidationIssue(severity: .error, message: "bad flag", fixHint: "drop it")]
        let proposal = try await generator.propose(retry)
        let call = try #require(calls.current.first)
        #expect(call.prompt.contains("Your previous command was: echo bad"))
        #expect(Self.labels(call.instructions) == [1, 2, 3])
        #expect(call.labelledExamples.count == 3)
        let (plainGenerator, _) = Self.generator(Self.on, choice: nil)
        #expect(proposal == (try await plainGenerator.propose(retry)))
        #expect(proposal == Proposal(command: "echo done", explanation: "Says done.", source: .onDevice,
                                     examplesUsed: Array(Self.examples.prefix(3))))
    }

    /// The Ctrl-G fix asks with the failed command, its status and its output
    /// in the context, and gets the labels like any proposal.
    @Test func theFixIsLabelled() async throws {
        let (generator, calls) = Self.generator(Self.on)
        _ = try await generator.propose(Self.request(2, context: Self.fixContext))
        let call = try #require(calls.current.first)
        #expect(call.instructions.contains("last command: echo broken --flag (exit 1)"))
        #expect(call.instructions.contains("echo: unknown option"))
        #expect(Self.labels(call.instructions) == [1, 2])
        #expect(call.labelledExamples.count == 2)
    }

    /// Explanations never carry labels or a choice.
    @Test func theExplainPromptDoesNotChange() async throws {
        let on = try await Self.builder().explainPrompt(for: "echo 1", context: Self.fixContext)
        let off = try await Self.builder(.baseline).explainPrompt(for: "echo 1", context: Self.fixContext)
        #expect(on == off)
    }

    // MARK: a remote endpoint

    @Test func aRemoteGetsTheSamePromptWithTheSwitchOn() async throws {
        let (onRemote, onHost) = RemoteFeatureTests.remote(answering: "echo 1", features: Self.on)
        let (offRemote, offHost) = RemoteFeatureTests.remote(answering: "echo 1", features: .baseline)
        _ = try await onRemote.propose(Self.request(3))
        _ = try await offRemote.propose(Self.request(3))
        let onBody = try #require(StubURLProtocol.requests(for: onHost).first).1
        let offBody = try #require(StubURLProtocol.requests(for: offHost).first).1
        #expect(try RemoteFeatureTests.messages(onBody) == RemoteFeatureTests.messages(offBody))
        #expect(Self.labels(try RemoteFeatureTests.messages(onBody).joined(separator: "\n")).isEmpty)
    }
}
