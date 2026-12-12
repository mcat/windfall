import WindfallKit

/// Deterministic risk classifier for shell commands. It never calls a model.
///
/// The command is parsed into pipelines, lists, subshells and substitutions;
/// wrappers such as `sudo`, `env` and `xargs` are unwrapped; `sh -c` strings,
/// `eval` arguments and `find -exec` targets are checked recursively. The
/// overall level is the highest level of any part. Commands not on the
/// read-only allowlist are never `safe`.
public struct RiskClassifier: RiskClassifying {
    public init() {}

    /// Classifies `command` and explains why.
    public func assess(_ command: String) -> RiskAssessment {
        var context = RiskContext()
        context.classifyScript(command, depth: 0)
        return context.assessment
    }
}
