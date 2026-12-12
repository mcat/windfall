import Foundation

/// The exec grader's judgement of one command, stored with its result.
public struct ExecGrade: Codable, Sendable, Hashable {
    public enum Outcome: String, Codable, Sendable {
        /// Matched a reference on both fixture variants.
        case pass
        /// Ran, and differed from every reference on at least one variant.
        case fail
        /// Not judged by execution; the regex verdict stands.
        case skipped
        /// Could not be judged: a bad case field, or a run the runner could not finish cleanly.
        case error
    }

    /// Why a command was not judged, for counting.
    public enum Category: String, Codable, Sendable {
        case executeFalse = "execute-false"
        case noReference = "no-reference"
        case noCommand = "no-command"
        case referenceOutside = "reference-outside"
        case commandOutside = "command-outside"
        case caseError = "case-error"
        case runnerError = "runner-error"
        /// A VM case graded without `--vm`.
        case vmOnly = "vm-only"
        /// A command the VM cannot judge (``VMReachScreen``).
        case vmUnsupported = "vm-unsupported"
    }

    /// One fixture variant.
    public struct Variant: Codable, Sendable, Hashable {
        public var variant: String
        public var passed: Bool
        /// The reference it matched, counting from 1; nil when none.
        public var matched: Int?
        public var status: Int32
        public var timedOut: Bool?
        /// How it differed from the closest reference.
        public var reasons: [String]
    }

    public var outcome: Outcome
    /// Failure reasons prefixed with their variant, or why the command was not judged.
    public var reasons: [String]
    /// Set when the outcome is skipped or error.
    public var category: Category?
    public var variants: [Variant]?
    /// The stdout comparison used.
    public var mode: String?
    /// Sandbox time for the command itself, both variants.
    public var seconds: Double?
    /// "vm" when the command ran in the macOS VM; nil for the sandbox.
    public var tier: String?
    /// ``EvalCase/gradingSHA256`` of the case as graded, so a later regrade
    /// or comparison can tell that its references, mode or fixtures changed.
    public var gradingSHA256: String?

    public var passed: Bool { outcome == .pass }
    /// True when execution decided the case.
    public var judged: Bool { outcome == .pass || outcome == .fail }

    static func skipped(_ category: Category, _ reason: String) -> ExecGrade {
        ExecGrade(outcome: .skipped, reasons: [reason], category: category)
    }

    static func error(_ category: Category, _ reasons: [String]) -> ExecGrade {
        ExecGrade(outcome: .error, reasons: reasons, category: category)
    }

    /// One line for reports.
    public var summary: String {
        switch outcome {
        case .pass: "pass"
        case .fail: reasons.joined(separator: "; ")
        case .skipped: "not run: " + reasons.joined(separator: "; ")
        case .error: "error: " + reasons.joined(separator: "; ")
        }
    }
}

/// Which grader decides `verdict` in a run.
public enum GraderChoice: String, Codable, Sendable, CaseIterable {
    /// The regex patterns only, as before.
    case regex
    /// Execution decides whenever it can judge the case; otherwise the regex verdict stands.
    case exec
    /// Both run; the regex verdict stays the verdict, so pass rates compare with
    /// older runs, and the report lists every case where the two disagree.
    case both
}
