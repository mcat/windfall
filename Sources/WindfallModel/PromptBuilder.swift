import Foundation
import WindfallKit

/// Instructions and prompt for one model call, after budget trimming.
public struct AssembledPrompt: Sendable, Hashable {
    public var instructions: String
    public var prompt: String
    /// The examples that survived trimming, in rank order. That is also prompt
    /// order, except that `untrustedInPrompt` moves personal ones into the prompt.
    public var examplesUsed: [Recipe]
    /// How many listing entries made it into the prompt.
    public var listingCount: Int
    /// The stdin excerpt as sent, possibly shortened.
    public var stdinExcerpt: String?
    /// Token count of instructions plus prompt, as measured by the counter.
    public var tokenCount: Int
    /// The examples labelled "Example 1:" to "Example n:" (`exampleChoice`),
    /// in label order: the ones that survived trimming, in the order the
    /// prompt shows them. Empty when the examples are not labelled.
    public var labelledExamples: [Recipe] = []
}

/// Builds prompts and keeps them within a token budget.
///
/// When over budget it drops, in order: listing entries (last first), lower
/// ranked examples (down to one), then shortens the stdin excerpt keeping head
/// and tail, and as a last resort drops the final example.
///
/// Three switches in `features` change the text; with all of them off the
/// prompts are what they were before the switches existed:
/// - `untrustedInPrompt` keeps the role, the rules and the bundled examples in
///   the instructions, and moves the cwd, git state, listing, last command,
///   stdin and personal-history examples into the prompt, in a delimited
///   block before the request. Explain and diagnose prompts move their
///   context the same way. Trimming works on the same items in the same order.
/// - `exampleRuleV2` rewords rule 1 (see `PromptText.exampleRuleV2`).
/// - `dropListingForPaths` leaves the listing out when the request names a
///   file, folder or URL (see `PathMention`).
///
/// `slotCoverage` (roadmap item 17) puts a line listing the request's slots
/// (`RequestSlots`) right before the request line. With it off, or with no
/// slots in the request, the prompt is unchanged.
///
/// `commandPrompt(for:labelsExamples:)` with `labelsExamples` (roadmap
/// item 21, `exampleChoice`) labels each example "Example 1:" to "Example n:"
/// on a line before its pair, for the n examples left after trimming, in the
/// order shown: under `untrustedInPrompt` the bundled ones in the
/// instructions first, then the personal ones in the prompt. The labels count
/// toward the budget. Only the on-device generator asks for them, so a
/// remote endpoint gets the same prompt with the switch on or off.
///
/// Two switches of the piped-input experiment (Evals/experiments/stdin-input.md)
/// act only when the request has piped input (`ShellContext.hasPipedInput`),
/// so a request without it, a Ctrl-G fix included, gets the same prompt:
/// - `stdinInstruction` adds a rule saying the command gets the input on its
///   standard input (`PromptText.stdinRule`) and relabels the excerpt;
/// - `stdinNoListing` leaves the listing out.
/// Explain and diagnose prompts do not change.
public struct PromptBuilder: Sendable {
    public var counter: any TokenCounting
    /// Maximum tokens for instructions plus prompt.
    public var budget: Int
    public var maxListing: Int
    public var maxExamples: Int
    /// Shortest stdin excerpt worth keeping before it is dropped.
    public var minStdinCharacters: Int
    /// The role and rule text that opens the command instructions.
    /// Evals swap it to test prompt variants.
    public var commandRole: String
    /// The template for one example pair. Evals swap it to optimize the
    /// example text; the default is `PromptText.examplePairTemplate`.
    public var exampleTemplate: String
    /// The template for retry feedback, in both feedback styles. Evals swap
    /// it to optimize the retry text; the default is
    /// `PromptText.retryFeedbackTemplate`.
    public var retryTemplate: String
    /// Harness changes under evaluation that live in prompt assembly (roadmap items 11 and 15).
    public var features = HarnessFeatures.baseline

    /// The rule text windfall ships with.
    public static var defaultCommandRole: String { PromptText.commandRole }
    /// The example pair template windfall ships with.
    public static var defaultExampleTemplate: String { PromptText.examplePairTemplate }
    /// The retry feedback template windfall ships with.
    public static var defaultRetryTemplate: String { PromptText.retryFeedbackTemplate }

    public init(
        counter: any TokenCounting, budget: Int = 2800, maxListing: Int = 15, maxExamples: Int = 4,
        minStdinCharacters: Int = 240, commandRole: String = PromptBuilder.defaultCommandRole,
        exampleTemplate: String = PromptBuilder.defaultExampleTemplate,
        retryTemplate: String = PromptBuilder.defaultRetryTemplate
    ) {
        self.counter = counter
        self.budget = budget
        self.maxListing = maxListing
        self.maxExamples = maxExamples
        self.minStdinCharacters = minStdinCharacters
        self.commandRole = commandRole
        self.exampleTemplate = exampleTemplate
        self.retryTemplate = retryTemplate
    }

