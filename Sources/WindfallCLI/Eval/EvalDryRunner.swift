import Foundation
import WindfallApp
import WindfallKit
import WindfallRisk
import WindfallSandbox

/// The eval's read-only dry runner. `folder` is the case's fixture clone for
/// this run (the shared fixture, or its per-case copy with the case's files),
/// never the host cwd. Each dry run gets a fresh sandbox workspace.
struct EvalDryRunner: DryRunning {
    let folder: URL
    var runner = SandboxRunner()

    func dryRun(_ command: String, context: ShellContext) async -> DryRunObservation? {
        guard SandboxRunner.isEligibleDryRunDirectory(folder.path) else { return nil }
        guard DryRunSupport.repositoryAvailable(for: command, in: folder) else { return nil }
        return await DryRunSupport.run(command, cwd: folder, runner: runner)
    }
}