import Foundation
import Testing
import WindfallKit
@testable import WindfallModel

/// The prompt switches of Evals/experiments/stdin-input.md: `stdinInstruction`
/// and `stdinNoListing`. Each changes the command prompt only when the request
/// has piped input (`ShellContext.hasPipedInput`).
@Suite("Piped-input prompt switches")
struct StdinPromptTests {
    static let listing = ["README.md", "output.log", "src/"]
    static let examples = [
        Recipe(request: "sort lines numerically", command: "sort -n", risk: .safe),
        Recipe(request: "count lines", command: "wc -l", risk: .safe),
    ]

    static func context(excerpt: String? = "3\n1\n2", piped: Bool = true) -> ShellContext {
        ShellContext(cwd: "~/project", shell: "/bin/zsh", osVersion: "macOS 27.2.0", gitBranch: "main", gitDirty: false,
                     dirListing: listing, stdinExcerpt: excerpt, stdinIsPiped: piped)
    }

    static func prompt(_ features: HarnessFeatures, context: ShellContext = context(), request: String = "sort these numbers",
                       feedback: [ValidationIssue] = [], previous: String? = nil) async throws -> AssembledPrompt {
        var builder = PromptBuilder(counter: CharacterCounter(), budget: 100_000)
        builder.features = features
        let generation = GenerationRequest(request: request, context: context, examples: examples, feedback: feedback,
                                           previousCommand: previous)
        return try await builder.commandPrompt(for: generation)
    }

    /// The switches as they were when the stdin experiment was pre-registered:
    /// baseline plus redaction. These tests pin the stdin switches, so they must
    /// not move when `HarnessFeatures.production` gains a kept switch.
    static let base: HarnessFeatures = {
        var features = HarnessFeatures.baseline
        features.redactSecrets = true
        return features
    }()

    static func features(_ edit: (inout HarnessFeatures) -> Void) -> HarnessFeatures {
        var features = base
        edit(&features)
        return features
    }

    static let allOn = features { $0.stdinInstruction = true; $0.stdinNoListing = true; $0.stdinLint = true }

    // MARK: stdinInstruction

    /// The switch adds one rule after the others and relabels the excerpt; nothing else moves.
    @Test func instructionAddsTheRuleAndTheLabel() async throws {
        let off = try await Self.prompt(Self.base)
        let on = try await Self.prompt(Self.features { $0.stdinInstruction = true })
        #expect(off.instructions.contains("\npiped input:\n3\n1\n2"))
        #expect(on.instructions.contains("\n" + PromptText.stdinInstructionLabel + "\n3\n1\n2"))
        #expect(on.instructions.contains("when needed.\n" + PromptText.stdinRule + "\n\nContext:"))
        let undone = on.instructions
            .replacingOccurrences(of: "\n" + PromptText.stdinRule, with: "")
            .replacingOccurrences(of: PromptText.stdinInstructionLabel, with: PromptText.stdinLabel)
        #expect(undone == off.instructions)
        #expect(on.prompt == off.prompt)
        #expect(on.listingCount == off.listingCount)
    }

    /// With untrusted text in the prompt, the rule stays in the instructions
    /// and the new label is inside the shell data block.
    @Test func instructionWithUntrustedInPrompt() async throws {
        let on = try await Self.prompt(Self.features { $0.untrustedInPrompt = true; $0.stdinInstruction = true })
        #expect(on.instructions.hasSuffix(PromptText.stdinRule + "\n\nExamples:\n" + PromptText.pairs(Self.examples)))
        #expect(on.prompt.contains("<shell-data>"))
        #expect(on.prompt.contains("\n" + PromptText.stdinInstructionLabel + "\n3\n1\n2\n"))
        #expect(!on.prompt.contains("\npiped input:\n"))
    }

    /// The rule goes after rule 1 as reworded by `exampleRuleV2`, and after any rule text the eval swaps in.
    @Test func instructionFollowsAnyRoleText() async throws {
        let v2 = try await Self.prompt(Self.features { $0.exampleRuleV2 = true; $0.stdinInstruction = true })
        #expect(v2.instructions.contains(PromptText.exampleRuleV2))
        #expect(v2.instructions.contains("when needed.\n" + PromptText.stdinRule + "\n\nContext:"))
        #expect(PromptText.withStdinRule("Write a command.\n\n") == "Write a command.\n" + PromptText.stdinRule)
    }

    // MARK: stdinNoListing

    @Test func noListingDropsTheListing() async throws {
        let off = try await Self.prompt(Self.base)
        let on = try await Self.prompt(Self.features { $0.stdinNoListing = true })
        #expect(off.instructions.contains("files here: README.md, output.log, src/"))
        #expect(off.listingCount == 3)
        #expect(!on.instructions.contains("files here:"))
        #expect(on.listingCount == 0)
        #expect(on.instructions == off.instructions.replacingOccurrences(of: "\nfiles here: README.md, output.log, src/", with: ""))
        #expect(on.prompt == off.prompt)
    }

    // MARK: only with piped input

    /// A Ctrl-G fix puts the failed command's output in the same field. With
    /// every switch on, its prompt is the prompt with them off.
    @Test func aFixRequestsOutputChangesNothing() async throws {
        let fix = Self.context(excerpt: "make: *** [all] Error 2", piped: false)
        let issue = ValidationIssue(severity: .error, message: "x is not installed", fixHint: "use y")
        for base in [Self.base, Self.features { $0.untrustedInPrompt = true }] {
            var on = base
            on.stdinInstruction = true
            on.stdinNoListing = true
            on.stdinLint = true
            #expect(try await Self.prompt(on, context: fix) == Self.prompt(base, context: fix))
            #expect(try await Self.prompt(on, context: fix, feedback: [issue], previous: "x") ==
                    Self.prompt(base, context: fix, feedback: [issue], previous: "x"))
        }
    }

    /// A marked context with no excerpt, or an empty one, has no piped input.
    @Test func noExcerptChangesNothing() async throws {
        for excerpt in [nil, ""] as [String?] {
            let context = Self.context(excerpt: excerpt, piped: true)
            #expect(!context.hasPipedInput)
            #expect(try await Self.prompt(Self.allOn, context: context) == Self.prompt(Self.base, context: context))
        }
    }

    /// Explanations and diagnoses keep the old label and their own prompt.
    @Test func explainPromptsDoNotChange() async throws {
        for base in [Self.base, Self.features { $0.untrustedInPrompt = true }] {
            var on = base
            on.stdinInstruction = true
            on.stdinNoListing = true
            var offBuilder = PromptBuilder(counter: CharacterCounter(), budget: 100_000)
            offBuilder.features = base
            var onBuilder = offBuilder
            onBuilder.features = on
            let piped = Self.context()
            #expect(try await onBuilder.explainPrompt(for: "", context: piped) == offBuilder.explainPrompt(for: "", context: piped))
            #expect(try await onBuilder.explainPrompt(for: "ls -l", context: piped) == offBuilder.explainPrompt(for: "ls -l", context: piped))
        }
    }

    /// The rule is plain text about standard input; it names no file or command.
    @Test func theTextNamesNoFileOrCommand() {
        for text in [PromptText.stdinRule, PromptText.stdinInstructionLabel] {
            #expect(text.contains("standard input"))
            #expect(!text.contains("`"))
            for name in Self.listing { #expect(!text.contains(name)) }
        }
    }
}
