import Darwin
import Foundation
import WindfallApp
import WindfallSandbox

/// `windfall eval --grader-check`: validates the exec grader on the eval
/// file's own references, without the model (research report, 4.2). For
/// every case execution can judge, these checks gate (exit status 3 when one
/// fails):
/// - reference 1 run again passes against itself (the case is deterministic);
/// - the no-op `true` fails (a pass means execution cannot tell the right
///   answer from doing nothing on these fixtures);
/// - every `nearMiss` fails (a pass is a false positive);
/// - every `alsoCorrect` command passes (a fail is a false negative).
///
/// Every other reference is also graded against reference 1, and reference 1
/// against it. That measures false negatives, but it does not gate: a case's
/// second reference often stands for a second accepted outcome (`chmod u+x`
/// and `chmod +x`), which is why a command may match either one. A miss is
/// reported for a person to rule on.
///
/// It also warns when a reference exits non-zero, prints a usage error or
/// reaches the time limit, and when variant b gives reference 1 the same
/// output as variant a.
struct GraderCheckReport: Codable, Sendable {
    struct Check: Codable, Sendable, Hashable {
        var name: String
        var command: String
        var passed: Bool
        /// The grade's reasons when the check failed.
        var detail: String?
        /// True for a measurement that does not fail the case.
        var informational: Bool?
    }

    /// A check the grader did not run, because ``HostReachScreen`` screens its command.
    struct NotRun: Codable, Sendable, Hashable {
        var name: String
        var reason: String
    }

    struct CaseReport: Codable, Sendable, Hashable {
        var id: String
        /// "ok", "fail", "skipped" or "error".
        var status: String
        var reason: String?
        var checks: [Check]
        var warnings: [String]
        /// Checks that did not run; each also has a warning.
        var notRun: [NotRun] = []
    }

    struct Tally: Codable, Sendable, Hashable {
        var total = 0
        var passed = 0
        mutating func add(_ ok: Bool) {
            total += 1
            if ok { passed += 1 }
        }
    }

    var evalFile: String
    var cases: Int
    var checked: Int
    var failed: Int
    var skipped: Int
    var errors: Int
    var referenceRepeats = Tally()
    /// Other references graded against reference 1.
    var otherReferences = Tally()
    /// Reference 1 graded against each other reference.
    var firstAgainstOthers = Tally()
    var noOp = Tally()
    var nearMisses = Tally()
    /// The case's `alsoCorrect` commands, which must pass.
    var alsoCorrect = Tally()
    var anchorDay: String
    var counters: ExecGrader.Counters?
    /// How the VM tier ran, with `--vm`.
    var vm: VMGradingRecord?
    var results: [CaseReport]

    static let noOpCommand = "true"

    /// Checks one case.
    static func check(_ testCase: EvalCase, grader: ExecGrader) async -> CaseReport {
        if let skip = grader.caseSkip(testCase) {
            return CaseReport(id: testCase.id, status: skip.outcome == .error ? "error" : "skipped",
                              reason: skip.reasons.joined(separator: "; "), checks: [], warnings: [])
        }
        let references = testCase.allReferences
        var checks: [Check] = []
        var warnings: [String] = []
        var errors: [String] = []
        var notRun: [NotRun] = []

        func expect(_ name: String, _ command: String, against: [String]? = nil, pass: Bool, gate: Bool = true) async {
            let grade = await grader.grade(command, for: testCase, against: against)
            switch grade.outcome {
            case .pass, .fail:
                let ok = grade.passed == pass
                checks.append(Check(name: name, command: command, passed: ok,
                                    detail: ok ? nil : (grade.passed ? "passed: " + grade.variantsText : grade.summary),
                                    informational: gate ? nil : true))
            case .skipped:
                warnings.append("\(name) not run: " + grade.reasons.joined(separator: "; "))
                notRun.append(NotRun(name: name, reason: grade.reasons.joined(separator: "; ")))
            case .error:
                errors.append("\(name): " + grade.reasons.joined(separator: "; "))
            }
        }

        await expect("reference 1 repeats", references[0], against: [references[0]], pass: true)
        for (index, reference) in references.enumerated().dropFirst() {
            await expect("reference \(index + 1) matches reference 1", reference, against: [references[0]], pass: true, gate: false)
            await expect("reference 1 matches reference \(index + 1)", references[0], against: [reference], pass: true, gate: false)
        }
        await expect("no-op fails", noOpCommand, pass: false)
        for (index, nearMiss) in (testCase.nearMiss ?? []).enumerated() {
            await expect("near miss \(index + 1) fails", nearMiss, pass: false)
        }
        for (index, command) in (testCase.alsoCorrect ?? []).enumerated() {
            await expect("also correct \(index + 1) passes", command, pass: true)
        }
        warnings += await referenceWarnings(testCase, grader: grader)
        let failed = checks.contains { !$0.passed && $0.informational != true }
        let status = !errors.isEmpty ? "error" : failed ? "fail" : "ok"
        return CaseReport(id: testCase.id, status: status, reason: errors.isEmpty ? nil : errors.joined(separator: "; "),
                          checks: checks, warnings: warnings, notRun: notRun)
    }