    /// Prompt for proposing a command.
    /// - Parameter labelsExamples: label the examples for `exampleChoice`.
    ///   Without examples there is nothing to label, and the prompt is the usual one.
    public func commandPrompt(for request: GenerationRequest, labelsExamples: Bool = false) async throws -> AssembledPrompt {
        let piped = request.context.hasPipedInput
        let instructsStdin = features.stdinInstruction && piped
        var role = features.exampleRuleV2 ? PromptText.withExampleRuleV2(commandRole) : commandRole
        if instructsStdin { role = PromptText.withStdinRule(role) }
        if features.offTopicEcho { role = PromptText.withOffTopicRule(role) }
        let stdinLabel = instructsStdin ? PromptText.stdinInstructionLabel : PromptText.stdinLabel
        let noListing = (features.dropListingForPaths && PathMention.namesPath(request.request, listing: request.context.dirListing))
            || (features.stdinNoListing && piped)
        let examples = Array(request.examples.prefix(maxExamples))
        let slots = features.slotCoverage ? RequestSlots.promptLine(RequestSlots.extract(request.request)) : nil
        if features.untrustedInPrompt {
            var assembled = try await fit(context: request.context, examples: examples, startListing: noListing ? [] : nil) { listing, examples, stdin in
                let (bundled, history) = Self.bundledAndHistory(examples)
                return (
                    PromptText.trustedInstructions(
                        role: role, examples: bundled, labelled: labelsExamples, exampleTemplate: exampleTemplate
                    ),
                    PromptText.untrustedCommandPrompt(
                        request, listing: listing, stdin: stdin, history: history, slots: slots, stdinLabel: stdinLabel,
                        firstHistoryLabel: labelsExamples ? bundled.count + 1 : nil,
                        exampleTemplate: exampleTemplate, retryTemplate: retryTemplate
                    )
                )
            }
            if labelsExamples {
                let (bundled, history) = Self.bundledAndHistory(assembled.examplesUsed)
                assembled.labelledExamples = bundled + history
            }
            return assembled
        }
        let prompt = PromptText.withSlots(
            PromptText.commandPrompt(request, retryTemplate: retryTemplate), line: slots
        )
        var assembled = try await fit(context: request.context, examples: examples, startListing: noListing ? [] : nil) { listing, examples, stdin in
            (PromptText.commandInstructions(
                request.context, listing: listing, examples: examples, stdin: stdin, role: role, stdinLabel: stdinLabel,
                labelled: labelsExamples, exampleTemplate: exampleTemplate
            ), prompt)
        }
        if labelsExamples { assembled.labelledExamples = assembled.examplesUsed }
        return assembled
    }

    /// The retry feedback a command prompt ends with, alone: the text
    /// `PromptText.feedback(previous:issues:)` gives, or under
    /// `untrustedInPrompt` the delimited form that prompt uses. A retry under
    /// `sessionRetry` sends it as the next turn. Empty without feedback.
    public func retryFeedback(for request: GenerationRequest) -> String {
        features.untrustedInPrompt
            ? PromptText.untrustedFeedback(
                previous: request.previousCommand, issues: request.feedback, dryRun: request.dryRunObservation,
                template: retryTemplate
            )
            : PromptText.feedback(
                previous: request.previousCommand, issues: request.feedback, dryRun: request.dryRunObservation,
                template: retryTemplate
            )
    }

    /// Examples split as `untrustedInPrompt` places them: bundled ones in the
    /// instructions, personal-history ones in the prompt, each in rank order.
    static func bundledAndHistory(_ examples: [Recipe]) -> (bundled: [Recipe], history: [Recipe]) {
        (examples.filter { $0.origin != .personal }, examples.filter { $0.origin == .personal })
    }

    /// Prompt for explaining a command, or diagnosing an error when `context.stdinExcerpt` is set.
    public func explainPrompt(for text: String, context: ShellContext) async throws -> AssembledPrompt {
        let diagnosing = !(context.stdinExcerpt ?? "").isEmpty
        let role = diagnosing ? PromptText.diagnoseRole : PromptText.explainRole
        let prompt: String
        if diagnosing {
            let subject = text.isEmpty ? (context.lastCommand ?? "") : text
            prompt = subject.isEmpty
                ? "What went wrong in the piped input, and how do I fix it?"
                : "What went wrong with: \(subject)\nHow do I fix it?"
        } else {
            prompt = "Explain this command: \(text)"
        }
        // No listing for explanations: it rarely helps and costs tokens.
        if features.untrustedInPrompt {
            return try await fit(context: context, examples: [], startListing: []) { listing, _, stdin in
                (role, PromptText.shellData(context, listing: listing, stdin: stdin) + "\n\n" + prompt)
            }
        }
        return try await fit(context: context, examples: [], startListing: []) { listing, _, stdin in
            (role + "\n\n" + PromptText.context(context, listing: listing, stdin: stdin), prompt)
        }
    }

    /// Renders with `render` and trims until instructions plus prompt fit the budget.
    /// `render` gets the listing, examples and stdin left, and returns the
    /// instructions and the prompt.
    private func fit(
        context: ShellContext,
        examples startExamples: [Recipe],
        startListing: [String]? = nil,
        render: ([String], [Recipe], String?) -> (instructions: String, prompt: String)
    ) async throws -> AssembledPrompt {
        var listing = startListing ?? Array(context.dirListing.prefix(maxListing))
        var examples = startExamples
        var stdin = context.stdinExcerpt
        var droppedLastExample = false

        while true {
            let (instructions, prompt) = render(listing, examples, stdin)
            let tokens = try await counter.tokenCount(instructions + "\n\n" + prompt)
            let result = AssembledPrompt(
                instructions: instructions, prompt: prompt, examplesUsed: examples,
                listingCount: listing.count, stdinExcerpt: stdin, tokenCount: tokens
            )
            if tokens <= budget { return result }

            if !listing.isEmpty {
                listing.removeLast()
            } else if examples.count > 1 {
                examples.removeLast()
            } else if let current = stdin, !current.isEmpty {
                let target = current.count / 2
                stdin = target < minStdinCharacters ? nil : PromptText.truncateHeadTail(current, maxCharacters: target)
            } else if !examples.isEmpty && !droppedLastExample {
                examples.removeLast()
                droppedLastExample = true
            } else {
                // Nothing left to trim. Send it and let the model decide.
                return result
            }
        }
    }
}
