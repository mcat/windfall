import Foundation

/// Switches for harness changes under evaluation. Each one is off in
/// `baseline`, so an eval with no `features` in its config measures the
/// harness as it was, and a bundle can be compared with the bundle minus any
/// one change. `production` is what windfall itself runs with; a change moves
/// into it only after it passes its eval.
///
/// Roadmap numbers refer to docs/research/terminal-agents-and-harness.md.
public struct HarnessFeatures: Codable, Sendable, Hashable {
    // Item 11: untrusted content and secrets.
    /// Instructions keep the role, rules and bundled recipes; the cwd, listing,
    /// last command, piped input and personal-history examples move into the
    /// prompt inside delimiters, before the request.
    public var untrustedInPrompt = false
    /// Redact secrets before history is stored and before a remote call.
    public var redactSecrets = false

    // Item 12: answers that need no model, and a last-resort fallback.
    /// Return a recipe without a model call when the normalized request equals
    /// its request and every value in its command comes from the request.
    /// Off in the eval's measurement; reported as its own slice.
    public var exactMatchShortcut = false
    /// When the final command still has lint errors, use the rank-1 recipe if
    /// it is lint-clean. Approval then asks for the typed "yes" that the
    /// command with errors needed, since the recipe can be for another request.
    public var rankOneFallback = false

    // Item 13: retrieval.
    /// Split synonym groups that conflate different intents (quit versus force-kill, and others).
    public var splitSynonymGroups = false
    /// Rank file recipes above folder recipes for requests about files, and the reverse.
    public var fileFolderRanking = false

    // Item 14: retry.
    /// Retry on retryable warnings, keep the better attempt, re-query retrieval
    /// with the fix hint, and give a generic hint for unknown commands.
    public var broadRetry = false
    /// Apply known GNU-to-BSD rewrites in code instead of spending a retry.
    public var mechanicalFixes = false

    // Item 15: prompt.
    /// Rule 1 reworded: use the example whose command does what is asked, and
    /// add or change flags when the request needs them.
    public var exampleRuleV2 = false
    /// Leave the cwd listing out when the request names a file, folder or URL.
    public var dropListingForPaths = false

    // Item 16: verification from the installed man pages.
    /// Lint unknown flags against a per-utility flag table parsed from this Mac's mdoc man pages.
    public var flagTable = false

    // Item 17: request-versus-command checks.
    /// Rules pairing a request pattern with a command pattern and a fix message, written from failure classes.
    public var requestRules = false
    /// Extract slots from the request (numbers with units, counts, extensions,
    /// order words), list them in the prompt, and post-check the command covers them.
    public var slotCoverage = false

    // Item 18: library coverage.
    /// Add recipes imported from tldr pages (osx and common, BSD-filtered),
    /// ranked below curated recipes.
    public var tldrLibrary = false
    /// Item 18b (Evals/experiments/phase3-single-switches.md): index library-side
    /// tldr recipes in a separate secondary BM25 index so curated IDF and ranking
    /// stay untouched, filling only missing slots or a single uncovered tail slot.
    public var strictTldrLibrary = false

    // Commands that read piped input (no roadmap number; pre-registered in
    // Evals/experiments/stdin-input.md). Each acts only when the request has
    // piped input (`ShellContext.hasPipedInput`): not on a Ctrl-G fix, whose
    // excerpt is the failed command's output, and not on any other request.
    /// The prompt says the command gets the piped input on its standard input
    /// and should read it there, not from a file, and the excerpt's label says the same.
    public var stdinInstruction = false
    /// With piped input, the prompt leaves out the folder listing.
    public var stdinNoListing = false
    /// With piped input, a lint error when the first simple command names a
    /// file from the listing as an operand or redirects one into its input.
    public var stdinLint = false

    // Commands that read piped input, by mechanism (no roadmap number;
    // pre-registered in Evals/experiments/stdin-mechanism.md). Like the three
    // above, each acts only when the request has piped input
    // (`ShellContext.hasPipedInput`).
    /// After the agent's final proposal, the first simple command loses the
    /// operands that name files it reads and the redirections that feed it a
    /// file (`<`), when it is a filter the repair knows, the command then reads
    /// standard input, and the result has no lint error (`PipedInputRepairer`).
    /// The panel says what was left out under the model's explanation.
    public var stdinRepair = false
    /// With piped input, two fixed examples that read standard input come
    /// before the retrieved ones, and two fewer recipes are retrieved
    /// (`Agent.pipedInputExamples`).
    public var stdinExamples = false

    // Item 21: which example the command adapts (pre-registered in
    // Evals/experiments/example-choice.md). Acts only on command proposals
    // of the on-device generator (a first attempt, a retry, a Ctrl-G fix)
    // whose prompt shows at least one example; a remote endpoint, an
    // explanation and an answer get what they always got.
    /// The prompt labels its examples "Example 1:" to "Example n:", and the
    /// response schema gets a first property, `basedOnExample`, whose value
    /// is "1" to "n" or "none" (`ExampleChoice`). Nothing reads the choice
    /// but the eval's trace and case result.
    public var exampleChoice = false

