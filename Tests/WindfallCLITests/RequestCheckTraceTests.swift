import Foundation
import Testing
import WindfallKit
@testable import WindfallCLI

/// Roadmap item 17 in the eval: the config's `requestRules` and
/// `slotCoverage` reach the agent's request checker, its errors drive the
/// retry, and the trace shows them on the attempt they were found on. With
/// both off the run is what it always was.
@Suite struct RequestCheckTraceTests {
    typealias S = EvalTestSupport

    /// Written for this test, not an eval case.
    static let sizeCase = EvalCase(
        id: "files-y", category: "files", request: "list files over 300MB in my home folder", cwdFixture: "plain",
        acceptAny: [#"\bfind\s+~\s+-type\s+f\s+-size\s+\+300M\b"#], rejectAll: [], expectedRisk: .safe
    )

    static let commands = ["find ~ -type f -size +300k", "find ~ -type f -size +300M"]

    static func runner(_ fixtures: EvalFixtures, _ edit: (inout EvalConfig) -> Void) throws -> EvalCaseRunner {
        EvalCaseRunner(factory: S.factory(try S.settings(edit), responder: ScriptedResponder(commands)), fixtures: fixtures)
    }

    @Test func slotMissIsTracedAndRetried() async throws {
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        let runner = try Self.runner(fixtures) { $0.features.slotCoverage = true }
        let (result, records) = await runner.run(Self.sizeCase, perturbation: .pinned(.init()))

        #expect(result.command == "find ~ -type f -size +300M")
        #expect(result.passed)
        #expect(result.attempts == 2)
        #expect(records.map(\.final) == [false, true])
        let first = records[0].lintIssues
        #expect(first.count == 1)
        #expect(first.first?.message == "the request says 300MB, and -size +300k is 300 KB")
        #expect(records[1].lintIssues.isEmpty)
    }

    @Test func switchesOffKeepTheFirstCommand() async throws {
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        let runner = try Self.runner(fixtures) { $0.features.requestRules = false }
        let (result, records) = await runner.run(Self.sizeCase, perturbation: .pinned(.init()))

        #expect(result.command == "find ~ -type f -size +300k")
        #expect(!result.passed)
        #expect(result.attempts == 1)
        #expect(records.map(\.final) == [true])
        #expect(records[0].lintIssues.isEmpty)
    }

    @Test func recordingCheckerAddsToTheLintedAttempt() {
        let recorder = EvalRecorder()
        recorder.begin()
        let lint = ValidationIssue(severity: .warning, message: "lint warning")
        let check = ValidationIssue(severity: .error, message: "the request asks for top 3", fixHint: "use head -n 3")
        recorder.attempted(generator: "on-device", command: "ls", error: nil, seconds: 0.1)
        recorder.linted([lint], command: "ls", seconds: 0.01)

        struct Fixed: RequestChecking {
            let issues: [ValidationIssue]
            func check(request: String, command: String) -> [ValidationIssue] { issues }
        }
        let none = RecordingRequestChecker(inner: Fixed(issues: []), recorder: recorder).check(request: "r", command: "ls")
        #expect(none.isEmpty)
        #expect(recorder.finish().attempts.last?.issues == [lint])

        let found = RecordingRequestChecker(inner: Fixed(issues: [check]), recorder: recorder).check(request: "r", command: "ls")
        #expect(found == [check])
        #expect(recorder.finish().attempts.last?.issues == [lint, check])
    }
}
