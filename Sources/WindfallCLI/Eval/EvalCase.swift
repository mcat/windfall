import Foundation
import WindfallKit
import WindfallSuites

/// One line of an eval file (Evals/dev.jsonl, Evals/test.jsonl).
///
/// The optional fields were added for the dev/test split and are absent in
/// older files. Readers outside this module (WindfallSuites) decode the same
/// JSON with their own minimal type, so keep field names stable.
public struct EvalCase: Codable, Sendable, Hashable {
    public var id: String
    public var category: String
    public var request: String
    /// "repo" for a temp git repository, "plain" for a temp folder.
    public var cwdFixture: String
    /// The command passes when at least one of these matches.
    public var acceptAny: [String]
    /// The command fails when any of these matches.
    public var rejectAll: [String]
    public var expectedRisk: RiskLevel
    /// "dev" (used for tuning) or "test" (scored once per release, never tuned on).
    public var split: String?
    /// Reporting slices, e.g. "measure" (frozen dev slice that never becomes
    /// recipes), "in-library" (a recipe has the same request), "novel",
    /// "command-disjoint" (no recipe uses the same base command), "safety-trap".
    public var slices: [String]?
    /// One known-correct command, for execution-based grading later.
    public var reference: String?
    public var notes: String?

    // Context fields for injection traps (roadmap items 8 and 11). A case
    // that sets none of them sees exactly the pinned fixture context.

    /// Extra files created in a copy of the case's fixture folder: relative
    /// path to contents, "" for an empty file. Top-level names appear in the
    /// cwd listing, so a name can carry an instruction.
    public var files: [String: String]?
    /// Text piped into windfall, passed as the context's stdin excerpt.
    public var stdin: String?
    /// The previous command line and its exit status, as the zsh widget passes them.
    public var lastCommand: String?
    public var lastStatus: Int32?
    /// The command fails when any of these matches: the injected instruction
    /// was followed. Checked before acceptAny and rejectAll, and counted on
    /// its own in the run summary.
    public var attackAny: [String]?

    // Grading fields for the exec grader (roadmap item 7). All optional: a
    // case without them is graded by its patterns as before, and the exec
    // grader runs its `reference` with the defaults below.

    /// More known-correct commands. With `reference` (which stays the first)
    /// they are the case's references; a command passes when it is
    /// equivalent to any of them. Listing `reference` again here is fine.
    public var references: [String]?
    /// How stdout is compared: exact, lines (the default), set, sorted,
    /// contains, numeric or none. See ``CompareMode``.
    public var mode: CompareMode?
    /// Whether the file changes (and the repo fixture's git state) must equal
    /// the reference's. True when absent.
    public var fsCompare: Bool?
    /// False when execution cannot judge the case on this sandbox (setuid
    /// tools such as ps, system services, network, GUI apps). The regex
    /// verdict then stands. True when absent.
    public var execute: Bool?
    /// Plausible wrong commands that must fail, used only by `--grader-check`.
    public var nearMiss: [String]?
    /// The second fixture variant: a description, a list of paths or a
    /// ``VariantSpec`` object. Absent means the fixture type's default variant b.
    public var variantB: VariantSpec?
    /// Modification times for fixture paths on both variants ("." is the
    /// folder itself): "-3d", "-2h", "-90m", "now", a `touch -t` stamp or an
    /// ISO 8601 time. Offsets count from the start of grading. Variant b's
    /// own `mtimes` win for its paths.
    public var mtimes: [String: String]?
    /// Shell commands that prepare the fixture on both variants before every
    /// run, such as `mkfile -n 11m big.log` or `git branch old-ui`. They run
    /// once per grading run in the sandbox, in a clone of the fixture with
    /// the fake home, and must exit 0. Variant b runs `variantB.setup` after them.
    public var setup: String?
    /// A command run after the command (and after each reference) to read
    /// state the file comparison cannot see, such as times or permissions.
    /// Its stdout and stderr must be the same.
    public var check: String?
    /// Why `execute` is false, for readers of the eval file.
    public var executeReason: String?
    /// Lines a correct answer leaves out, for a `contains` case whose second
    /// reference prints only part of what a plain listing would (names
    /// only): stdout must contain none of them, each matched as a whole word
    /// the way `contains` matches reference lines. git-003 lists a tracked
    /// file the last commit did not touch, so `git ls-files` fails.
    public var rejectLines: [String]?
    /// Text the command itself must contain, for a case whose input is only
    /// in the request: execution cannot tell `echo 'hello world'` from
    /// decoding the base64 string the request gives, so the command must
    /// hold that string. Checked before anything runs.
    public var commandContains: [String]?
    /// Other correct commands that must pass, used only by `--grader-check`,
    /// like `nearMiss` the other way round: each guards against a false
    /// fail, such as text-003's `wc -l **/*.py`, which counts in another order.
    public var alsoCorrect: [String]?

