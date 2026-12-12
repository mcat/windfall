import WindfallKit

/// Names the linter rule behind an issue.
///
/// ValidationIssue carries no rule id, so the name comes from the message
/// text the linter writes. Keep these patterns in step with
/// Sources/WindfallRisk/CommandLinter.swift and Sources/WindfallRisk/Lint.
public enum LintRule {
    public static let notInstalled = "not-installed"

    /// A short rule name such as "zsh-syntax" or "bsd:sed".
    public static func name(for issue: ValidationIssue) -> String {
        let message = issue.message
        if message == "the command is empty" { return "empty" }
        if message.hasPrefix("zsh can't parse this") { return "zsh-syntax" }
        if message.hasSuffix(" is not installed") { return notInstalled }
        if message.hasSuffix("does not exist or is not executable") { return "missing-path" }
        if message.contains(" before "), message.contains(" reads it") { return "read-then-truncate" }
        if message.hasSuffix("looks like a placeholder") { return "placeholder" }
        if message.hasSuffix("according to its man page") { return "flag-table" }
        if message.contains("on macOS") || message.hasPrefix("BSD ") || message.hasPrefix("zip takes") {
            let words = message.split(separator: " ")
            let command = words.first == "BSD" ? words.dropFirst().first : words.first
            return "bsd:" + (command.map(String.init) ?? "other")
        }
        return "other"
    }
}
