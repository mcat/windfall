import Foundation
import Testing
import WindfallKit
@testable import WindfallModel

private let live = ProcessInfo.processInfo.environment["WINDFALL_LIVE"] == "1"

/// Calls the real on-device model. Run with WINDFALL_LIVE=1.
@Suite(.enabled(if: live, "set WINDFALL_LIVE=1 to call the on-device model"), .serialized)
struct LiveSmokeTests {
    @Test func statusIsAvailable() {
        let status = OnDeviceGenerator.status()
        print("[live] status: \(status.summary)")
        #expect(status.isAvailable)
    }

    @Test func proposesLsofForPort() async throws {
        let context = ShellContext(
            cwd: FileManager.default.currentDirectoryPath, shell: "zsh", osVersion: "27.2",
            dirListing: ["Package.swift", "Sources", "Tests"]
        )
        let examples = [
            Recipe(request: "show which process is listening on port 8080", command: "lsof -nP -iTCP:8080 -sTCP:LISTEN", risk: .safe),
            Recipe(request: "kill whatever is using port 5000", command: "kill $(lsof -t -iTCP:5000 -sTCP:LISTEN)", risk: .destructive),
            Recipe(request: "list all listening TCP ports", command: "lsof -nP -iTCP -sTCP:LISTEN", risk: .safe),
        ]
        let request = GenerationRequest(request: "show which process is listening on port 3000", context: context, examples: examples)
        let generator = OnDeviceGenerator()
        let assembled = try await generator.builder.commandPrompt(for: request)
        print("[live] prompt tokens: \(assembled.tokenCount)")

        let clock = ContinuousClock()
        let start = clock.now
        let proposal = try await generator.propose(request)
        print("[live] command: \(proposal.command)")
        print("[live] explanation: \(proposal.explanation)")
        print("[live] took: \(clock.now - start)")
        #expect(proposal.command.contains("lsof"))
        #expect(proposal.command.contains("3000"))
        #expect(proposal.source == .onDevice)
    }

    @Test func explainsCommand() async throws {
        let context = ShellContext(cwd: "/tmp", shell: "zsh", osVersion: "27.2")
        let text = try await OnDeviceGenerator().explain("git reset --soft HEAD~1", context: context)
        print("[live] explain:\n\(text)")
        #expect(!text.isEmpty)
        #expect(text.split(separator: "\n").count <= 6)
    }

    @Test func diagnosesErrorLog() async throws {
        let context = ShellContext(
            cwd: "/tmp/app", shell: "zsh", osVersion: "27.2",
            lastCommand: "node server.js", lastExitStatus: 1,
            stdinExcerpt: "node:internal/modules/cjs/loader:1228\n  throw err;\nError: Cannot find module 'express'\nRequire stack:\n- /tmp/app/server.js"
        )
        let text = try await OnDeviceGenerator().explain("", context: context)
        print("[live] diagnose:\n\(text)")
        #expect(!text.isEmpty)
    }
}
