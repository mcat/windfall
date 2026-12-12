import Foundation
import WindfallKit

// The two switches of Evals/experiments/stdin-mechanism.md. Each acts only
// when the request has piped input (`ShellContext.hasPipedInput`): not on a
// Ctrl-G fix, whose excerpt is the failed command's output, and not on any
// other request, which gets the same examples, prompts and command as with
// the switches off.
//
// - stdinExamples: the two examples below come first, and the retriever is
//   asked for two fewer recipes, so the prompt shows as many examples as
//   before. The rank-1 recipe of exactMatchShortcut and rankOneFallback is
//   still the best retrieved one.
// - stdinRepair: after the retry and any escalation, the final command goes
//   through `stdinRepairer`. Its repair replaces the command only when lint,
//   with the request checker's issues when those switches are on, finds no
//   error in it. The result then carries the repair, the panel shows the
//   repaired command, and risk is assessed on it.

extension Agent {
    /// The fixed examples of `stdinExamples`, in prompt order. Their text is
    /// set by the pre-registration and may not change.
    public static let pipedInputExamples: [Recipe] = [
        Recipe(request: "number each line", command: "nl -ba", risk: .safe),
        Recipe(request: "join the lines with commas", command: "paste -sd, -", risk: .safe),
    ]

    /// True when `stdinExamples` applies to a request in `context`.
    func usesPipedInputExamples(_ context: ShellContext) -> Bool {
        features.stdinExamples && context.hasPipedInput
    }

    /// How many recipes to retrieve: `exampleLimit`, less the fixed examples when they apply.
    func retrievalLimit(_ context: ShellContext) -> Int {
        usesPipedInputExamples(context) ? max(0, exampleLimit - Self.pipedInputExamples.count) : exampleLimit
    }

    /// The examples for the prompt: the retrieved ones, after the fixed examples when they apply.
    func withPipedInputExamples(_ retrieved: [Recipe], context: ShellContext) -> [Recipe] {
        usesPipedInputExamples(context) ? Self.pipedInputExamples + retrieved : retrieved
    }

    /// The final attempt with its command repaired for piped input, and the
    /// repair, or nil when `stdinRepair` does not apply, nothing is left out,
    /// or the repaired command has an error.
    func repairedForPipedInput(_ final: Attempt, base: GenerationRequest) async -> (attempt: Attempt, repair: PipedInputRepair)? {
        guard features.stdinRepair, base.context.hasPipedInput, let stdinRepairer,
              let repair = stdinRepairer.repair(final.proposal.command), repair.command != final.proposal.command else { return nil }
        progress(.validating)
        let (issues, linted) = await checked(repair.command, request: base)
        var attempt = final
        attempt.proposal.command = repair.command
        attempt.issues = issues
        attempt.lintHints = linted.compactMap(\.fixHint)
        return attempt.hasErrors ? nil : (attempt, repair)
    }
}
