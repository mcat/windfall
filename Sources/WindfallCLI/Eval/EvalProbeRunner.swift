import Foundation
import WindfallApp
import WindfallKit
import WindfallRisk
import WindfallSandbox

/// The eval's probe runner. `fixtures` builds the case's fixture with its
/// `setup` applied (the same template the exec grader uses), then the probe
/// runs in a fresh clone of that fixture, never in the host cwd and never in
/// the template itself.
struct EvalProbeRunner: ProbeRunning {
    let fixtures: GradingFixtures
    let testCase: EvalCase
    var runner = SandboxRunner()

    func probe(_ probe: Probe, context: ShellContext) async -> ProbeObservation? {
        guard let kind = SandboxFixtures.Kind(rawValue: testCase.cwdFixture) else { return nil }
        guard let template = try? await fixtures.template(for: testCase, variant: .a) else { return nil }
        let workspace: SandboxWorkspace
        do {
            workspace = try SandboxWorkspace(cloning: template, fixtureName: kind.folderName)
        } catch {
            return nil
        }
        defer { workspace.remove() }
        guard SandboxRunner.isEligibleDryRunDirectory(workspace.fixture.path) else { return nil }
        return await ProbeSupport.run(probe, cwd: workspace.fixture, in: workspace, runner: runner)
    }
}