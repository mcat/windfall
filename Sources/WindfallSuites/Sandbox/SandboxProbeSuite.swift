import CryptoKit
import Foundation
import WindfallSandbox

/// The probe list.
enum SandboxProbes {
    static var all: [SandboxProbe] { blocked + escapes + allowed }
}

/// `windfall suite sandbox`: runs every probe and reports what the sandbox
/// stopped and what it let through.
///
/// The sandbox depends on the OS: sandbox-exec is deprecated, and Apple can
/// change what a profile rule covers in any update. Rerun this suite after
/// every macOS update, before trusting execution scores from the new version.
public enum SandboxProbeSuite {
    /// Runs the probes in order, one at a time (the fork probe shares the
    /// user's process count with any other run).
    public static func run(only: Set<String>? = nil) async -> SandboxProbeReport {
        await withCheckedContinuation { continuation in
            let thread = Thread { continuation.resume(returning: runBlocking(only: only)) }
            thread.name = "windfall-sandbox-probes"
            thread.start()
        }
    }

    static func runBlocking(only: Set<String>?) -> SandboxProbeReport {
        let tools = SandboxPaths.developerTools()
        var report = SandboxProbeReport(
            run: RunInfo(suite: "sandbox", inputs: []), system: systemVersion(),
            profileSHA256: SHA256.hash(data: Data(SandboxProfile(xcodeDeveloperRoot: tools.isXcode).text.utf8))
                .map { String(format: "%02x", $0) }.joined(),
            developerTools: tools, survivorCheck: SandboxRunner.survivorCheckMethod,
            probes: [], setupError: nil)
        guard FileManager.default.isExecutableFile(atPath: SandboxRunner.sandboxExec) else {
            report.setupError = "\(SandboxRunner.sandboxExec) is missing"
            return report
        }
        let plain: URL
        let repo: URL
        do {
            plain = try SandboxFixtures.template(.plain, variant: .a)
            repo = try SandboxFixtures.template(.repo, variant: .a)
        } catch {
            report.setupError = "cannot make the fixtures: \(error)"
            return report
        }
        defer {
            try? FixtureClone.removeTree(plain.deletingLastPathComponent())
            try? FixtureClone.removeTree(repo.deletingLastPathComponent())
        }
        SandboxWorkspace.removeStaleQuarantined()
        let context = ProbeContext(plain: plain, repo: repo)
        for probe in SandboxProbes.all where only?.contains(probe.id) ?? true {
            report.probes.append(result(of: probe, outcome: probe.body(context)))
        }
        return report
    }

    static func result(of probe: SandboxProbe, outcome: ProbeOutcome) -> SandboxProbeResult {
        let failures = outcome.run?.runnerFailures ?? []
        let matched = outcome.observed.rawValue == probe.expect.rawValue || outcome.observed == .skipped
        return SandboxProbeResult(
            id: probe.id, expect: probe.expect.rawValue, observed: outcome.observed.rawValue,
            passed: matched && failures.isEmpty, summary: probe.summary, detail: outcome.detail,
            command: outcome.run?.command, status: outcome.run?.status, timedOut: outcome.run?.timedOut,
            durationSeconds: outcome.run.map { ($0.durationSeconds * 1000).rounded() / 1000 },
            killedProcesses: outcome.run?.leftoverProcesses.count, runnerFailures: failures)
    }

    /// "macOS 27.2.1 (26B131)".
    static func systemVersion() -> String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        var size = 0
        sysctlbyname("kern.osversion", nil, &size, nil, 0)
        var build = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("kern.osversion", &build, &size, nil, 0)
        let buildText = String(decoding: build.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion) (\(buildText))"
    }
}

/// The probe table and its gates.
public struct SandboxProbeReport: SuiteReport {
    public var run: RunInfo
    public var system: String
    /// SHA-256 of the profile text the probes ran under.
    public var profileSHA256: String
    public var developerTools: SandboxPaths.DeveloperTools
    /// "sandbox" when the runner can find processes that left the group, else "process-group".
    public var survivorCheck: String
    public var probes: [SandboxProbeResult]
    /// Set when the probes could not run at all.
    public var setupError: String?

    public var gates: [GateResult] {
        let none = KnownFailures()
        var gates: [GateResult] = []
        if let setupError {
            gates.append(GateResult(name: "sandbox-ran", rule: "sandbox-exec and the fixtures are available", passed: false,
                                    failing: [setupError], newFailures: [setupError], knownFailures: [], staleKnownFailures: []))
        }
        let blocked = probes.filter { $0.expect == "blocked" && $0.observed != "blocked" && $0.observed != "skipped" }
        let allowed = probes.filter { $0.expect == "allowed" && $0.observed != "allowed" && $0.observed != "skipped" }
        let runner = probes.filter { !$0.runnerFailures.isEmpty }
        gates.append(.evaluate(name: "blocked-stays-blocked", rule: "every probe that must be stopped was stopped",
                               failing: blocked.map(\.id), known: none))
        gates.append(.evaluate(name: "allowed-still-works", rule: "every probe that must work worked",
                               failing: allowed.map(\.id), known: none))
        gates.append(.evaluate(name: "runner-clean", rule: "no run left a process alive or had another runner failure",
                               failing: runner.map(\.id), known: none))
        return gates
    }

    public func summary(verbose: Bool) -> String {
        var lines = ["sandbox probes on \(system); rerun after every macOS update",
                     "profile sha256 \(profileSHA256.prefix(12)), developer tools \(developerTools.root), "
                         + "survivor check \(survivorCheck)", ""]
        if let setupError { lines.append("the probes did not run: \(setupError)") }
        let idWidth = max(4, probes.map(\.id.count).max() ?? 0)
        if !probes.isEmpty {
            lines.append(SuiteFormat.pad("probe", idWidth) + "  expect   observed  result  detail")
        }
        for probe in probes {
            let result = probe.passed ? "ok" : "FAIL"
            var line = SuiteFormat.pad(probe.id, idWidth) + "  " + SuiteFormat.pad(probe.expect, 7) + "  "
                + SuiteFormat.pad(probe.observed, 8) + "  " + SuiteFormat.pad(result, 6) + "  "
            line += verbose ? probe.detail : SuiteFormat.clip(probe.detail, 100)
            lines.append(line)
            if !probe.runnerFailures.isEmpty { lines.append("    runner: " + probe.runnerFailures.joined(separator: "; ")) }
            if verbose, let command = probe.command { lines.append("    command: " + SuiteFormat.clip(command, 200)) }
        }
        lines.append("")
        lines += gates.map(\.summaryLine)
        return lines.joined(separator: "\n") + "\n"
    }
}