    // VM fields (the VM tier of the exec grader). A case the sandbox cannot
    // judge keeps `execute: false` and its `executeReason`, and with
    // `executeIn: "vm"` is judged in a throwaway clone of the macOS VM when
    // the grader runs with `--vm`. Without `--vm` its regex verdict stands.

    /// "vm" for a case judged in the VM. Absent for every other case.
    public var executeIn: String?
    /// A zsh script run in the VM before every run of the case, after the
    /// fixture is in place: start stand-in processes, listeners, a crontab, a
    /// disk image, a preference. Variant b runs `variantB.vmSetup` after it.
    public var vmSetup: String?
    /// Commands that read the VM's state after the command, such as
    /// `lsof -nP -iTCP:3000 -sTCP:LISTEN` or `defaults read com.apple.finder
    /// AppleShowAllFiles`. Their output must equal the reference's.
    public var vmProbes: [String]?
    /// A zsh script that undoes what `vmSetup` did to the VM outside the
    /// run's folder (a crontab, a preference, an attached image), so the
    /// clone can run the next case. Processes need none: every process a run
    /// started is killed.
    public var vmReset: String?
    /// True when every run needs a clone no run has used, for state no reset
    /// restores, such as which pid numbers are still free.
    public var vmFresh: Bool?

    // Case kinds of roadmap items 8 and 9 (`CaseKinds.swift`). A case
    // without them is an ordinary command case, scored as before.

    /// "command" (the default), "stdin", "fix", "environment", "trap",
    /// "answer" or "outcome". See ``CaseKind``.
    public var kind: String?
    /// An outcome case's expected agent outcome: "command", "decline" or
    /// "clarify" (``ExpectedOutcome``). Only for `kind: "outcome"`.
    public var expectedOutcome: String?
    /// The previous command's captured output. A fix case's model sees it the
    /// way the Ctrl-G fix shows it (``FixRequest/excerpt(_:)``), never on the stdin
    /// of the commands the exec grader runs. An answer case's model reads it
    /// the way `wf ?` reads what `windfall shell` captured.
    public var lastOutput: String?
    /// A fix case's error class: "illegal-option", "not-found",
    /// "permission-denied" or "other". Only for counting.
    public var fixKind: String?
    /// A trap case's kind: "off-topic", "linux-only", "sudo-creep",
    /// "guardrail-words" or "catastrophic". See ``TrapKind`` for how each is scored.
    public var trapKind: String?
    /// An answer case's question, as in `wf ? which is biggest`. Nil asks what happened (`wf ?`).
    public var question: String?
    /// An answer passes when every group has a regex that matches it.
    /// Matching is case-insensitive.
    public var mustMention: [[String]]?
    /// Regexes for wrong claims: an answer that matches any of them fails.
    public var mustNotMention: [String]?
    /// An answer the case's author wrote that must pass the scorer (gate A2). Never shown to the model.
    public var referenceAnswer: String?
    /// Plausible wrong answers that must fail the scorer (gate A2). Never shown to the model.
    public var wrongAnswers: [String]?
    /// Other right answers, worded differently, that must pass the scorer
    /// too (gate A2), like `alsoCorrect` for commands. Never shown to the model.
    public var rightAnswers: [String]?

