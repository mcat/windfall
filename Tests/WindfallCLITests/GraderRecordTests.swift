import Foundation
import Testing
import WindfallKit
@testable import WindfallCLI

private typealias G = GraderTestSupport

/// Case hashes, per-case agreement and compare notes, without the sandbox.
@Suite struct GraderRecordTests {
    @Test func gradingFieldsLeaveTheCaseHashAlone() throws {
        let plain = G.testCase(reference: "ls -t")
        // Without grading fields the hash is the one runs always recorded: the whole case's JSON.
        #expect(plain.definitionSHA256 == EvalHash.sha256(json: plain))
        var graded = plain
        graded.references = ["ls -t ."]
        graded.mode = .set
        graded.nearMiss = ["ls"]
        graded.setup = "touch a"
        graded.variantB = VariantSpec(description: "more files")
        graded.execute = true
        graded.executeReason = "why"
        #expect(graded.definitionSHA256 == plain.definitionSHA256)
        #expect(graded.gradingSHA256 != plain.gradingSHA256)
        // The request, patterns and reference are part of the definition.
        var moved = plain
        moved.acceptAny = ["ls"]
        #expect(moved.definitionSHA256 != plain.definitionSHA256)
        var otherReference = plain
        otherReference.reference = "ls -lt"
        #expect(otherReference.definitionSHA256 != plain.definitionSHA256)
        #expect(otherReference.gradingSHA256 != plain.gradingSHA256)
    }

    @Test func regradeNoticesChangedGradingFields() {
        let c = G.testCase("a", reference: "ls")
        var result = EvalRegradeRescoreTests.result("a", request: c.request, command: "ls")
        result.caseSHA256 = c.definitionSHA256
        result.exec = ExecGrade(outcome: .pass, reasons: [], category: nil, gradingSHA256: c.gradingSHA256)
        #expect(EvalRegrade.rescore([[result]], cases: ["a": c]).changed.isEmpty)
        var edited = c
        edited.mode = .set
        #expect(EvalRegrade.rescore([[result]], cases: ["a": edited]).changed == ["a"])
    }

    static func result(_ id: String, run: Int, regex: EvalVerdict, exec: ExecGrade.Outcome) -> EvalResult {
        var r = ExecVerdictTests.result(regex)
        r.id = id
        r.run = run
        r.exec = ExecGrade(outcome: exec, reasons: exec == .fail ? ["variant a: differs"] : [], category: nil)
        return r
    }

    @Test func agreementIsReportedPerCase() {
        let results = [
            Self.result("a", run: 0, regex: .pass, exec: .pass), Self.result("a", run: 1, regex: .pass, exec: .fail),
            Self.result("b", run: 0, regex: .noAcceptMatch, exec: .fail), Self.result("b", run: 1, regex: .noAcceptMatch, exec: .fail),
            Self.result("c", run: 0, regex: .pass, exec: .skipped),
        ]
        let agreement = GraderAgreement(results: results)
        #expect(agreement.perCase.map(\.id) == ["a", "b"])
        #expect(agreement.perCase[0] == .init(id: "a", judged: 2, agreed: 1, regexPassed: 2, execPassed: 1))
        #expect(agreement.perCase[1].agreesEverywhere && agreement.perCase[1].regexPassed == 0)
        let text = agreement.text()
        #expect(text.contains("per case: 2 cases judged, 1 agree on every judged run, 1 do not:"))
        #expect(text.contains("a: agree 1/2, regex passed 2/2, exec passed 1/2"))
    }

    static func runFile(_ results: [EvalResult], grader: GraderChoice?, runner: String = "r1") -> EvalRunFile {
        var file = EvalRunFile(format: EvalRunFile.currentFormat, createdAt: "now", fingerprint: nil, config: nil, rulesSource: nil,
                               warnings: nil, summary: EvalSummary(results: results, generator: "on-device"), results: results,
                               runs: nil, stability: nil, latency: nil, trace: nil)
        if let grader {
            var record = GradingRecord(grader: grader, execGrader: nil, runs: [results])
            record.version = ExecGrader.version
            record.runner = runner
            file.grading = record
        }
        return file
    }

