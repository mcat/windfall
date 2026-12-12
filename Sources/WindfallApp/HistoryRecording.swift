import WindfallKit

/// Receives commands the user approved that then exited 0, so they can be
/// retrieved as examples later. The recall module's store conforms to this.
public protocol HistoryRecording: Sendable {
    /// Store one approved, successful request/command pair.
    func record(request: String, command: String, risk: RiskLevel, context: ShellContext) throws
}