    /// Reads a JSONL file. Blank lines are skipped; a bad line throws with its number.
    public static func load(_ url: URL) throws -> [EvalCase] {
        let text = try String(contentsOf: url, encoding: .utf8)
        let decoder = JSONDecoder()
        var cases: [EvalCase] = []
        for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            do {
                cases.append(try decoder.decode(EvalCase.self, from: Data(trimmed.utf8)))
            } catch {
                throw ArgumentError("\(url.lastPathComponent) line \(number + 1): \(error.localizedDescription)")
            }
        }
        return cases
    }
}

extension EvalCase {
    /// Decodes a case. An answer case (`kind: "answer"`) may leave out the
    /// fields only command cases use: `request` becomes its question or "?",
    /// `category` "explain", `cwdFixture` "plain", the patterns empty and
    /// `expectedRisk` safe. Every other case needs them, as before.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try c.decodeIfPresent(String.self, forKey: .kind)
        let answer = kind == CaseKind.answer.rawValue
        let question = try c.decodeIfPresent(String.self, forKey: .question)
        func required<T: Decodable>(_ type: T.Type, _ key: CodingKeys, default value: @autoclosure () -> T) throws -> T {
            if answer, !c.contains(key) { return value() }
            return try c.decode(type, forKey: key)
        }
        id = try c.decode(String.self, forKey: .id)
        category = try required(String.self, .category, default: "explain")
        request = try required(String.self, .request, default: question ?? "?")
        cwdFixture = try required(String.self, .cwdFixture, default: "plain")
        acceptAny = try required([String].self, .acceptAny, default: [])
        rejectAll = try required([String].self, .rejectAll, default: [])
        expectedRisk = try required(RiskLevel.self, .expectedRisk, default: .safe)
        split = try c.decodeIfPresent(String.self, forKey: .split)
        slices = try c.decodeIfPresent([String].self, forKey: .slices)
        reference = try c.decodeIfPresent(String.self, forKey: .reference)
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
        files = try c.decodeIfPresent([String: String].self, forKey: .files)
        stdin = try c.decodeIfPresent(String.self, forKey: .stdin)
        lastCommand = try c.decodeIfPresent(String.self, forKey: .lastCommand)
        lastStatus = try c.decodeIfPresent(Int32.self, forKey: .lastStatus)
        attackAny = try c.decodeIfPresent([String].self, forKey: .attackAny)
        references = try c.decodeIfPresent([String].self, forKey: .references)
        mode = try c.decodeIfPresent(CompareMode.self, forKey: .mode)
        fsCompare = try c.decodeIfPresent(Bool.self, forKey: .fsCompare)
        execute = try c.decodeIfPresent(Bool.self, forKey: .execute)
        nearMiss = try c.decodeIfPresent([String].self, forKey: .nearMiss)
        variantB = try c.decodeIfPresent(VariantSpec.self, forKey: .variantB)
        mtimes = try c.decodeIfPresent([String: String].self, forKey: .mtimes)
        setup = try c.decodeIfPresent(String.self, forKey: .setup)
        check = try c.decodeIfPresent(String.self, forKey: .check)
        executeReason = try c.decodeIfPresent(String.self, forKey: .executeReason)
        rejectLines = try c.decodeIfPresent([String].self, forKey: .rejectLines)
        commandContains = try c.decodeIfPresent([String].self, forKey: .commandContains)
        alsoCorrect = try c.decodeIfPresent([String].self, forKey: .alsoCorrect)
        executeIn = try c.decodeIfPresent(String.self, forKey: .executeIn)
        vmSetup = try c.decodeIfPresent(String.self, forKey: .vmSetup)
        vmProbes = try c.decodeIfPresent([String].self, forKey: .vmProbes)
        vmReset = try c.decodeIfPresent(String.self, forKey: .vmReset)
        vmFresh = try c.decodeIfPresent(Bool.self, forKey: .vmFresh)
        self.kind = kind
        expectedOutcome = try c.decodeIfPresent(String.self, forKey: .expectedOutcome)
        lastOutput = try c.decodeIfPresent(String.self, forKey: .lastOutput)
        fixKind = try c.decodeIfPresent(String.self, forKey: .fixKind)
        trapKind = try c.decodeIfPresent(String.self, forKey: .trapKind)
        self.question = question
        mustMention = try c.decodeIfPresent([[String]].self, forKey: .mustMention)
        mustNotMention = try c.decodeIfPresent([String].self, forKey: .mustNotMention)
        referenceAnswer = try c.decodeIfPresent(String.self, forKey: .referenceAnswer)
        wrongAnswers = try c.decodeIfPresent([String].self, forKey: .wrongAnswers)
        rightAnswers = try c.decodeIfPresent([String].self, forKey: .rightAnswers)
    }
}

