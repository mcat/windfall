import Foundation
import WindfallApp
import WindfallKit
import WindfallRisk
import WindfallSandbox

/// Normal use's probe runner: the selected fixed command runs in the cwd the
/// context collector saw, under the read-only sandbox profile. The eval builds
/// its own fixture-backed runner instead; see `EvalProbeRunner`.
struct SandboxProbeRunner: ProbeRunning {
    var runner = SandboxRunner()

    func probe(_ probe: Probe, context: ShellContext) async -> ProbeObservation? {
        let cwd = URL(fileURLWithPath: context.cwd, isDirectory: true)
        guard SandboxRunner.isEligibleDryRunDirectory(cwd.path) else { return nil }
        return await ProbeSupport.run(probe, cwd: cwd, runner: runner)
    }
}

/// Builds the observation the agent records and renders, shared by normal use
/// and the eval.
enum ProbeSupport {
    /// Runs `probe` in a fresh sandbox workspace whose read-only root is `cwd`.
    static func run(_ probe: Probe, cwd: URL, runner: SandboxRunner) async -> ProbeObservation? {
        let workspace: SandboxWorkspace
        do {
            workspace = try SandboxWorkspace(cloning: nil, fixtureName: "project")
        } catch {
            return nil
        }
        defer { workspace.remove() }
        return await run(probe, cwd: cwd, in: workspace, runner: runner)
    }

    /// Runs `probe` in `workspace`, reading `cwd` only. A setup failure or a
    /// command outside the fixed allowlist gives nil; a command that runs and
    /// fails gives an observation.
    static func run(
        _ probe: Probe, cwd: URL, in workspace: SandboxWorkspace, runner: SandboxRunner
    ) async -> ProbeObservation? {
        guard DryRunAllowlist.allows(probe.command) else { return nil }
        if probe.requiresGit {
            guard DryRunSupport.repositoryAvailable(for: probe.command, in: cwd) else { return nil }
        }
        let result = await runner.runReadOnlyOnThread(probe.command, in: workspace, workingDirectory: cwd)
        guard result.runnerFailures.isEmpty else { return nil }
        return observation(from: result, probe: probe)
    }

    static func observation(from result: SandboxRunResult, probe: Probe) -> ProbeObservation {
        let dry = DryRunSupport.observation(from: result)
        return ProbeObservation(
            probeID: probe.id, command: probe.command, exitStatus: dry.exitStatus,
            stdout: dry.stdout, stderr: dry.stderr, durationSeconds: dry.durationSeconds,
            failed: dry.failed
        )
    }
}