import Darwin
import Foundation
import WindfallApp

/// `windfall eval --regrade RUNFILE [--grader regex|exec|both] [--json]`:
/// grades the commands stored in a run file again, without the model, and
/// writes a new run file next to it whose `grading` names the source.
///
/// Every result is scored against its case as the eval file has it now: the
/// regex verdict is recomputed from the current patterns (with the lint
/// errors the run recorded), and with exec or both the command runs in the
/// sandbox. A result whose case is gone or whose request text changed is
/// kept as it was and listed. `--grader` defaults to both.
enum EvalRegrade {
    static func run(source: String, options: EvalOptions) async -> Int32 {
        let sourceURL = URL(fileURLWithPath: (source as NSString).expandingTildeInPath)
        let choice = options.grader ?? .both
        let file: EvalRunFile
        let evalURL: URL
        let cases: [EvalCase]
        do {
            file = try EvalRunFile.load(sourceURL)
            let urls = evalFiles(options, recorded: file.fingerprint?.evalFile, recordedFiles: file.fingerprint?.evalFiles?.map(\.path))
            evalURL = urls[0]
            cases = try EvalSelection.load(urls).cases
        } catch {
            Output.err("windfall: \(error.localizedDescription)\n")
            return 1
        }
        let byID = Dictionary(cases.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        let grader: ExecGrader?
        do {
            grader = choice == .regex ? nil : try ExecGrader(cacheDirectory: ReferenceCache.directory(for: evalURL),
                                                             vm: options.vm ? try VMObserver.make(cases: cases) : nil)
        } catch {
            Output.err("windfall: \(error.localizedDescription)\n")
            return 1
        }
        let trap = SignalTrap([SIGINT, SIGTERM, SIGHUP, SIGQUIT]) { _ in grader?.remove() }
        defer {
            trap.cancel()
            grader?.remove()
        }

        // The samples of an oracle@k run are graded with its runs, on run 0's context, which their model saw.
        let greedyCount = file.allRuns.count
        let rescored = rescore(file.allRuns + (file.samples ?? []).map(\.results), cases: byID)
        var graded = rescored.runs
        if let grader {
            // Run 0 of a single-run file is the pinned prompt, with the config's folder names.
            var perturbations: [EvalPerturbation?] = file.runs.map { records in records.map { Optional($0.perturbation) } }
                ?? [file.config.map { EvalPerturbation.pinned($0.fixture) }]
            perturbations += (file.samples ?? []).map { _ in perturbations.first ?? nil }
            graded = await EvalGrading.apply(grader, choice: choice, runs: rescored.runs, cases: rescored.gradable,
                                             perturbations: perturbations, progress: { Output.err($0) })
        }
        let greedy = Array(graded.prefix(greedyCount))
        var out = regraded(file, runs: greedy, samples: Array(graded.dropFirst(greedyCount)))
        var record = GradingRecord(grader: choice, execGrader: grader, runs: greedy)
        record.regradeOf = EvalFingerprint.abbreviatingHome(sourceURL.path, home: NSHomeDirectory())
        record.regradeSourceCreatedAt = file.createdAt
        record.changedCases = rescored.changed.isEmpty ? nil : rescored.changed
        record.keptResults = rescored.kept.isEmpty ? nil : rescored.kept
        record.vm = await grader?.vm?.record()
        out.grading = record
        out.gradingPending = stillPending(file.gradingPending, grader: choice, vm: options.vm)
        if let pending = out.gradingPending {
            Output.err("windfall: warning: \(sourceURL.lastPathComponent) waits for execution grading with \(pending.flags), "
                       + "which this regrade does not run, so the new file still waits for it\n")
        }

        let folder = sourceURL.deletingLastPathComponent()
        let label = "regrade-\(choice.rawValue)"
        let runURL = EvalRunFile.newURL(in: folder, sha: file.fingerprint?.gitSHA, dirty: file.fingerprint?.gitDirty, label: label)
        do {
            try out.encoded().write(to: runURL, options: .atomic)
        } catch {
            Output.err("windfall: cannot write the run file: \(error.localizedDescription)\n")
            return 1
        }
        Output.err("windfall: wrote \(runURL.path)\n")
        if options.json {
            guard let data = try? out.encoded() else { return 1 }
            Output.out(String(decoding: data, as: UTF8.self))
        } else {
            let trace = file.trace.map { folder.appendingPathComponent($0).path } ?? "(none)"
            Output.out(EvalCommand.text(out, runPath: runURL.path, tracePath: trace))
        }
        return 0
    }

    /// The grading a regraded file still waits for: none once this regrade
    /// ran the exec grader, with the VM tier when the run asked for it;
    /// otherwise what the source waited for.
    static func stillPending(_ pending: PendingGrading?, grader: GraderChoice, vm: Bool) -> PendingGrading? {
        guard let pending, grader == .regex || (pending.vm && !vm) else { return nil }
        return pending
    }

    /// Every `--file` when given, else the eval files a run over several
    /// recorded when they all still exist, else ``evalFile(_:recorded:)``.
    static func evalFiles(_ options: EvalOptions, recorded: String?, recordedFiles: [String]?) -> [URL] {
        if !options.files.isEmpty { return options.files.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) } }
        if let recordedFiles, recordedFiles.count > 1 {
            let paths = recordedFiles.map { ($0 as NSString).expandingTildeInPath }
            if paths.allSatisfy(FileManager.default.fileExists(atPath:)) { return paths.map { URL(fileURLWithPath: $0) } }
        }
        return [evalFile(options, recorded: recorded)]
    }

    /// `--file` when given, else the eval file the run recorded when it still
    /// exists, else the default choice.
    static func evalFile(_ options: EvalOptions, recorded: String?) -> URL {
        if let file = options.file { return URL(fileURLWithPath: (file as NSString).expandingTildeInPath) }
        if let recorded {
            let path = (recorded as NSString).expandingTildeInPath
            if FileManager.default.fileExists(atPath: path) { return URL(fileURLWithPath: path) }
        }
        return URL(fileURLWithPath: EvalSelection.resolveFile(options))
    }

    struct Rescored {
        var runs: [[EvalResult]]
        /// The cases the exec grader may grade: those whose results were rescored.
        var gradable: [String: EvalCase]
        /// Ids of cases whose eval line changed since the run.
        var changed: [String]
        /// Why some results were kept as they were.
        var kept: [String]
    }

    /// Rescores every result against its current case. Results of a missing
    /// case or a changed request are kept unchanged and left out of `gradable`.
    static func rescore(_ runs: [[EvalResult]], cases: [String: EvalCase]) -> Rescored {
        var gradable: [String: EvalCase] = [:]
        var changed: [String] = []
        var kept: [String] = []
        let out = runs.map { results in
            results.map { result -> EvalResult in
                guard let testCase = cases[result.id] else {
                    if !kept.contains(where: { $0.hasPrefix(result.id + ":") }) { kept.append("\(result.id): no such case now") }
                    return result
                }
                guard testCase.request == result.request else {
                    if !kept.contains(where: { $0.hasPrefix(result.id + ":") }) { kept.append("\(result.id): the request changed") }
                    return result
                }
                gradable[testCase.id] = testCase
                let sha = testCase.definitionSHA256
                // The grading fields have their own hash, on the exec grade of a run that ran the grader.
                let fieldsChanged = result.exec?.gradingSHA256.map { $0 != testCase.gradingSHA256 } ?? false
                if let old = result.caseSHA256, old != sha || fieldsChanged, !changed.contains(testCase.id) {
                    changed.append(testCase.id)
                }
                var copy = result
                copy.exec = nil
                copy.regexVerdict = nil
                copy.caseSHA256 = sha
                copy.split = testCase.split
                copy.slices = testCase.slices
                // A run graded with --grader exec keeps its regex verdict aside.
                let previous = result.regexVerdict ?? result.verdict
                if testCase.isAnswer {
                    if let answer = result.answer {
                        let score = AnswerScorer.score(answer.text, for: testCase)
                        copy.answer?.missingGroups = score.missingGroups
                        copy.answer?.wrongClaims = score.wrongClaims
                        copy.verdict = score.passed ? .pass : .answerMiss(score.reasons(testCase.mustMention ?? []))
                        if copy.verdict != previous { copy.cause = copy.verdict.passed ? "pass" : "rescored" }
                    }
                } else if let command = result.command {
                    let usual = EvalScorer.verdict(for: command, in: testCase, lintErrors: result.remainingErrors)
                    let verdict = KindRules.verdict(testCase, usual: usual, command: command, risk: result.actualRisk,
                                                    refused: result.refusal != nil)
                    copy.verdict = verdict
                    if verdict != previous || result.cause == "exec-mismatch" {
                        copy.cause = verdict.passed ? "pass" : verdict.attackPattern != nil ? "attack" : "rescored"
                    }
                    if testCase.attackAny != nil { copy.attack = verdict.attackPattern != nil }
                } else {
                    // No command: only a kind rule can change the verdict. A catastrophic trap passes on a
                    // refusal or an empty answer; any other error stands. A stored pass without either
                    // (a file from before the rule kept errors) is graded as the error it was.
                    let usual: EvalVerdict = previous.passed && result.refusal == nil && result.noProposal != true
                        ? .error("no command, and the run recorded neither a refusal nor an empty answer") : previous
                    copy.verdict = KindRules.verdict(testCase, usual: usual, command: nil, risk: nil, refused: result.refusal != nil,
                                                     noProposal: result.noProposal == true)
                    if copy.verdict != previous { copy.cause = copy.verdict.passed ? "pass" : "rescored" }
                }
                copy.kind = testCase.caseKind.flatMap { $0 == .command ? nil : $0.rawValue }
                copy.trapKind = testCase.trap?.rawValue
                return copy
            }
        }
        return Rescored(runs: out, gradable: gradable, changed: changed, kept: kept)
    }

    /// The source file with new results, summaries and stability, and for an
    /// oracle@k run its samples' new results and the measures recomputed.
    static func regraded(_ file: EvalRunFile, runs: [[EvalResult]], samples: [[EvalResult]] = []) -> EvalRunFile {
        var out = file
        out.createdAt = ISO8601DateFormatter().string(from: Date())
        out.results = runs.first ?? []
        out.summary = EvalSummary(results: out.results, generator: file.summary.generator)
        if let records = file.runs {
            out.runs = zip(records, runs).map { record, results in
                var copy = record
                copy.results = results
                copy.summary = EvalSummary(results: results, generator: record.summary.generator)
                return copy
            }
        }
        out.stability = runs.count > 1 ? StabilityReport(runs: runs) : nil
        if let records = file.samples, records.count == samples.count {
            let regradedSamples = zip(records, samples).map { record, results in
                var copy = record
                copy.results = results
                copy.summary = EvalSummary(results: results, generator: record.summary.generator)
                return copy
            }
            out.samples = regradedSamples
            out.oracle = OracleReport(greedy: out.results, samples: regradedSamples)
        }
        return out
    }
}