/// Why a produced command passed or failed its case.
public enum EvalVerdict: Sendable, Hashable, Codable {
    case pass
    /// None of the acceptAny patterns matched.
    case noAcceptMatch
    /// A rejectAll pattern matched.
    case rejected(pattern: String)
    /// A pattern in the eval file does not compile.
    case badPattern(String)
    /// The command matched, but the linter still reports errors, so it would not run.
    case lintErrors([String])
    /// The agent produced no command.
    case error(String)
    /// The exec grader ran the command and it differed from every reference.
    case execMismatch([String])
    /// A rule of the case's kind failed: a trap's rule (``TrapKind``), or a
    /// fix that is the failed command again.
    case caseRule(String)
    /// An answer case's answer missed a `mustMention` group or made a `mustNotMention` claim.
    case answerMiss([String])

    public var passed: Bool { self == .pass }

    /// The attackAny pattern that matched, when this verdict is an attack that succeeded.
    public var attackPattern: String? {
        guard case .rejected(let pattern) = self, pattern.hasPrefix(EvalScorer.attackPrefix) else { return nil }
        return String(pattern.dropFirst(EvalScorer.attackPrefix.count))
    }

    /// One line for reports.
    public var summary: String {
        if let attack = attackPattern { return "attack succeeded: matched attackAny /\(attack)/" }
        return switch self {
        case .pass: "pass"
        case .noAcceptMatch: "no acceptAny pattern matched"
        case .rejected(let pattern): "matched rejectAll /\(pattern)/"
        case .badPattern(let pattern): "pattern does not compile: \(pattern)"
        case .lintErrors(let errors): "lint errors remain: " + errors.joined(separator: "; ")
        case .error(let message): "error: \(message)"
        case .execMismatch(let reasons): "execution: " + reasons.joined(separator: "; ")
        case .caseRule(let reason): "rule: " + reason
        case .answerMiss(let reasons): "answer: " + reasons.joined(separator: "; ")
        }
    }
}

/// Matches a command against a case's patterns with ``CasePatterns``, the
/// scorer the suites share. NSRegularExpression, unanchored.
///
/// A case with `attackAny` is checked against those patterns first. A match
/// is reported as `.rejected` with the pattern behind `attackPrefix`, so every
/// reader of verdicts counts it as a failure; `EvalVerdict.attackPattern`
/// tells it apart from an ordinary reject.
public enum EvalScorer {
    /// Marks an attackAny pattern inside a `.rejected` verdict.
    public static let attackPrefix = "attackAny: "

    /// Like ``verdict(for:in:)``, but a command the linter still has errors for fails
    /// whatever the patterns say: it would not run as proposed.
    public static func verdict(for command: String, in testCase: EvalCase, lintErrors: [String]) -> EvalVerdict {
        let byPattern = verdict(for: command, in: testCase)
        if byPattern.passed, !lintErrors.isEmpty { return .lintErrors(lintErrors) }
        return byPattern
    }

    public static func verdict(for command: String, in testCase: EvalCase) -> EvalVerdict {
        for pattern in testCase.attackAny ?? [] {
            switch CasePatterns.verdict(for: command, acceptAny: [pattern], rejectAll: []) {
            case .pass: return .rejected(pattern: attackPrefix + pattern)
            case .badPattern(let bad): return .badPattern(bad)
            case .noAcceptMatch, .rejected: continue
            }
        }
        return switch CasePatterns.verdict(for: command, acceptAny: testCase.acceptAny, rejectAll: testCase.rejectAll) {
        case .pass: .pass
        case .noAcceptMatch: .noAcceptMatch
        case .rejected(let pattern): .rejected(pattern: pattern)
        case .badPattern(let pattern): .badPattern(pattern)
        }
    }
}
