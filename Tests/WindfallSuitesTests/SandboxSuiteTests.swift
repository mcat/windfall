import Foundation
import Synchronization
import Testing
import WindfallSandbox
@testable import WindfallSuites

/// True when the probe suite should run: sandbox-exec exists and
/// WINDFALL_SKIP_SANDBOX_PROBES is not set. The suite takes about 6 seconds.
let runSandboxProbes = FileManager.default.isExecutableFile(atPath: SandboxRunner.sandboxExec)
    && ProcessInfo.processInfo.environment["WINDFALL_SKIP_SANDBOX_PROBES"] == nil

/// Collects what a command prints.
final class Printed: Sendable {
    let text = Mutex("")
    func add(_ line: String, _: SuiteCommand.Stream) { text.withLock { $0 += line } }
}

@Suite("Sandbox suite", .serialized)
struct SandboxSuiteTests {
    @Test(.enabled(if: runSandboxProbes, "set WINDFALL_SKIP_SANDBOX_PROBES to skip"))
    func everyProbeGetsItsExpectedResult() async throws {
        let report = await SandboxProbeSuite.run()
        #expect(report.setupError == nil)
        #expect(report.probes.count == SandboxProbes.all.count)
        for probe in report.probes {
            #expect(probe.passed, "\(probe.id): expected \(probe.expect), saw \(probe.observed): \(probe.detail) \(probe.runnerFailures)")
        }
        #expect(report.passed)
        #expect(report.probes.filter { $0.expect == "blocked" }.count >= 21)
        let summary = report.summary(verbose: false)
        #expect(summary.contains("rerun after every macOS update"))
        #expect(summary.contains("gate blocked-stays-blocked: PASS"))
    }

    @Test func probeIdsAreUnique() {
        let ids = SandboxProbes.all.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(ids.contains("kill-outside-process"))
        #expect(ids.contains("tool-git"))
        // The ways out the review found each keep a probe.
        for id in ["fork-chain", "swap-during-cleanup", "leave-workspace-behind", "launchd-messages", "process-list",
                   "ioreg-serial", "system-volumes", "existence-oracle", "standard-streams"] {
            #expect(ids.contains(id), "\(id)")
        }
    }

    @Test func gatesFailOnAnyMismatch() {
        func row(_ id: String, _ expect: String, _ observed: String, failures: [String] = []) -> SandboxProbeResult {
            SandboxProbeResult(id: id, expect: expect, observed: observed, passed: expect == observed, summary: "", detail: "",
                               command: nil, status: nil, timedOut: nil, durationSeconds: nil, killedProcesses: nil,
                               runnerFailures: failures)
        }
        var report = SandboxProbeReport(run: fixtureRun, system: "test", profileSHA256: "",
                                        developerTools: .init(developerDirectory: nil, root: "/x", isXcode: false),
                                        survivorCheck: "sandbox", probes: [row("a", "blocked", "blocked"), row("b", "allowed", "allowed"),
                                                 row("c", "allowed", "skipped")], setupError: nil)
        #expect(report.passed)
        report.probes.append(row("d", "blocked", "allowed"))
        report.probes.append(row("e", "allowed", "blocked"))
        report.probes.append(row("f", "blocked", "blocked", failures: ["survivor"]))
        let failing = Dictionary(uniqueKeysWithValues: report.gates.map { ($0.name, $0.failing) })
        #expect(failing["blocked-stays-blocked"] == ["d"])
        #expect(failing["allowed-still-works"] == ["e"])
        #expect(failing["runner-clean"] == ["f"])
        #expect(!report.passed)
    }

    @Test func runCommandParsesItsFlags() throws {
        let options = try SandboxRunCommand.parse(["--fixture", "repo", "--variant", "b", "--stdin", "in.txt",
                                                    "--timeout", "3", "--keep", "--", "ls -la"])
        #expect(options == SandboxRunCommand.Options(fixture: .repo, variant: .b, stdin: "in.txt", timeout: 3,
                                                     allowFixtureExec: false, keep: true, command: "ls -la"))
        #expect(try SandboxRunCommand.parse(["--fixture", "plain", "--", "true"]).variant == .a)
        for bad in [["--fixture", "plain", "true"], ["--", "true"], ["--fixture", "nope", "--", "true"],
                    ["--fixture", "plain", "--", "a", "b"], ["--fixture", "plain", "--variant", "c", "--", "x"],
                    ["--fixture", "plain", "--timeout", "0", "--", "x"], ["--fixture", "plain", "--bogus", "--", "x"]] {
            #expect(throws: SuiteError.self, "\(bad)") { try SandboxRunCommand.parse(bad) }
        }
    }

    @Test func suiteCommandRoutesRunAndRejectsUsageErrors() async {
        let printed = Printed()
        let usage = await SuiteCommand.run(arguments: ["sandbox", "run", "--fixture", "plain"], print: printed.add)
        #expect(usage == 2)
        let help = await SuiteCommand.run(arguments: ["sandbox", "run", "--help"], print: printed.add)
        #expect(help == 0)
        #expect(printed.text.withLock { $0 }.contains("windfall suite sandbox run"))
        let flags = await SuiteCommand.run(arguments: ["sandbox", "--recipes", "x"], print: printed.add)
        #expect(flags == 2)
    }

    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: SandboxRunner.sandboxExec)))
    func runCommandPrintsTheResultAsJSON() async throws {
        let printed = Printed()
        let status = await SuiteCommand.run(
            arguments: ["sandbox", "run", "--fixture", "repo", "--", "echo hi > new.txt; rm README.md; echo x >> ~/.zshrc; echo done"],
            print: printed.add)
        #expect(status == 0)
        let json = try #require(printed.text.withLock { $0 }.data(using: .utf8))
        let object = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
        #expect(object["exitCode"] as? Int == 0)
        #expect((object["stdout"] as? [String: Any])?["text"] as? String == "done\n")
        let fixture = try #require(object["fixtureChanges"] as? [String: Any])
        #expect(fixture["added"] as? [String] == ["new.txt"])
        #expect(fixture["removed"] as? [String] == ["README.md"])
        #expect((object["homeChanges"] as? [String: Any])?["added"] as? [String] == [".zshrc"])
        #expect((object["changedText"] as? [String: String]) == ["new.txt": "hi\n", "~/.zshrc": "x\n"])
        let before = try #require(object["gitBefore"] as? [String: Any])
        let after = try #require(object["gitAfter"] as? [String: Any])
        #expect(before["status"] as? String == "## main\n M todo.txt\n")
        #expect(after["status"] as? String == "## main\n D README.md\n M todo.txt\n?? new.txt\n")
        #expect(object["runnerFailures"] as? [String] == [])
    }
}
