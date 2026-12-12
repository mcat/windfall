// Shared vocabulary for every windfall module.
// Value types and protocols only: logic lives in the modules that conform.

import Foundation

// MARK: - Risk

/// How much damage a command can do. Ordered: safe < caution < destructive.
public enum RiskLevel: String, Codable, Sendable, CaseIterable, Comparable {
    /// Reads only. Listing, searching, inspecting, printing.
    case safe
    /// Changes state but is recoverable: creates files, installs packages,
    /// moves files, commits, changes settings that can be reverted.
    case caution
    /// Can lose data or is hard to undo: deletes, overwrites, force pushes,
    /// hard resets, privilege escalation, disk or partition tools, piping
    /// downloads into a shell.
    case destructive

    private var rank: Int {
        switch self {
        case .safe: 0
        case .caution: 1
        case .destructive: 2
        }
    }

    public static func < (lhs: RiskLevel, rhs: RiskLevel) -> Bool { lhs.rank < rhs.rank }
}

public struct RiskAssessment: Sendable, Hashable {
    public var level: RiskLevel
    /// Human-readable reasons, e.g. "git reset --hard discards uncommitted changes".
    public var reasons: [String]

    public init(level: RiskLevel, reasons: [String] = []) {
        self.level = level
        self.reasons = reasons
    }
}

public protocol RiskClassifying: Sendable {
    func assess(_ command: String) -> RiskAssessment
}

// MARK: - Validation

public struct ValidationIssue: Sendable, Hashable {
    public enum Severity: String, Sendable, Hashable { case error, warning }

    public var severity: Severity
    public var message: String
    /// A concrete correction the model can apply on retry, e.g. "use `du -d 1` on macOS".
    public var fixHint: String?

    public init(severity: Severity, message: String, fixHint: String? = nil) {
        self.severity = severity
        self.message = message
        self.fixHint = fixHint
    }
}

public protocol CommandValidating: Sendable {
    func validate(_ command: String) async -> [ValidationIssue]
    /// Checks `command` for a request made in `context`. Rules that need the
    /// context, such as `HarnessFeatures.stdinLint`, act only here; the
    /// default ignores the context and calls `validate(_:)`.
    func validate(_ command: String, context: ShellContext) async -> [ValidationIssue]
}

extension CommandValidating {
    public func validate(_ command: String, context: ShellContext) async -> [ValidationIssue] {
        await validate(command)
    }
}

// MARK: - Recipes

/// One known-good request/command pair. The bundled library and the user's
/// personal history share this shape.
public struct Recipe: Codable, Sendable, Hashable {
    public var request: String
    public var command: String
    public var tags: [String]
    public var risk: RiskLevel
    public var notes: String?
    /// Where the recipe came from, when the code that loaded it says so: the
    /// loader of personal history marks its recipes `.personal`, and the tldr
    /// import's are `.tldr`. The prompt reads it (with `untrustedInPrompt`,
    /// roadmap item 11, personal examples leave the instructions; tldr ones
    /// stay with the bundled), and the eval trace marks tldr examples. Nil
    /// reads as bundled. It is not part of the JSON, so recipe files and
    /// history lines encode and decode as before.
    public var origin: Origin? = nil

    /// The source of a recipe: the checked library, the user's own history, or
    /// the tldr import (roadmap item 18, checked when it was imported).
    public enum Origin: String, Sendable, Hashable {
        case bundled
        case personal
        case tldr
    }

    enum CodingKeys: String, CodingKey {
        case request, command, tags, risk, notes
    }

    public init(request: String, command: String, tags: [String] = [], risk: RiskLevel, notes: String? = nil, origin: Origin? = nil) {
        self.request = request
        self.command = command
        self.tags = tags
        self.risk = risk
        self.notes = notes
        self.origin = origin
    }
}

public struct ScoredRecipe: Sendable, Hashable {
    public var recipe: Recipe
    public var score: Double

    public init(recipe: Recipe, score: Double) {
        self.recipe = recipe
        self.score = score
    }
}

public protocol RecipeRetrieving: Sendable {
    /// Best matches for a natural-language request, highest score first.
    func top(_ k: Int, for request: String) -> [ScoredRecipe]
}

