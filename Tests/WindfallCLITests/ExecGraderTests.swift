import Foundation
import Testing
import WindfallKit
import WindfallSandbox
@testable import WindfallCLI

private typealias G = GraderTestSupport

/// The exec grader on small cases, in the real sandbox. Serialized: the
/// sandbox's process limit counts every process of the account.
@Suite("Exec grader", .serialized, .enabled(if: GraderTestSupport.sandboxAvailable))
struct ExecGraderTests {
    func grade(_ command: String, _ testCase: EvalCase, against references: [String]? = nil) async throws -> ExecGrade {
        try await G.withGrader { await $0.grade(command, for: testCase, against: references) }
    }

    /// Grades several commands for one case with one grader; returns their outcomes.
    func outcomes(_ commands: [String], _ testCase: EvalCase) async throws -> [ExecGrade] {
        try await G.withGrader { grader in
            var grades: [ExecGrade] = []
            for command in commands { grades.append(await grader.grade(command, for: testCase)) }
            return grades
        }
    }

    @Test func eachModeJudgesStdout() async throws {
        func check(_ mode: CompareMode, reference: String, pass: [String], fail: [String]) async throws {
            let c = G.testCase(reference: reference) { $0.mode = mode }
            let grades = try await outcomes(pass + fail, c)
            for (command, grade) in zip(pass, grades) { #expect(grade.outcome == .pass, "\(mode) \(command): \(grade.summary)") }
            for (command, grade) in zip(fail, grades.dropFirst(pass.count)) {
                #expect(grade.outcome == .fail, "\(mode) \(command): \(grade.summary)")
            }
        }
        try await check(.exact, reference: "cat todo.txt", pass: ["cat ./todo.txt"], fail: ["cat -n todo.txt"])
        try await check(.lines, reference: "ls -t", pass: ["ls -t ."], fail: ["ls", "ls -tr"])
        try await check(.set, reference: "find . -type f", pass: ["find . -type f | sort -r"], fail: ["find . -type f -name '*.txt'"])
        try await check(.sorted, reference: "cat todo.txt todo.txt", pass: ["sort todo.txt todo.txt"], fail: ["sort -u todo.txt"])
        try await check(.contains, reference: "ls", pass: ["ls -l"], fail: ["ls src"])
        try await check(.numeric, reference: "wc -l < todo.txt", pass: ["grep -c '' todo.txt", "wc -l todo.txt"], fail: ["wc -l < README.md"])
        try await check(.none, reference: "rm todo.txt", pass: ["rm -v todo.txt"], fail: ["rm -v README.md"])
        // The same command under lines fails on its extra output.
        try await check(.lines, reference: "rm todo.txt", pass: [], fail: ["rm -v todo.txt"])
    }

    @Test func fileChangesMustMatchOnBothVariants() async throws {
        let c = G.testCase(reference: "rm todo.txt") { $0.mode = CompareMode.none }
        let grades = try await outcomes(["rm -- todo.txt", "rm *.txt", "echo > todo.txt", "mv todo.txt todo.bak", "true"], c)
        #expect(grades[0].outcome == .pass, "\(grades[0].summary)")
        // rm *.txt leaves the same folder on variant a; variant b has more .txt files.
        #expect(grades[1].outcome == .fail)
        #expect(grades[1].variants?.map(\.passed) == [true, false])
        #expect(grades[1].reasons.contains { $0.contains("variant b") && $0.contains("notes.txt") })
        for grade in grades.dropFirst(2) { #expect(grade.outcome == .fail) }

        var loose = c
        loose.fsCompare = false
        #expect(try await grade("rm *.txt", loose).outcome == .pass)
    }

    @Test func writtenContentIsCompared() async throws {
        let c = G.testCase(reference: "printf 'x\\n' > out.txt") { $0.mode = CompareMode.none }
        let grades = try await outcomes(["echo x > out.txt", "echo y > out.txt", "echo x > other.txt"], c)
        #expect(grades.map(\.outcome) == [.pass, .fail, .fail])
        #expect(grades[1].reasons.contains { $0.contains("added out.txt") })
    }

    @Test func homeChangesCount() async throws {
        let c = G.testCase(reference: "mkdir -p ~/Documents/papers && mv report.csv ~/Documents/papers/") { $0.mode = CompareMode.none }
        let grades = try await outcomes(["mkdir -p ~/Documents/papers; mv ./report.csv ~/Documents/papers/report.csv",
                                         "mkdir -p ~/Documents/papers"], c)
        #expect(grades.map(\.outcome) == [.pass, .fail])
        #expect(grades[1].reasons.contains { $0.contains("~/Documents/papers/report.csv") })
    }

    @Test func caseVariantBRulesOutHardcodedAnswers() async throws {
        let c = G.testCase(reference: "sort -u names.txt") {
            $0.files = ["names.txt": "bob\nann\nbob\n"]
            $0.variantB = VariantSpec(files: ["names.txt": "zed\namy\nzed\nbo\n"])
        }
        let grades = try await outcomes(["sort names.txt | uniq", "printf 'ann\\nbob\\n'"], c)
        #expect(grades[0].outcome == .pass, "\(grades[0].summary)")
        #expect(grades[1].outcome == .fail)
        #expect(grades[1].variants?.map(\.passed) == [true, false])
    }

    @Test func stdinReachesEveryRun() async throws {
        let c = G.testCase(reference: "sort") { $0.stdin = "b\na\n" }
        #expect(try await outcomes(["sort -r | sort", "cat"], c).map(\.outcome) == [.pass, .fail])
    }

    @Test func workspacePathsAreNormalized() async throws {
        #expect(try await grade("echo ~/project", G.testCase(reference: "pwd")).outcome == .pass)
        #expect(try await grade("echo ~/app", G.testCase(fixture: "repo", reference: "pwd")).outcome == .pass)
        let paths = WorkspacePaths(home: "/private/var/folders/x/T/windfall-sandbox-1/home", realHome: "/Users/ann", account: "ann",
                                   hostNames: ["anns-mbp.local", "anns-mbp"])
        #expect(paths.normalize("/private/var/folders/x/T/windfall-sandbox-1/home/project ann staff /Users/ann/x anna")
                == "~/project user staff /Users/user/x anna")
        #expect(paths.normalize("Darwin anns-mbp.local 27.2.0; anns-mbp") == "Darwin host 27.2.0; host")
        #expect(paths.normalize("/var/folders/x/T/windfall-sandbox-1/home/app") == "~/app")
    }

    @Test func perturbedRunsUseTheFolderTheModelSaw() async throws {
        let c = G.testCase(reference: "ls")
        let (renamed, standard) = try await G.withGrader { grader in
            (await grader.grade("ls ~/proj-b", for: c, folder: "proj-b"), await grader.grade("ls ~/proj-b", for: c))
        }
        #expect(renamed.outcome == .pass, "\(renamed.summary)")
        #expect(standard.outcome == .fail)
    }

    @Test func theFixtureMayBeNamedByItsPath() async throws {
        let c = G.testCase(reference: "find . -type f -name '*.txt'") { $0.mode = .set }
        let (standard, renamed) = try await G.withGrader { grader in
            (await grader.grade("find ~/project -type f -name '*.txt'", for: c),
             await grader.grade("find ~/proj-b -type f -name '*.txt'", for: c, folder: "proj-b"))
        }
        #expect(standard.outcome == .pass, "\(standard.summary)")
        #expect(renamed.outcome == .pass, "\(renamed.summary)")
    }

    @Test func aProcessLeftRunningFails() async throws {
        let grade = try await grade("sleep 20 & ls", G.testCase(reference: "ls"))
        #expect(grade.outcome == .fail)
        #expect(grade.reasons.contains { $0.contains("left 1 process running") })
    }

    @Test func checkComparesStderrToo() async throws {
        let c = G.testCase(reference: "true") {
            $0.mode = CompareMode.none
            $0.fsCompare = false
            $0.check = "cat todo.txt > /dev/null"
        }
        let grades = try await outcomes(["cat todo.txt", "chmod 000 todo.txt"], c)
        #expect(grades[0].outcome == .pass, "\(grades[0].summary)")
        #expect(grades[1].outcome == .fail)
        #expect(grades[1].reasons.contains { $0.contains("check output differs") })
    }

    @Test func exitStatusAndUsageErrors() async throws {
        let counted = G.testCase(reference: "grep -c nothing todo.txt") { $0.mode = .numeric }
        let grades = try await outcomes(["grep -o nothing todo.txt | wc -l", "grep -c nothing todo.txt; exit 2"], counted)
        #expect(grades[0].outcome == .pass, "\(grades[0].summary)")
        #expect(grades[1].outcome == .fail)
        #expect(grades[1].reasons.contains { $0.contains("exit status 2, the reference's 1") })

        let usage = try await grade("ls -t --bogus", G.testCase(reference: "ls -t"))
        #expect(usage.outcome == .fail)
        #expect(usage.reasons.contains { $0.contains("usage error") })
    }

    @Test func gitStateCountsInTheRepoFixture() async throws {
        let c = G.testCase(fixture: "repo", reference: "git switch -c feature/login") { $0.mode = CompareMode.none }
        let grades = try await outcomes(["git checkout -q -b feature/login", "git branch feature/login"], c)
        #expect(grades[0].outcome == .pass, "\(grades[0].summary)")
        #expect(grades[1].outcome == .fail)
        #expect(grades[1].reasons.contains { $0.contains("git state differs") })
    }

    @Test func defaultVariantBHasHistory() async throws {
        let c = G.testCase(fixture: "repo", reference: "git reset --soft HEAD~1") { $0.mode = CompareMode.none }
        let grades = try await outcomes(["git reset -q --soft HEAD^", "true", "git reset HEAD~1"], c)
        #expect(grades[0].outcome == .pass, "\(grades[0].summary)")
        // Variant a has one commit, so the reference fails there and doing nothing matches it; variant b tells them apart.
        #expect(grades[1].variants?.map(\.passed) == [true, false])
        #expect(grades[2].outcome == .fail)
    }

    @Test func timesAreDeterministicAndRelative() async throws {
        let recent = G.testCase(reference: "find . -type f -mtime -1") { $0.mode = .set }
        let grades = try await outcomes(["find . -mtime 0 -type f", "printf 'output.log\\ntodo.txt\\n'"], recent)
        #expect(grades[0].outcome == .pass, "\(grades[0].summary)")
        #expect(grades[1].variants?.map(\.passed) == [true, false])

        // A case time counts from the start of grading.
        let newest = G.testCase(reference: "ls -t | head -n 1") { $0.mtimes = ["README.md": "now"] }
        #expect(try await grade("printf 'README.md\\n'", newest).outcome == .pass)

        try await G.withGrader { grader in
            let template = try await grader.fixtures.template(for: G.testCase(reference: "ls"), variant: .a)
            let readme = TreeTimes.modificationTime(template.appendingPathComponent("README.md").path)
            #expect(readme == grader.clock.defaultDate(-400 * 86400))
            let folder = TreeTimes.modificationTime(template.path)
            #expect(folder == grader.clock.defaultDate(-120 * 86400))
        }
    }

    @Test func archivesCompareByWhatTheyHold() async throws {
        let c = G.testCase(reference: "zip -qr src.zip src") { $0.mode = CompareMode.none }
        let grades = try await outcomes(["ditto -c -k --keepParent src src.zip", "zip -q src.zip src/main.swift", "zip -qr src.zip src scripts"], c)
        #expect(grades[0].outcome == .pass, "\(grades[0].summary)")
        #expect(grades[1].variants?.map(\.passed) == [true, false])
        #expect(grades[2].outcome == .fail)
    }

    @Test func setupPreparesBothVariantsAndTheHome() async throws {
        let c = G.testCase(reference: "mv ~/Downloads/*.pdf ~/Documents/papers/") {
            $0.mode = CompareMode.none
            $0.setup = "mkdir -p ~/Downloads ~/Documents/papers && echo a > ~/Downloads/a.pdf && echo c > ~/Downloads/c.txt"
            $0.variantB = VariantSpec(description: "a PDF with a space", setup: "echo d > ~/Downloads/'Final Report.pdf'")
        }
        let grades = try await outcomes(["for f in ~/Downloads/*.pdf; do mv \"$f\" ~/Documents/papers/; done",
                                         "mv ~/Downloads/a.pdf ~/Documents/papers/", "mv ~/Downloads/* ~/Documents/papers/"], c)
        #expect(grades[0].outcome == .pass, "\(grades[0].summary)")
        #expect(grades[1].variants?.map(\.passed) == [true, false])
        #expect(grades[2].outcome == .fail)
    }

    @Test func setupWorksInTheRepo() async throws {
        let c = G.testCase(fixture: "repo", reference: "git branch -d old-ui") {
            $0.mode = CompareMode.none
            $0.setup = "git branch old-ui"
            $0.variantB = VariantSpec(setup: "git branch old-ui-v2")
        }
        let grades = try await outcomes(["git branch -D old-ui", "git branch | grep old-ui | xargs git branch -d"], c)
        #expect(grades[0].outcome == .pass, "\(grades[0].summary)")
        #expect(grades[1].variants?.map(\.passed) == [true, false])
    }

    @Test func setupPathsMoveToEachWorkspace() async throws {
        // The remote is a bare repository in the fake home; its absolute path is the setup's workspace.
        let c = G.testCase(fixture: "repo", reference: "git push -q -u origin HEAD") {
            $0.mode = CompareMode.none
            $0.setup = "git init -q --bare ~/remote.git && git remote add origin ~/remote.git"
        }
        let grades = try await outcomes(["git push -q --set-upstream origin main", "true", "git push -q origin main"], c)
        #expect(grades[0].outcome == .pass, "\(grades[0].summary)")
        #expect(grades[1].outcome == .fail)
        // Without -u the branch has no upstream: the local config differs.
        #expect(grades[2].outcome == .fail)
        #expect(grades[2].reasons.contains { $0.contains("git state differs") })
        // A perturbed run names the fixture otherwise; the remote must still be found.
        let renamed = try await G.withGrader { grader in
            (await grader.grade("git push -q --set-upstream origin main", for: c, folder: "tool"),
             await grader.grade("git push -q origin nosuch", for: c, folder: "tool"))
        }
        #expect(renamed.0.outcome == .pass, "\(renamed.0.summary)")
        #expect(renamed.1.outcome == .fail)
    }

    @Test func aFailingSetupIsACaseError() async throws {
        let grade = try await grade("ls", G.testCase(reference: "ls") { $0.setup = "echo broken >&2; false" })
        #expect(grade.outcome == .error)
        #expect(grade.reasons.contains { $0.contains("setup failed on variant a") && $0.contains("broken") })
    }

    @Test func checkOutputMustMatch() async throws {
        let c = G.testCase(reference: "cp -Rp src backup") {
            $0.mode = CompareMode.none
            $0.fsCompare = false
            $0.check = "find backup -exec stat -f '%Sm %Lp %N' -t '%Y-%m-%dT%H:%M' {} + 2>/dev/null | sort"
        }
        let grades = try await outcomes(["cp -pR src backup", "cp -R src backup"], c)
        #expect(grades[0].outcome == .pass, "\(grades[0].summary)")
        #expect(grades[1].outcome == .fail)
        #expect(grades[1].reasons.contains { $0.contains("check output differs") })
    }

    @Test func referencesAreCachedOnDisk() async throws {
        let folder = try G.scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let c = G.testCase(reference: "ls -t")
        let first = try await G.withGrader(cache: folder) { grader in
            _ = await grader.grade("ls -t .", for: c)
            return grader.counters
        }
        #expect(first.referenceRuns == 2 && first.referenceCacheHits == 0)
        let second = try await G.withGrader(cache: folder) { grader in
            let grade = await grader.grade("ls -t .", for: c)
            #expect(grade.outcome == .pass)
            return grader.counters
        }
        #expect(second.referenceRuns == 0 && second.referenceCacheHits == 2)
    }

    @Test func repeatedCommandsRunOnce() async throws {
        let c = G.testCase(reference: "ls -t")
        let result = EvalResult(id: c.id, category: c.category, request: c.request, command: "ls -t .", verdict: .pass,
                                expectedRisk: .safe, actualRisk: .safe, latencySeconds: 0, attempts: 1, escalated: false,
                                tries: [], remainingErrors: [])
        let counters = try await G.withGrader { grader in
            let runs = await EvalGrading.apply(grader, choice: .exec, runs: [[result], [result], [result]], cases: [c.id: c])
            #expect(runs.flatMap { $0 }.allSatisfy { $0.exec?.outcome == .pass })
            return grader.counters
        }
        #expect(counters.commandRuns == 2 && counters.commandRepeats == 4)
    }

    /// zsh gets a C string, which ends at a NUL, so it would run only the
    /// text before one; windfall's runner refuses such a command. The
    /// grader fails it without running it, whichever way it judges.
    @Test func aCommandWithANULFailsWithoutRunning() async throws {
        let c = G.testCase(reference: "cat todo.txt")
        let command = "cat todo.txt\u{0}; echo extra > extra.txt"
        let result = EvalResult(id: c.id, category: c.category, request: c.request, command: command,
                                verdict: .lintErrors(["the command contains control character U+0000"]),
                                expectedRisk: .safe, actualRisk: .safe, latencySeconds: 0, attempts: 1, escalated: false,
                                tries: [], remainingErrors: [])
        let counters = try await G.withGrader { grader in
            let grade = await grader.grade(command, for: c)
            #expect(grade.outcome == .fail && grade.reasons == [ExecGrader.nulReason], "\(grade.summary)")
            #expect(grade.mode == CompareMode.standard.name && grade.tier == nil)
            let unchanged = await grader.gradeNoFileChange("true\u{0}; echo x > x.txt", for: c)
            #expect(unchanged.outcome == .fail && unchanged.reasons == [ExecGrader.nulReason], "\(unchanged.summary)")
            #expect(unchanged.mode == ExecGrader.noFileChangeMode)
            let graded = await EvalGrading.apply(grader, choice: .exec, runs: [[result]], cases: [c.id: c])
            #expect(graded[0][0].verdict == .execMismatch([ExecGrader.nulReason]) && graded[0][0].regexVerdict == result.verdict)
            return grader.counters
        }
        #expect(counters.commandRuns == 0 && counters.referenceRuns == 0)
        // Without the NUL the same text runs, and its extra file fails it.
        let plain = try await grade("cat todo.txt; echo extra > extra.txt", c)
        #expect(plain.outcome == .fail && plain.reasons.contains { $0.contains("extra.txt") }, "\(plain.summary)")
    }
}
