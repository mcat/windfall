// Protocols for the retry and repair changes of roadmap item 14. The agent
// loop lives in WindfallApp, which cannot import WindfallRisk, so the lint
// knowledge it needs comes in through these.

/// One rewrite applied to a command in code, without a model call.
public struct AppliedFix: Codable, Sendable, Hashable {
    /// A short rule name, such as "du --max-depth".
    public var rule: String
    /// The words that were replaced, as the command had them.
    public var before: String
    /// The words written in their place.
    public var after: String

    public init(rule: String, before: String, after: String) {
        self.rule = rule
        self.before = before
        self.after = after
    }
}

/// A command after mechanical rewrites, with every rewrite that was applied.
public struct CommandRepair: Sendable, Hashable {
    public var command: String
    /// Empty when nothing was rewritten; `command` is then the input unchanged.
    public var fixes: [AppliedFix]

    public init(command: String, fixes: [AppliedFix] = []) {
        self.command = command
        self.fixes = fixes
    }
}

/// Rewrites options that fail on macOS into their exact BSD equivalents,
/// such as `du --max-depth=1` into `du -d 1`. A rewrite is applied only when
/// it keeps the meaning exactly; otherwise the command is returned unchanged.
public protocol CommandRepairing: Sendable {
    func repair(_ command: String) -> CommandRepair
}

/// What the retry loop needs to know about lint issues.
public protocol RetryAdvising: Sendable {
    /// True when a warning is worth a retry for this request, such as a
    /// placeholder the request itself does not contain.
    func isRetryableWarning(_ issue: ValidationIssue, request: String) -> Bool
    /// The issue with a fix hint added when it has none and a general one
    /// applies, such as for a command that is not installed.
    func remediated(_ issue: ValidationIssue) -> ValidationIssue
}

/// A command that keeps piped input from reaching it, with the words that do
/// so left out (`HarnessFeatures.stdinRepair`, Evals/experiments/stdin-mechanism.md).
public struct PipedInputRepair: Codable, Sendable, Hashable {
    /// The command as the agent proposed it.
    public var original: String
    /// The command with those words left out.
    public var command: String
    /// The words left out, as the command had them, in order: operands such
    /// as `notes.txt`, and redirections such as `< notes.txt`.
    public var removed: [String]

    public init(original: String, command: String, removed: [String]) {
        self.original = original
        self.command = command
        self.removed = removed
    }
}

/// Leaves out what keeps a command from reading the piped input: the
/// operands of its first simple command that name files it reads, and the
/// redirections that feed that command a file.
public protocol PipedInputRepairing: Sendable {
    /// The repair of `command`, or nil when there is nothing to leave out, when
    /// the command would still not read standard input, or when the edit
    /// cannot be shown to change only those words.
    func repair(_ command: String) -> PipedInputRepair?
}