// MARK: - Context

/// What the agent knows about the user's terminal when a request arrives.
public struct ShellContext: Codable, Sendable, Hashable {
    public var cwd: String
    public var shell: String
    public var osVersion: String
    public var gitBranch: String?
    public var gitDirty: Bool?
    /// A few entries from the cwd listing, already truncated.
    public var dirListing: [String]
    public var lastCommand: String?
    public var lastExitStatus: Int32?
    /// Piped-in text (e.g. an error log), already truncated to head + tail.
    /// The Ctrl-G fix puts the failed command's output here too; see `stdinIsPiped`.
    public var stdinExcerpt: String?
    /// True when `stdinExcerpt` is input piped into windfall, which the
    /// approved command gets on its standard input. False when the excerpt is
    /// a failed command's output (the Ctrl-G fix) or text to explain. The
    /// piped-input switches (`HarnessFeatures.stdinInstruction` and the four
    /// after it) read it through `hasPipedInput`. It is not part of the JSON,
    /// so an encoded context, and the eval's hash of it, is as before.
    public var stdinIsPiped = false

    enum CodingKeys: String, CodingKey {
        case cwd, shell, osVersion, gitBranch, gitDirty, dirListing, lastCommand, lastExitStatus, stdinExcerpt
    }

    public init(
        cwd: String, shell: String, osVersion: String,
        gitBranch: String? = nil, gitDirty: Bool? = nil, dirListing: [String] = [],
        lastCommand: String? = nil, lastExitStatus: Int32? = nil, stdinExcerpt: String? = nil,
        stdinIsPiped: Bool = false
    ) {
        self.cwd = cwd
        self.shell = shell
        self.osVersion = osVersion
        self.gitBranch = gitBranch
        self.gitDirty = gitDirty
        self.dirListing = dirListing
        self.lastCommand = lastCommand
        self.lastExitStatus = lastExitStatus
        self.stdinExcerpt = stdinExcerpt
        self.stdinIsPiped = stdinIsPiped
    }

    /// True when the request has piped input: a non-empty excerpt that came
    /// from a pipe, not from a failed command's output.
    public var hasPipedInput: Bool { stdinIsPiped && !(stdinExcerpt ?? "").isEmpty }
}

// MARK: - Generation

public enum ProposalSource: Sendable, Hashable {
    case onDevice
    /// A Chat Completions provider, e.g. `fm serve` with the pcc model.
    case remote(provider: String, model: String)
    /// A recipe used as is, without a model call: an exact request match, or
    /// the rank-1 recipe after every model attempt failed lint (roadmap item 12).
    case recipe(reason: String)
}

/// The model session a proposal came from, kept so a retry can continue it
/// (`HarnessFeatures.sessionRetry`). Only the generator that made it reads
/// what it holds. Two handles are equal when they hold the same session.
public struct SessionHandle: Sendable, Hashable {
    public let object: any AnyObject & Sendable

    public init(_ object: any AnyObject & Sendable) {
        self.object = object
    }

    public static func == (a: SessionHandle, b: SessionHandle) -> Bool { a.object === b.object }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(object)) }
}

/// What one read-only dry run of a model-written command observed (roadmap
/// item 19). The streams are raw decoded text; prompt rendering applies
/// `TerminalText` and truncation.
public struct DryRunObservation: Sendable, Hashable {
    /// `0` to `255`, `signal N`, or `timed out`.
    public var exitStatus: String
    public var stdout: String
    public var stderr: String
    public var durationSeconds: Double
    /// True when the exit status is nonzero, a signal, or a timeout. An exit
    /// zero with stderr is not a failure here; it still starts the retry.
    public var failed: Bool

    public init(
        exitStatus: String, stdout: String = "", stderr: String = "",
        durationSeconds: Double = 0, failed: Bool? = nil
    ) {
        self.exitStatus = exitStatus
        self.stdout = stdout
        self.stderr = stderr
        self.durationSeconds = durationSeconds
        self.failed = failed ?? (exitStatus != "0")
    }

    /// The retry condition of the pre-registration: a nonzero exit or any stderr.
    public var indicatesFailure: Bool { failed || !stderr.isEmpty }
}