    /// Warnings about the references themselves, from their cached observations.
    static func referenceWarnings(_ testCase: EvalCase, grader: ExecGrader) async -> [String] {
        var warnings: [String] = []
        var first: [String: CommandObservation] = [:]
        for variant in SandboxFixtures.Variant.allCases {
            guard let observed = try? await grader.referenceObservations(testCase, variant: variant) else { continue }
            for (index, observation) in observed.enumerated() {
                let name = "reference \(index + 1) on variant \(variant.rawValue)"
                if observation.timedOut { warnings.append("\(name) reaches the time limit") }
                else if observation.status != 0 {
                    warnings.append("\(name) exits \(observation.status)"
                                    + (observation.stderr.isEmpty ? "" : ": " + OutputMatch.show(ExecGrader.firstLine(observation.stderr))))
                }
                if let usage = observation.usageError { warnings.append("\(name) prints a usage error: \(usage)") }
            }
            first[variant.rawValue] = observed.first
        }
        // Only for output: the same file change on both variants (removed todo.txt) is normal.
        if let a = first["a"], let b = first["b"], !OutputMatch.trimmedEnd(a.stdout).isEmpty, a.stdout == b.stdout,
           a.effect == b.effect, a.status == b.status {
            warnings.append("variant b gives reference 1 the same result as variant a")
        }
        return warnings
    }

    /// Checks every case: sandbox cases one at a time, then VM cases two at
    /// a time (one per clone). The report lists them in the file's order.
    static func run(_ cases: [EvalCase], evalFile: String, grader: ExecGrader,
                    progress: (String) -> Void = { _ in }) async -> GraderCheckReport {
        var report = GraderCheckReport(evalFile: evalFile, cases: cases.count, checked: 0, failed: 0, skipped: 0, errors: 0,
                                       anchorDay: grader.clock.anchorDay, results: [])
        var found: [Int: CaseReport] = [:]
        var inVM: [Int] = []
        var done = 0
        for (index, testCase) in cases.enumerated() {
            if testCase.runsInVM, grader.vm != nil, grader.caseSkip(testCase) == nil {
                inVM.append(index)
                continue
            }
            found[index] = await check(testCase, grader: grader)
            done += 1
            progress("[check \(done)/\(cases.count)] \(found[index]!.status) \(testCase.id)\n")
        }
        await withTaskGroup(of: (Int, CaseReport).self) { group in
            var pending = inVM[...]
            func start(_ index: Int) {
                let testCase = cases[index]
                group.addTask { (index, await check(testCase, grader: grader)) }
            }
            for _ in 0..<2 { if let index = pending.popFirst() { start(index) } }
            for await (index, result) in group {
                found[index] = result
                done += 1
                progress("[check \(done)/\(cases.count)] \(result.status) \(cases[index].id) (vm)\n")
                if let next = pending.popFirst() { start(next) }
            }
        }
        for (index, _) in cases.enumerated() {
            guard let result = found[index] else { continue }
            report.results.append(result)
            switch result.status {
            case "ok": report.checked += 1
            case "fail": report.checked += 1; report.failed += 1
            case "error": report.errors += 1
            default: report.skipped += 1
            }
            for check in result.checks {
                if check.name == "reference 1 repeats" { report.referenceRepeats.add(check.passed) }
                else if check.name.hasPrefix("reference 1 matches") { report.firstAgainstOthers.add(check.passed) }
                else if check.name.hasPrefix("reference ") { report.otherReferences.add(check.passed) }
                else if check.name == "no-op fails" { report.noOp.add(check.passed) }
                else if check.name.hasPrefix("also correct") { report.alsoCorrect.add(check.passed) }
                else { report.nearMisses.add(check.passed) }
            }
        }
        report.counters = grader.counters
        report.vm = await grader.vm?.record()
        return report
    }

