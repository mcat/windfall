import Foundation
import WindfallKit

/// Aliases and functions of the user's shell, which `wf` and the Ctrl-G
/// widget pass in `WINDFALL_SHELL_NAMES` (space-separated).
///
/// Commands from those two paths run in that shell, where such a name works
/// even though it is not on PATH. The linter only knows PATH, so its "is not
/// installed" error for these names is dropped. The risk classifier still
/// rates the command: an unknown word is never read-only.
struct ShellNamesValidator: CommandValidating {
    static let environmentKey = "WINDFALL_SHELL_NAMES"

    let inner: any CommandValidating
    let names: Set<String>

    /// `inner` as is when the environment names nothing, else wrapped.
    static func wrap(_ inner: any CommandValidating, environment: [String: String] = ProcessInfo.processInfo.environment) -> any CommandValidating {
        let names = Set((environment[environmentKey] ?? "").split(separator: " ").map(String.init))
        return names.isEmpty ? inner : ShellNamesValidator(inner: inner, names: names)
    }

    func validate(_ command: String) async -> [ValidationIssue] {
        await inner.validate(command).filter { !isKnownName($0) }
    }

    func validate(_ command: String, context: ShellContext) async -> [ValidationIssue] {
        await inner.validate(command, context: context).filter { !isKnownName($0) }
    }

    /// True for the linter's "<name> is not installed" error about a name the shell has.
    func isKnownName(_ issue: ValidationIssue) -> Bool {
        let suffix = " is not installed"
        guard issue.severity == .error, issue.message.hasSuffix(suffix) else { return false }
        return names.contains(String(issue.message.dropLast(suffix.count)))
    }
}
