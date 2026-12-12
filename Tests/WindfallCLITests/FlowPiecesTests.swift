import Foundation
import Testing
import WindfallKit
@testable import WindfallCLI

/// The fake model, the prewarm lock and the shell-names filter.
@Suite struct FlowPiecesTests {
    static func temporaryFile(_ contents: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "wf-\(UUID().uuidString).json")
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    let context = ShellContext(cwd: "/tmp", shell: "/bin/zsh", osVersion: "macOS 27.2.0", lastCommand: "make test")

    @Test func theFakeModelAnswersFromTheFirstMatch() async throws {
        let file = try Self.temporaryFile("""
            [{"match": "big files", "command": "du -sh *", "explanation": "Sizes."},
             {"match": "files", "command": "ls"},
             {"match": "make test", "text": "Runs the tests."}]
            """)
        defer { try? FileManager.default.removeItem(at: file) }
        let fake = try #require(FakeModel.fromEnvironment([FakeModel.environmentKey: file.path]))
        let proposal = try await fake.propose(GenerationRequest(request: "find big files", context: context))
        #expect(proposal.command == "du -sh *" && proposal.explanation == "Sizes.")
        #expect(try await fake.propose(GenerationRequest(request: "list files", context: context)).command == "ls")
        // Explanations match the text or, failing that, the last command.
        #expect(try await fake.explain("", context: context) == "Runs the tests.")
        await #expect(throws: FakeModelError.self) { try await fake.propose(GenerationRequest(request: "nothing", context: context)) }
    }

    @Test func aBrokenFakeFileFailsEveryCallClearly() async throws {
        let fake = try #require(FakeModel.fromEnvironment([FakeModel.environmentKey: "/nonexistent/fake.json"]))
        do {
            _ = try await fake.propose(GenerationRequest(request: "x", context: context))
            Issue.record("expected an error")
        } catch {
            #expect(error.localizedDescription.hasPrefix("WINDFALL_FAKE_MODEL: could not read /nonexistent/fake.json"))
        }
        #expect(FakeModel.fromEnvironment([:]) == nil)
        #expect(FakeModel.fromEnvironment([FakeModel.environmentKey: ""]) == nil)
    }

    @Test func prewarmIsSingleFlightAndSkipsAFreshModel() throws {
        let path = FileManager.default.temporaryDirectory.appending(path: "wf-lock-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        guard case .acquired(let first) = PrewarmLock.acquire(path: path, freshSeconds: 120) else {
            Issue.record("the first prewarm should get the lock")
            return
        }
        guard case .busy = PrewarmLock.acquire(path: path, freshSeconds: 120) else {
            Issue.record("a second prewarm should see the lock held")
            return
        }
        first.release()
        guard case .fresh = PrewarmLock.acquire(path: path, freshSeconds: 120) else {
            Issue.record("a prewarm right after another should be skipped")
            return
        }
        guard case .acquired(let later) = PrewarmLock.acquire(path: path, freshSeconds: 120, now: Date().addingTimeInterval(600)) else {
            Issue.record("a prewarm long after should run")
            return
        }
        later.forget()
        later.release()
    }

    @Test func aFailedPrewarmDoesNotCountAsWarm() throws {
        let path = FileManager.default.temporaryDirectory.appending(path: "wf-lock-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        guard case .acquired(let lock) = PrewarmLock.acquire(path: path, freshSeconds: 120) else {
            Issue.record("no lock")
            return
        }
        lock.forget()
        lock.release()
        guard case .acquired(let again) = PrewarmLock.acquire(path: path, freshSeconds: 120) else {
            Issue.record("a failed prewarm should not block the next one")
            return
        }
        again.release()
    }

    struct StubLinter: CommandValidating {
        func validate(_ command: String) async -> [ValidationIssue] {
            [ValidationIssue(severity: .error, message: "deploy is not installed"),
             ValidationIssue(severity: .error, message: "lsx is not installed"),
             ValidationIssue(severity: .warning, message: "something else")]
        }
    }

    @Test func shellNamesAreNotReportedMissing() async {
        let wrapped = ShellNamesValidator.wrap(StubLinter(), environment: [ShellNamesValidator.environmentKey: "deploy gs ll"])
        let issues = await wrapped.validate("deploy && lsx")
        #expect(issues.map(\.message) == ["lsx is not installed", "something else"])
        let plain = ShellNamesValidator.wrap(StubLinter(), environment: [:])
        #expect(await plain.validate("x").count == 3)
    }
}
