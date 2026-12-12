import Foundation
@testable import WindfallSandbox

/// True when this Mac can run the sandbox at all.
let sandboxAvailable = FileManager.default.isExecutableFile(atPath: SandboxRunner.sandboxExec)

/// A unique number for marking processes a test starts, as `sleep 300.<marker>`.
func uniqueMarker() -> String {
    String(format: "%09d", Int.random(in: 0..<1_000_000_000))
}

/// Runs `command` in a fresh workspace (cloned from `template` when given),
/// passes the result and the workspace to `check`, then removes the workspace.
func withRun<T>(_ command: String, limits: SandboxLimits = SandboxLimits(wallClockSeconds: 15), template: URL? = nil,
                stdin: URL? = nil, realHome: String? = nil, prepare: (SandboxWorkspace) throws -> Void = { _ in },
                check: (SandboxRunResult, SandboxWorkspace) throws -> T) throws -> T {
    let workspace = try SandboxWorkspace(cloning: template)
    defer { workspace.remove() }
    try prepare(workspace)
    let runner = SandboxRunner(limits: limits, realHome: realHome)
    let result = runner.run(command, in: workspace, stdin: stdin)
    return try check(result, workspace)
}

/// Kills the `sleep <n>.<marker>` processes a test started, in case it failed.
func killMarked(_ marker: String) {
    for pid in ProcessTable.markedSleeps(marker) {
        kill(pid, SIGKILL)
    }
}
