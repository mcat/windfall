import Foundation
import Testing
import WindfallKit
@testable import WindfallModel

/// The slot line of roadmap item 17 (`slotCoverage`) in the command prompt.
@Suite struct SlotPromptTests {
    static let context = ShellContext(cwd: "~/project", shell: "/bin/zsh", osVersion: "macOS 27.2.0", dirListing: ["a.txt"])

    static func prompt(_ request: String, untrusted: Bool = false, slots: Bool = true, feedback: [ValidationIssue] = []) async throws -> String {
        var builder = PromptBuilder(counter: EstimatedTokenCounter(), budget: 2800)
        builder.features.slotCoverage = slots
        builder.features.untrustedInPrompt = untrusted
        let request = GenerationRequest(
            request: request, context: context, feedback: feedback, previousCommand: feedback.isEmpty ? nil : "ls"
        )
        return try await builder.commandPrompt(for: request).prompt
    }

    @Test func slotLineSitsRightBeforeTheRequest() async throws {
        let prompt = try await Self.prompt("show the 3 biggest .mov files from the past 2 weeks")
        #expect(prompt == "Details to keep: 2 weeks, 3 biggest, .mov, biggest\nrequest: show the 3 biggest .mov files from the past 2 weeks")
    }

    @Test func noSlotsMeansNoLine() async throws {
        #expect(try await Self.prompt("print the current folder") == "request: print the current folder")
    }

    @Test func switchOffMeansNoLine() async throws {
        #expect(try await Self.prompt("show the 3 biggest files", slots: false) == "request: show the 3 biggest files")
    }

    @Test func retryFeedbackFollowsTheRequest() async throws {
        let issue = ValidationIssue(severity: .error, message: "x", fixHint: nil)
        let prompt = try await Self.prompt("top 5 files", feedback: [issue])
        #expect(prompt.hasPrefix("Details to keep: top 5\nrequest: top 5 files\n\nYour previous command was: ls"))
    }

    @Test func untrustedPromptPutsTheLineAfterTheShellData() async throws {
        let prompt = try await Self.prompt("top 5 files", untrusted: true)
        #expect(prompt.hasSuffix("</shell-data>\n\nDetails to keep: top 5\nrequest: top 5 files"))
    }
}