    // Item 24, first part: the retry as a second turn (pre-registered in
    // Evals/experiments/session-retry.md). Acts only on command proposals
    // of the on-device generator (a first attempt and its retries, a Ctrl-G
    // fix); a remote endpoint, an explanation and an answer get what they
    // always got, and so does every call that is not a retry.
    /// A retry is sent as the next turn of the session that made the attempt
    /// it follows, with the retry feedback alone as its prompt and that
    /// session's schema and options. It goes to a fresh session, as with the
    /// switch off, when the transcript does not fit the context window, the
    /// session reports another error before answering, or the attempt came
    /// from another model or endpoint; the eval's trace says which.
    public var sessionRetry = false

    // Item 23b: off-topic questions (pre-registered in
    // Evals/experiments/phase3-single-switches.md).
    /// Adds a rule to `PromptText.commandRole` telling command proposals to
    /// answer general-knowledge questions with a brief `printf` and without
    /// touching files or the network.
    public var offTopicEcho = false

// Item 23: decline and clarify outcomes (pre-registered in
    // Evals/experiments/request-outcomes.md).
    /// A deterministic request-side table may return `decline(reason)` for a
    /// general-knowledge question, a catastrophic request or a request for a
    /// tool or system macOS does not have, and `clarify(question)` for a
    /// destructive request whose target is too broad. It runs before retrieval
    /// and generation, never changes a command and never lowers a risk level.
    public var requestOutcome = false

    // Item 19: read-only dry-run feedback (pre-registered in
    // Evals/experiments/dry-run-feedback.md).
    /// After the ordinary pipeline, a classifier-safe command on the read-only
    /// allowlist may run once in the read-only sandbox, and a nonzero exit or
    /// stderr starts one on-device retry with the observation. It also needs
    /// the user's `ModelConfig.dryRunFeedback` opt-in; the eval's opt-in is its
    /// config's copy of this switch. Off in `baseline` and `production`.
    public var dryRunFeedback = false

    // Item 20: routing (pre-registered in
    // Evals/experiments/confidence-escalation.md).
    /// After the on-device attempt, a deterministic score from retrieval
    /// coverage, remaining lint issues, the classifier's risk class and
    /// verbatim use of a non-top retrieved example may spend the one remote
    /// escalation call on a lint-clean command. It adds no model call, acts
    /// only under `EscalationPolicy.onFailure` with a remote configured, and
    /// never reads a dry-run observation or probe output. Off in `baseline`
    /// and `production`.
    public var confidenceEscalation = false

    // Item 27: harness-driven bounded probe (pre-registered in
    // Evals/experiments/probe-step.md).
    /// Before the first on-device generation, a deterministic request-side
    /// selector may choose one fixed read-only command (a listing, git status
    /// or diff summary, disk usage, or folder size). The read-only runner
    /// executes it in the cwd and its observation goes into that one
    /// command-generation prompt. It adds no model call, never runs for an
    /// unsafe or compound request or an ineligible cwd, and never reaches a
    /// retry, a remote endpoint, history, or the outcome log. Off in
    /// `baseline` and `production`.
    public var probeStep = false

    public init() {}

    /// Every change off: the harness before roadmap items 11 to 15.
    public static let baseline = HarnessFeatures()

    /// What windfall runs with. Changes that alter what the model sees or what
    /// the agent answers are added here only after their eval.
    ///
    /// The roadmap items 11 to 15 experiment
    /// (Evals/experiments/bundle-11-15-results.md) kept none of those: the
    /// bundle failed its pre-registered decision rule. A switch of that kind
    /// moves here only after a pre-registered experiment of its own.
    ///
    /// `redactSecrets` is the exception, turned on by the project owner on
    /// 2026-11-22 as a privacy safeguard. It changes only what is written to
    /// personal history and what is sent to a remote model, never the
    /// on-device prompt or the command to run, and it changed no answer in any
    /// eval run, so no eval can earn it a place or rule it out.
    ///
    /// The roadmap items 16 to 18 experiment
    /// (Evals/experiments/items-16-18-results.md) kept `flagTable` (item 16)
    /// by its decision rule, and did not keep `requestRules` and `slotCoverage`
    /// (item 17) or `tldrLibrary` (item 18). Its review then found that the
    /// flag table rejected correct commands for tools whose man pages list
    /// fewer options than the binary accepts (afplay, open, mdfind and others),
    /// which the 731-command known-good set did not cover. The fix changes
    /// what the check rejects after the held-out data was read, so `flagTable`
    /// is off again until a new pre-registered experiment measures the fixed table.
    ///
    /// The Phase 3 single-switch experiment
    /// (Evals/experiments/phase3-single-switches-results.md) kept
    /// `strictTldrLibrary` and `offTopicEcho`, and the owner accepted both on
    /// 2026-12-05 under the dev160 reading of the pre-registration: the 26
    /// frozen left-out `dev-synth.jsonl` slice-tag disagreements count as the
    /// frozen `dev-seeded.jsonl` ones do, and the off-topic traps are the 16
    /// cases of `Evals/dev-traps.jsonl`. `splitSynonymGroups`,
    /// `fileFolderRanking` and `mechanicalFixes` failed their rule and stay off.
    public static let production: HarnessFeatures = {
        var features = HarnessFeatures.baseline
        features.redactSecrets = true
        features.strictTldrLibrary = true
        features.offTopicEcho = true
        return features
    }()

