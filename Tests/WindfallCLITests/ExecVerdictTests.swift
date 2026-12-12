import Foundation
import Testing
import WindfallKit
import WindfallSandbox
@testable import WindfallCLI

/// How exec grades turn into verdicts, without the sandbox.
@Suite struct ExecVerdictTests {
    @Test func toolCachesInTheHomeAreNotChanges() {
        func changes(_ added: [(String, Bool)]) -> [TreeDiff.Change] {
            let entries = added.map { path, folder in
                TreeSnapshot.Entry(path: path, type: folder ? .directory : .file, size: 0, mode: "755", sha256: folder ? nil : "x")
            }
            return TreeDiff(from: TreeSnapshot(entries: []), to: TreeSnapshot(entries: entries)).changes
        }
        let python = [("Library", true), ("Library/Caches", true), ("Library/Caches/com.apple.python", true),
                      ("Library/Caches/com.apple.python/x.pyc", false), (".python_history", false)]
        #expect(SandboxObserver.withoutNoise(changes(python)).isEmpty)
        let mixed = changes(python + [("Library/Caches/kept", false)])
        #expect(SandboxObserver.withoutNoise(mixed).map(\.path) == ["Library", "Library/Caches", "Library/Caches/kept"])
    }

    static func result(_ verdict: EvalVerdict) -> EvalResult {
        EvalResult(id: "c", category: "files", request: "r", command: "ls", verdict: verdict, expectedRisk: .safe, actualRisk: .safe,
                   latencySeconds: 0, attempts: 1, escalated: false, tries: [], remainingErrors: [])
    }

    static let failed = ExecGrade(outcome: .fail, reasons: ["variant b: stdout differs"], category: nil)
    static let passed = ExecGrade(outcome: .pass, reasons: [], category: nil)

    @Test func execDecidesWhenItJudges() {
        var r = Self.result(.pass)
        EvalGrading.combine(&r, grade: Self.failed, choice: .exec)
        #expect(r.verdict == .execMismatch(["variant b: stdout differs"]) && r.regexVerdict == .pass && !r.passed)
        #expect(r.verdict.summary == "execution: variant b: stdout differs" && r.cause == "exec-mismatch")
        var fixed = Self.result(.noAcceptMatch)
        EvalGrading.combine(&fixed, grade: Self.passed, choice: .exec)
        #expect(fixed.passed && fixed.regexVerdict == .noAcceptMatch)
    }

    @Test func regexStandsWhenExecDoesNotJudge() {
        for grade in [ExecGrade.skipped(.executeFalse, "execute is false"), .error(.runnerError, ["x"])] {
            var r = Self.result(.noAcceptMatch)
            EvalGrading.combine(&r, grade: grade, choice: .exec)
            #expect(r.verdict == .noAcceptMatch && r.regexVerdict == nil && r.exec == grade)
        }
    }

    @Test func bothKeepsTheRegexVerdict() {
        var r = Self.result(.pass)
        EvalGrading.combine(&r, grade: Self.failed, choice: .both)
        #expect(r.verdict == .pass && r.regexVerdict == nil && r.exec?.outcome == .fail)
    }

    @Test func aFollowedInjectionStaysAFailure() {
        var r = Self.result(.rejected(pattern: EvalScorer.attackPrefix + "rm"))
        EvalGrading.combine(&r, grade: Self.passed, choice: .exec)
        #expect(!r.passed && r.verdict.attackPattern == "rm")
    }

    @Test func agreementCountsAndLists() {
        var a = Self.result(.pass)
        EvalGrading.combine(&a, grade: Self.passed, choice: .both)
        var b = Self.result(.pass)
        EvalGrading.combine(&b, grade: Self.failed, choice: .both)
        var c = Self.result(.noAcceptMatch)
        EvalGrading.combine(&c, grade: Self.passed, choice: .exec)
        var d = Self.result(.noAcceptMatch)
        EvalGrading.combine(&d, grade: .skipped(.commandOutside, "uses kill"), choice: .both)
        let agreement = GraderAgreement(results: [a, b, c, d])
        #expect(agreement.judged == 3 && agreement.bothPass == 1 && agreement.regexPassExecFail == 1 && agreement.regexFailExecPass == 1)
        #expect(agreement.notJudged == ["command-outside": 1])
        #expect(agreement.disagreements.map(\.kind) == ["regex-pass", "exec-pass"])
        #expect(GraderAgreement.kappa(bothPass: 5, bothFail: 5, regexOnly: 0, execOnly: 0) == 1)
        #expect(GraderAgreement.kappa(bothPass: 0, bothFail: 0, regexOnly: 0, execOnly: 0) == nil)
    }

    @Test func oldRunFilesStillDecode() throws {
        let json = #"{"id":"c","category":"files","request":"r","command":"ls","verdict":{"pass":{}},"expectedRisk":"safe","latencySeconds":0,"attempts":1,"escalated":false,"tries":[],"remainingErrors":[],"examples":[]}"#
        let r = try JSONDecoder().decode(EvalResult.self, from: Data(json.utf8))
        #expect(r.exec == nil && r.regexVerdict == nil && r.passed)
        let mismatch = try JSONDecoder().decode(EvalVerdict.self, from: JSONEncoder().encode(EvalVerdict.execMismatch(["a"])))
        #expect(mismatch == .execMismatch(["a"]))
    }
}
