import Foundation
import Testing
import WindfallKit
import WindfallSandbox
@testable import WindfallCLI

private typealias G = GraderTestSupport

/// The reference cache across grading runs, for cases with a setup. Every
/// setup here writes only in its own fixture clone or fake home.
@Suite("Grader cache", .serialized, .enabled(if: GraderTestSupport.sandboxAvailable))
struct GraderCacheTests {
    /// Grades `command` for each case with a fresh grader on `cache`; returns its counters.
    func gradeAll(_ pairs: [(String, EvalCase)], cache: URL) async throws -> ExecGrader.Counters {
        try await G.withGrader(cache: cache) { grader in
            for (command, testCase) in pairs {
                let grade = await grader.grade(command, for: testCase)
                #expect(grade.outcome == .pass, "\(testCase.id) \(command): \(grade.summary)")
            }
            return grader.counters
        }
    }

    @Test func aSetupThatIgnoresTheClockIsCachedAllDay() async throws {
        let folder = try G.scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let c = G.testCase(reference: "ls -lt") { $0.setup = "mkdir made && echo x > made/f && echo y > new.txt" }
        let first = try await gradeAll([("ls -lt .", c)], cache: folder)
        #expect(first.referenceRuns == 2 && first.referenceCacheHits == 0)
        let second = try await gradeAll([("ls -lt .", c)], cache: folder)
        #expect(second.referenceRuns == 0 && second.referenceCacheHits == 2)
    }

    @Test func whatTheSetupMadeGetsTheSetupTime() async throws {
        let c = G.testCase(reference: "ls") {
            $0.setup = "mkdir made && echo x > made/f && touch -t 202001011200 old.txt"
        }
        try await G.withGrader { grader in
            let template = try await grader.fixtures.template(for: c, variant: .a)
            let fixed = grader.clock.defaultDate(FixtureLayout.setupTime)
            for path in ["made", "made/f", "."] {
                #expect(TreeTimes.modificationTime(template.appendingPathComponent(path).path) == fixed, "\(path)")
            }
            // A time the setup set on purpose stays.
            let old = TreeTimes.modificationTime(template.appendingPathComponent("old.txt").path)
            #expect(old == FixtureClock.touchStamp("202001011200"))
            // Untouched files keep the layout's time.
            #expect(TreeTimes.modificationTime(template.appendingPathComponent("README.md").path)
                    == grader.clock.defaultDate(-400 * 86400))
        }
    }

    @Test func aSetupWhoseResultChangesMissesTheCache() async throws {
        let folder = try G.scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        // Eight random bytes: another template on every grading run.
        let c = G.testCase(reference: "cat r") { $0.setup = "od -An -N8 -tx1 /dev/urandom > r" }
        let first = try await gradeAll([("cat ./r", c)], cache: folder)
        let second = try await gradeAll([("cat ./r", c)], cache: folder)
        #expect(first.referenceRuns == 2)
        #expect(second.referenceRuns == 2 && second.referenceCacheHits == 0)
    }

    @Test func aSetupThatStoresTheHomePathIsCachedToo() async throws {
        let folder = try G.scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        // The remote's absolute path differs in every workspace; the digest reads it as ~.
        let c = G.testCase(fixture: "repo", reference: "git push -q -u origin HEAD") {
            $0.mode = CompareMode.none
            $0.setup = "git init -q --bare ~/remote.git && git remote add origin ~/remote.git"
        }
        let first = try await gradeAll([("git push -q --set-upstream origin main", c)], cache: folder)
        #expect(first.referenceRuns == 2)
        let second = try await gradeAll([("git push -q --set-upstream origin main", c)], cache: folder)
        #expect(second.referenceRuns == 0 && second.referenceCacheHits == 2)
    }

    @Test func aSetupCommitHasTheSameIdOnEveryRun() async throws {
        let folder = try G.scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        // git log prints commit ids, which hold the commit time; the setup's git dates are pinned.
        let c = G.testCase(fixture: "repo", reference: "git log --oneline") {
            $0.setup = "echo n > n.txt && git add n.txt && git commit -q -m 'Add n' && git branch old-ui"
        }
        let first = try await gradeAll([("git log --oneline HEAD", c)], cache: folder)
        #expect(first.referenceRuns == 2)
        let second = try await gradeAll([("git log --oneline HEAD", c)], cache: folder)
        #expect(second.referenceRuns == 0 && second.referenceCacheHits == 2)
    }

    @Test func digestsTellTemplatesApart() async throws {
        try await G.withGrader { grader in
            let plain = G.testCase(reference: "ls")
            let a = grader.fixtures.digest(of: try await grader.fixtures.template(for: plain, variant: .a))
            let b = grader.fixtures.digest(of: try await grader.fixtures.template(for: plain, variant: .b))
            let extra = G.testCase("t-2", reference: "ls") { $0.files = ["x.txt": "x\n"] }
            let withFile = grader.fixtures.digest(of: try await grader.fixtures.template(for: extra, variant: .a))
            #expect(Set([a, b, withFile]).count == 3)
            // The same inputs give the same digest in another grading run on the same day.
            let again = try await G.withGrader { other in
                other.fixtures.digest(of: try await other.fixtures.template(for: plain, variant: .a))
            }
            #expect(again == a)
        }
    }
}