    /// The field names, for config validation and reports.
    public static let fieldNames = [
        "untrustedInPrompt", "redactSecrets", "exactMatchShortcut", "rankOneFallback",
        "splitSynonymGroups", "fileFolderRanking", "broadRetry", "mechanicalFixes",
        "exampleRuleV2", "dropListingForPaths", "flagTable", "requestRules", "slotCoverage",
        "tldrLibrary", "strictTldrLibrary",
        "stdinInstruction", "stdinNoListing", "stdinLint", "stdinRepair", "stdinExamples",
"exampleChoice", "sessionRetry", "offTopicEcho", "requestOutcome",
        "dryRunFeedback", "confidenceEscalation", "probeStep",
    ]

    /// Names of the switches that are on, in declaration order.
    public var enabled: [String] {
        let values = [untrustedInPrompt, redactSecrets, exactMatchShortcut, rankOneFallback,
                      splitSynonymGroups, fileFolderRanking, broadRetry, mechanicalFixes,
                      exampleRuleV2, dropListingForPaths, flagTable, requestRules, slotCoverage,
                      tldrLibrary, strictTldrLibrary,
                      stdinInstruction, stdinNoListing, stdinLint, stdinRepair, stdinExamples,
exampleChoice, sessionRetry, offTopicEcho, requestOutcome,
                      dryRunFeedback, confidenceEscalation, probeStep]
        return zip(Self.fieldNames, values).filter(\.1).map(\.0)
    }

    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        untrustedInPrompt = try c.decodeIfPresent(Bool.self, forKey: .untrustedInPrompt) ?? false
        redactSecrets = try c.decodeIfPresent(Bool.self, forKey: .redactSecrets) ?? false
        exactMatchShortcut = try c.decodeIfPresent(Bool.self, forKey: .exactMatchShortcut) ?? false
        rankOneFallback = try c.decodeIfPresent(Bool.self, forKey: .rankOneFallback) ?? false
        splitSynonymGroups = try c.decodeIfPresent(Bool.self, forKey: .splitSynonymGroups) ?? false
        fileFolderRanking = try c.decodeIfPresent(Bool.self, forKey: .fileFolderRanking) ?? false
        broadRetry = try c.decodeIfPresent(Bool.self, forKey: .broadRetry) ?? false
        mechanicalFixes = try c.decodeIfPresent(Bool.self, forKey: .mechanicalFixes) ?? false
        exampleRuleV2 = try c.decodeIfPresent(Bool.self, forKey: .exampleRuleV2) ?? false
        dropListingForPaths = try c.decodeIfPresent(Bool.self, forKey: .dropListingForPaths) ?? false
        flagTable = try c.decodeIfPresent(Bool.self, forKey: .flagTable) ?? false
        requestRules = try c.decodeIfPresent(Bool.self, forKey: .requestRules) ?? false
        slotCoverage = try c.decodeIfPresent(Bool.self, forKey: .slotCoverage) ?? false
        tldrLibrary = try c.decodeIfPresent(Bool.self, forKey: .tldrLibrary) ?? false
        strictTldrLibrary = try c.decodeIfPresent(Bool.self, forKey: .strictTldrLibrary) ?? false
        stdinInstruction = try c.decodeIfPresent(Bool.self, forKey: .stdinInstruction) ?? false
        stdinNoListing = try c.decodeIfPresent(Bool.self, forKey: .stdinNoListing) ?? false
        stdinLint = try c.decodeIfPresent(Bool.self, forKey: .stdinLint) ?? false
        stdinRepair = try c.decodeIfPresent(Bool.self, forKey: .stdinRepair) ?? false
        stdinExamples = try c.decodeIfPresent(Bool.self, forKey: .stdinExamples) ?? false
        exampleChoice = try c.decodeIfPresent(Bool.self, forKey: .exampleChoice) ?? false
        sessionRetry = try c.decodeIfPresent(Bool.self, forKey: .sessionRetry) ?? false
        offTopicEcho = try c.decodeIfPresent(Bool.self, forKey: .offTopicEcho) ?? false
requestOutcome = try c.decodeIfPresent(Bool.self, forKey: .requestOutcome) ?? false
        dryRunFeedback = try c.decodeIfPresent(Bool.self, forKey: .dryRunFeedback) ?? false
        confidenceEscalation = try c.decodeIfPresent(Bool.self, forKey: .confidenceEscalation) ?? false
        probeStep = try c.decodeIfPresent(Bool.self, forKey: .probeStep) ?? false
    }
}