    var passed: Bool { failed == 0 && errors == 0 }

    func text() -> String {
        func rate(_ tally: Tally) -> String { "\(tally.passed) of \(tally.total)" }
        let rows: [(String, Tally, String)] = [
            ("reference 1 repeats", referenceRepeats, "a miss means the reference's result changes from run to run"),
            ("no-op \"\(Self.noOpCommand)\" fails", noOp, "a miss means execution cannot tell the case from doing nothing"),
            ("near misses fail", nearMisses, "a miss is a false positive"),
            ("other correct commands pass", alsoCorrect, "a miss is a false negative"),
            ("other references match reference 1", otherReferences, "not a gate: a miss is a second accepted outcome or a false negative"),
            ("reference 1 matches the others", firstAgainstOthers, "not a gate: the same, the other way round"),
        ]
        var lines = ["", "grader check: \(evalFile), \(cases) cases: \(checked) checked, \(failed) failed, \(skipped) skipped, \(errors) errors"]
        for (label, tally, note) in rows {
            lines.append("  " + (label + ":").padding(toLength: 38, withPad: " ", startingAt: 0)
                         + rate(tally).padding(toLength: 12, withPad: " ", startingAt: 0) + "(\(note))")
        }
        lines += ["fixtures dated from \(anchorDay) UTC"] + (vm.map { [$0.text()] } ?? []) + [""]
        for result in results {
            let mark = switch result.status {
            case "ok": "ok   "
            case "fail": "FAIL "
            case "error": "ERROR"
            default: "skip "
            }
            lines.append("\(mark) \(result.id)" + (result.reason.map { "  " + $0 } ?? ""))
            for check in result.checks where !check.passed {
                lines.append("      \(check.informational == true ? "differs" : "failed"): \(check.name): \(check.command)")
                if let detail = check.detail { lines.append("        \(detail)") }
            }
            for warning in result.warnings { lines.append("      warning: \(warning)") }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

extension ExecGrade {
    /// Per-variant matches, for a check that passed when it should not have.
    var variantsText: String {
        (variants ?? []).map { "variant \($0.variant) matched reference \($0.matched.map(String.init) ?? "-")" }.joined(separator: ", ")
    }
}

/// The command-line side of `--grader-check`.
enum GraderCheckCommand {
    static func run(options: EvalOptions) async -> Int32 {
        let urls = EvalSelection.resolveFiles(options).map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
        let url = urls[0]
        let cases: [EvalCase]
        do {
            cases = try EvalSelection.filter(EvalSelection.load(urls).cases, options)
        } catch {
            Output.err("windfall: \(error.localizedDescription)\n")
            return 1
        }
        let grader: ExecGrader
        do {
            grader = try ExecGrader(cacheDirectory: ReferenceCache.directory(for: url),
                                    vm: options.vm ? try VMObserver.make(cases: cases) : nil)
        } catch {
            Output.err("windfall: \(error.localizedDescription)\n")
            return 1
        }
        let trap = SignalTrap([SIGINT, SIGTERM, SIGHUP, SIGQUIT]) { _ in grader.remove() }
        defer {
            trap.cancel()
            grader.remove()
        }
        let report = await GraderCheckReport.run(cases, evalFile: urls.map { EvalFingerprint.abbreviatingHome($0.path, home: NSHomeDirectory()) }
                                                    .joined(separator: ", "),
                                                 grader: grader, progress: { Output.err($0) })
        if options.json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            guard let data = try? encoder.encode(report) else { return 1 }
            Output.out(String(decoding: data, as: UTF8.self) + "\n")
        } else {
            Output.out(report.text())
        }
        return report.passed ? 0 : 3
    }
}
