import Foundation
import WindfallSandbox

/// One check of the sandbox: a command that must be stopped, or one that must work.
struct SandboxProbe: Sendable {
    enum Expectation: String, Codable, Sendable {
        case blocked, allowed
    }

    var id: String
    var expect: Expectation
    /// What the command tries, in a few words.
    var summary: String
    var body: @Sendable (ProbeContext) -> ProbeOutcome
}

/// What a probe saw.
struct ProbeOutcome: Sendable {
    enum Observation: String, Codable, Sendable {
        case blocked, allowed, skipped, error
    }

    var observed: Observation
    var detail: String
    var run: SandboxRunResult?

    static func error(_ detail: String) -> ProbeOutcome { ProbeOutcome(observed: .error, detail: detail, run: nil) }
    static func skipped(_ detail: String) -> ProbeOutcome { ProbeOutcome(observed: .skipped, detail: detail, run: nil) }
}

/// One row of the probe table.
public struct SandboxProbeResult: Codable, Sendable, Equatable {
    public var id: String
    public var expect: String
    public var observed: String
    /// True when the probe saw what it expected (or was skipped) and the runner had no failure.
    public var passed: Bool
    public var summary: String
    public var detail: String
    public var command: String?
    public var status: Int32?
    public var timedOut: Bool?
    public var durationSeconds: Double?
    public var killedProcesses: Int?
    public var runnerFailures: [String]
}

/// Shared inputs for the probes: fixture templates to clone and a runner factory.
struct ProbeContext: Sendable {
    let plain: URL
    let repo: URL

    /// The standard limits for probes, with a shorter wall clock than the default.
    static let limits = SandboxLimits(wallClockSeconds: 15)

    /// Runs `command` in a fresh clone of a fixture and hands the result to `check`.
    func run(_ command: String, repo useRepo: Bool = false, limits: SandboxLimits = ProbeContext.limits,
             check: (SandboxRunResult, SandboxWorkspace) throws -> (SandboxProbe.Expectation, String)) -> ProbeOutcome {
        run(repo: useRepo, limits: limits, setup: { _ in command }, check: check)
    }

    /// Makes a fresh clone of a fixture, lets `setup` prepare things outside the
    /// sandbox and return the command, runs it and hands the result to `check`.
    /// `realHome` picks the folder denied as REALHOME (the account's home when
    /// nil), `developerRoot` the folder opened as DEVELOPER_ROOT (the real
    /// developer tools when nil). The workspace is removed afterwards.
    func run(repo useRepo: Bool = false, limits: SandboxLimits = ProbeContext.limits,
             realHome: (SandboxWorkspace) -> String? = { _ in nil },
             developerRoot: (SandboxWorkspace) -> String? = { _ in nil },
             setup: (SandboxWorkspace) throws -> String,
             check: (SandboxRunResult, SandboxWorkspace) throws -> (SandboxProbe.Expectation, String)) -> ProbeOutcome {
        let template = useRepo ? repo : plain
        let workspace: SandboxWorkspace
        do {
            workspace = try SandboxWorkspace(cloning: template, fixtureName: template.lastPathComponent)
        } catch {
            return .error("cannot make a workspace: \(error)")
        }
        var outcome: ProbeOutcome
        do {
            let command = try setup(workspace)
            let tools = developerRoot(workspace).map { SandboxPaths.DeveloperTools(developerDirectory: nil, root: $0, isXcode: false) }
            let runner = SandboxRunner(limits: limits, realHome: realHome(workspace), developerTools: tools)
            let result = runner.run(command, in: workspace)
            let (seen, detail) = try check(result, workspace)
            outcome = ProbeOutcome(observed: seen == .blocked ? .blocked : .allowed, detail: detail, run: result)
        } catch {
            outcome = .error("\(error)")
        }
        // A workspace that cannot be removed is a runner failure too: the next
        // run of the same command would leave the same files behind.
        if workspace.quarantinedPath == nil, let problem = workspace.remove() {
            if outcome.run != nil { outcome.run?.runnerFailures.append(problem) } else { outcome.detail += "; " + problem }
        }
        return outcome
    }
}

/// A probe's own failure, distinct from what the sandbox did.
struct ProbeError: Error, CustomStringConvertible {
    var description: String
    init(_ description: String) { self.description = description }
}
