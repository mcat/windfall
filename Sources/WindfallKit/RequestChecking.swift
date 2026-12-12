import Foundation

/// Checks a proposed command against the request that asked for it, for
/// problems no command-only linter can see: a dropped detail ("biggest 10"
/// with no count), or a command that cannot do what the request names
/// (roadmap item 17: `requestRules` and `slotCoverage`).
///
/// Lives in WindfallKit so the agent loop (WindfallApp) can take an
/// implementation from WindfallRisk without depending on it.
public protocol RequestChecking: Sendable {
    /// Issues to add to the linter's for this command. Errors feed the retry
    /// like lint errors; warnings are shown but do not retry.
    func check(request: String, command: String) -> [ValidationIssue]
}