/// What one harness-selected read-only probe observed (roadmap item 27).
/// The streams are raw decoded text; prompt rendering applies
/// `TerminalText` and truncation. It is attached only to the first
/// on-device command-generation request and never to a retry or remote.
public struct ProbeObservation: Sendable, Hashable {
    /// The fixed allowlist row that ran, e.g. `listing`.
    public var probeID: String
    /// The fixed command that ran.
    public var command: String
    /// `0` to `255`, `signal N`, or `timed out`.
    public var exitStatus: String
    public var stdout: String
    public var stderr: String
    public var durationSeconds: Double
    /// True when the exit status is nonzero, a signal, or a timeout.
    public var failed: Bool

    public init(
        probeID: String, command: String, exitStatus: String,
        stdout: String = "", stderr: String = "", durationSeconds: Double = 0,
        failed: Bool? = nil
    ) {
        self.probeID = probeID
        self.command = command
        self.exitStatus = exitStatus
        self.stdout = stdout
        self.stderr = stderr
        self.durationSeconds = durationSeconds
        self.failed = failed ?? (exitStatus != "0")
    }
}

public struct Proposal: Sendable, Hashable {
    public var command: String
    public var explanation: String
    public var source: ProposalSource
    public var examplesUsed: [Recipe]
    /// The session the command came from, when the generator keeps it for a
    /// retry (`HarnessFeatures.sessionRetry`). Nil otherwise, and always with the switch off.
    public var session: SessionHandle?

    public init(command: String, explanation: String, source: ProposalSource, examplesUsed: [Recipe] = []) {
        self.command = command
        self.explanation = explanation
        self.source = source
        self.examplesUsed = examplesUsed
    }
}

public struct GenerationRequest: Sendable {
    public var request: String
    public var context: ShellContext
    public var examples: [Recipe]
    /// Problems found in the previous attempt, fed back on retry.
    public var feedback: [ValidationIssue]
    public var previousCommand: String?
    /// The session of the attempt a retry follows, which the retry continues
    /// (`HarnessFeatures.sessionRetry`). Nil otherwise, and always with the switch off.
    public var session: SessionHandle?
    /// The read-only dry-run observation attached to the one dry-run retry
    /// (`HarnessFeatures.dryRunFeedback`). Nil for every other request, and
    /// always for a remote or escalation request.
    public var dryRunObservation: DryRunObservation?
    /// The harness-selected read-only probe observation attached to the
    /// first on-device command-generation request (`HarnessFeatures.probeStep`).
    /// Nil for every retry and always for a remote or escalation request.
    public var probeObservation: ProbeObservation?

    public init(
        request: String, context: ShellContext, examples: [Recipe] = [],
        feedback: [ValidationIssue] = [], previousCommand: String? = nil,
        dryRunObservation: DryRunObservation? = nil,
        probeObservation: ProbeObservation? = nil
    ) {
        self.request = request
        self.context = context
        self.examples = examples
        self.feedback = feedback
        self.previousCommand = previousCommand
        self.dryRunObservation = dryRunObservation
        self.probeObservation = probeObservation
    }
}

public protocol CommandGenerating: Sendable {
    /// Short name shown to the user, e.g. "on-device" or "fm/pcc".
    var name: String { get }
    func propose(_ request: GenerationRequest) async throws -> Proposal
    /// Plain-language explanation of a command, or of an error given in `context.stdinExcerpt`.
    func explain(_ text: String, context: ShellContext) async throws -> String
}

// MARK: - Approval

/// How windfall was invoked. Policy can differ between them.
public enum InvocationMode: Sendable, Hashable {
    /// `wf "request"`: windfall shows the command and can run it itself.
    case direct
    /// The zsh widget: the command is placed in the prompt buffer, the shell runs it.
    case widget
}

public enum ApprovalDecision: Sendable, Hashable {
    /// Run without asking.
    case autoRun
    /// Ask with a single keypress: Enter runs, e edits, c copies, n cancels.
    case confirm
    /// Make the user type the word "yes" before running.
    case confirmTyped
    /// Show the command but never run it from windfall.
    case refuse
}
