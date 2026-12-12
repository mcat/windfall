import Foundation
import WindfallKit
import WindfallRisk

/// Runs one allowlisted, classifier-safe command in a read-only sandbox
/// before approval (roadmap item 19).
///
/// Returns nil when the run cannot start: an ineligible cwd, a missing
/// `cwd/.git` for git, or a runner setup failure. A command that runs and
/// fails is an observation with a nonzero `exitStatus`, not nil.
public protocol DryRunning: Sendable {
    func dryRun(_ command: String, context: ShellContext) async -> DryRunObservation?
}

/// The conditions the agent checks before it asks its `DryRunning`. The
/// allowlist is the parser in WindfallRisk; the caller supplies the command
/// only, and the runner checks the cwd and repository.
public enum DryRunEligibility {
    public static func allows(_ command: String) -> Bool {
        DryRunAllowlist.allows(command)
    }

    public static func requiresGitRepository(_ command: String) -> Bool {
        DryRunAllowlist.requiresGitRepository(command)
    }
}