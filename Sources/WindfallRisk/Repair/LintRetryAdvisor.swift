import Foundation
import WindfallKit

/// Tells the agent's retry loop which lint warnings are worth a retry, and adds
/// a general hint to an unknown command that has none (roadmap item 14,
/// broadRetry). It reads the messages `CommandLinter` writes, the way the lint
/// suite's `LintRule` does; LintRetryAdvisorTests runs the real linter so a
/// changed message fails a test instead of silently turning a rule off.
public struct LintRetryAdvisor: RetryAdvising {
    public init() {}

    /// The end of `PlaceholderRules`' message: "<file> looks like a placeholder".
    static let placeholderSuffix = " looks like a placeholder"
    /// The end of the linter's message for a command path that does not resolve.
    static let missingPathSuffix = " does not exist or is not executable"
    /// The end of the linter's message for a command name not on PATH.
    static let notInstalledSuffix = " is not installed"

    /// Retryable warnings:
    /// - a placeholder the request does not contain. "check if api.example.com
    ///   resolves" is answered with example.com on purpose, so that one is not;
    /// - a relative command path that does not exist or is not executable, such
    ///   as `./scripts/setup.sh` when the script is not executable. An absolute
    ///   path names a tool the user may simply not have, so it is not.
    public func isRetryableWarning(_ issue: ValidationIssue, request: String) -> Bool {
        guard issue.severity == .warning else { return false }
        if let placeholder = Self.subject(of: issue.message, suffix: Self.placeholderSuffix) {
            return !request.lowercased().contains(placeholder.lowercased())
        }
        if let path = Self.subject(of: issue.message, suffix: Self.missingPathSuffix) {
            return !path.hasPrefix("/")
        }
        return false
    }

    /// An unknown command with no install hint gets `InstallHints.generalHint`.
    /// Every other issue comes back unchanged.
    public func remediated(_ issue: ValidationIssue) -> ValidationIssue {
        guard issue.severity == .error, issue.fixHint == nil,
              let name = Self.subject(of: issue.message, suffix: Self.notInstalledSuffix),
              !name.contains(" ") else { return issue }
        var out = issue
        out.fixHint = InstallHints.generalHint(for: name)
        return out
    }

    /// The text before `suffix`, or nil when the message does not end with it or nothing precedes it.
    static func subject(of message: String, suffix: String) -> String? {
        guard message.hasSuffix(suffix), message.count > suffix.count else { return nil }
        return String(message.dropLast(suffix.count))
    }
}