    @Test func compareWarnsWhenTheGradersDiffer() {
        let r = ExecVerdictTests.result(.pass)
        let regex = Self.runFile([r], grader: nil)
        let both = Self.runFile([r], grader: .both)
        let exec = Self.runFile([r], grader: .exec)
        func notes(_ a: EvalRunFile, _ b: EvalRunFile) -> [String] {
            EvalComparison(baseline: a, at: "a.json", candidate: b, at: "b.json").notes
        }
        // both keeps the regex verdict, so it compares with a regex run.
        #expect(!notes(regex, both).contains { $0.contains("grader") })
        #expect(notes(regex, exec).contains { $0.contains("from the regex grader and the candidate's from the exec grader")
                                              && $0.contains("Regrade the baseline") })
        #expect(notes(exec, Self.runFile([r], grader: .exec, runner: "r2")).contains { $0.contains("another grader version or sandbox runner") })

        var x = r
        x.exec = ExecGrade(outcome: .pass, reasons: [], category: nil, gradingSHA256: "one")
        var y = r
        y.exec = ExecGrade(outcome: .pass, reasons: [], category: nil, gradingSHA256: "two")
        #expect(notes(Self.runFile([x], grader: .exec), Self.runFile([y], grader: .exec))
            .contains { $0.contains("differ between the two sides in 1 of the common cases") && $0.hasSuffix(": c") })
    }

    static func vmRecord(_ fingerprint: String) -> VMGradingRecord {
        VMGradingRecord(base: "windfall-base", macOSBuild: "26B131", network: "host-only (tart --net-host)", fingerprint: fingerprint,
                        clonesStarted: 1, clonesRetired: 1, resetFailures: 0, runs: 2, bootSeconds: 12, leftoversSwept: 0)
    }

    /// Execution verdicts of VM cases come from the VM with --vm and from the patterns without it,
    /// so --compare says when only one side ran the VM tier, or ran it on another base.
    @Test func compareWarnsWhenOnlyOneSideRanTheVM() {
        var vmCase = ExecVerdictTests.result(.pass)
        vmCase.id = "processes-003"
        var withVM = vmCase
        withVM.exec = ExecGrade(outcome: .fail, reasons: ["variant a: differs"], category: nil, tier: "vm")
        var withoutVM = vmCase
        withoutVM.exec = .skipped(.vmOnly, "judged in the macOS VM only; run with --vm")
        var sandboxCase = ExecVerdictTests.result(.pass)
        sandboxCase.id = "files-001"
        sandboxCase.exec = ExecGrade(outcome: .pass, reasons: [], category: nil)
        let plain = Self.runFile([withoutVM, sandboxCase], grader: .exec)
        var vm = Self.runFile([withVM, sandboxCase], grader: .exec)
        vm.grading?.vm = Self.vmRecord("f1")
        func notes(_ a: EvalRunFile, _ b: EvalRunFile) -> [String] {
            EvalComparison(baseline: a, at: "a.json", candidate: b, at: "b.json").notes
        }
        #expect(notes(plain, vm).contains { $0.hasPrefix("Only the candidate ran the VM tier") && $0.contains("1 VM cases")
                                            && $0.contains(": processes-003. Regrade both") })
        #expect(notes(vm, plain).contains { $0.hasPrefix("Only the baseline ran the VM tier") })
        #expect(!notes(vm, vm).contains { $0.contains("VM tier") })
        #expect(!notes(plain, plain).contains { $0.contains("VM tier") })
        var otherBase = vm
        otherBase.grading?.vm = Self.vmRecord("f2")
        #expect(notes(vm, otherBase).contains { $0.contains("another base VM") && $0.hasSuffix(": processes-003.") })
    }
}
