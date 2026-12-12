import WindfallKit

/// Decides how much confirmation a proposed command needs before it runs.
public enum ApprovalPolicy {
    /// The approval rule for a command with the given risk, in the given invocation mode.
    public static func decide(_ risk: RiskAssessment, mode: InvocationMode) -> ApprovalDecision {
        _ = mode
        switch risk.level {
        case .safe, .caution: return .confirm
        case .destructive: return .confirmTyped
        }
    }
}
