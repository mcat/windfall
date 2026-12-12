import Foundation
import WindfallApp
import WindfallKit
import WindfallRisk
import WindfallSandbox

/// Normal use's read-only dry runner: the command runs in the cwd the context
/// collector saw, under the read-only sandbox profile. The eval builds its own
/// fixture-backed runner instead; see `EvalDryRunner`.
struct SandboxDryRunner: DryRunning {
    var runner = SandboxRunner()

    func dryRun(_ command: String, context: ShellContext) async -> DryRunObservation? {
        let cwd = URL(fileURLWithPath: context.cwd, isDirectory: true)
        guard SandboxRunner.isEligibleDryRunDirectory(cwd.path) else { return nil }
        guard DryRunSupport.repositoryAvailable(for: command, in: cwd) else { return nil }
        return await DryRunSupport.run(command, cwd: cwd, runner: runner)
    }
}

/// Builds the observation the agent records and renders, shared by normal use
/// and the eval.
enum DryRunSupport {
    /// The pre-registration requires `cwd/.git` for git commands, so a
    /// repository read cannot reach a parent repository.
    static func repositoryAvailable(for command: String, in cwd: URL) -> Bool {
        guard DryRunAllowlist.requiresGitRepository(command) else { return true }
        let git = cwd.appending(path: ".git").path
        return FileManager.default.fileExists(atPath: git)
    }

    /// Runs once and turns a runner setup failure into nil. The command's own
    /// nonzero status is an observation, not a setup failure.
    static func run(_ command: String, cwd: URL, runner: SandboxRunner) async -> DryRunObservation? {
        let workspace: SandboxWorkspace
        do {
            workspace = try SandboxWorkspace(cloning: nil, fixtureName: "project")
        } catch {
            return nil
        }
        defer { workspace.remove() }
        let result = await runner.runReadOnlyOnThread(command, in: workspace, workingDirectory: cwd)
        guard result.runnerFailures.isEmpty else { return nil }
        return observation(from: result)
    }

    static func observation(from result: SandboxRunResult) -> DryRunObservation {
        let exitStatus: String
        let failed: Bool
        if result.timedOut {
            exitStatus = "timed out"
            failed = true
        } else if let signal = result.signal {
            exitStatus = "signal \(signal)"
            failed = true
        } else if let code = result.exitCode {
            exitStatus = "\(code)"
            failed = code != 0
        } else {
            exitStatus = "\(result.status)"
            failed = result.status != 0
        }
        return DryRunObservation(
            exitStatus: exitStatus,
            stdout: result.stdout.text,
            stderr: result.stderr.text,
            durationSeconds: result.durationSeconds,
            failed: failed
        )
    }
}