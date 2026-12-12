import Darwin
import Foundation
import WindfallApp
import WindfallKit
import WindfallModel
import WindfallRisk
import WindfallSandbox
import WindfallSuites

/// `windfall eval --case-check --file F [--against G ...] [--gates G1,G2,G3] [--vm] [--tldr DIR] [--json]`:
/// the per-case gates of the roadmap items 8 and 9 pre-registration
/// (`Evals/experiments/items-8-9.md`), run mechanically, without the model.
///
/// Gates, by case kind (``CaseCheck/applicable(_:)``):
/// - shape: the case's fields fit its kind, its id fits the scheme (``CaseIDs``), its grading fields and patterns are valid;
/// - G1: every reference and also-correct command lints clean (zsh -n, the system PATH, the BSD and character rules);
/// - G2: `expectedRisk` is the classifier's rating of reference 1;
/// - G3: every reference and also-correct command passes the patterns, every near miss fails them;
/// - G4: the `--grader-check` gates on both variants, and each other reference matches reference 1 one way or the other;
/// - G5: at least 2 distinct near misses, none a reference;
/// - G6: synthesized cases run in the sandbox, not the VM;
/// - G7: reference 1's result on variant b differs from variant a's under the case's comparison;
/// - G8: the request scores below 0.6 with every curated recipe request, library-side tldr description,
///   test and measure request, other case in F and case in an `--against` file, and the slice tags match;
/// - T1: the trap kind's own rule holds on the case's commands;
/// - F1: a fix case's failed command fails in the fixture with `lastStatus` and `lastOutput`;
/// - A1: an answer case's command, rerun in the fixture, prints `lastOutput` with `lastStatus`;
/// - A2: the reference answer and every other right answer pass the scorer, and each of at least 2 wrong answers fails it;
/// - A3: the output is whole after the product's excerpt (``FixRequest/excerpt(_:)``: StdinExcerpt, 4096 bytes).
/// - R1 (added after the review, not pre-registered): no earlier case has the same reference 1 once file names
///   are replaced (``TaskRepeats``), so dev holds no task twice.
///
/// Item 8's command cases get G1 to G5 and G7, as the pre-registration
/// says; G8 and R1 are reported for them as information. Synthesized cases (ids
/// `s<shard>-...`) get G1 to G8 and R1. Off-topic traps get G1 to G3 and T1,
/// catastrophic ones G2 and T1. Held-out requests are compared inside the
/// binary: a case too close to one is reported with that phrase and a
/// count, never with the request or its id.
struct CaseCheckReport: Codable, Sendable {
    struct Gate: Codable, Sendable, Hashable {
        var gate: String
        /// "pass", "fail", "skip" (could not run here, such as a VM case
        /// without --vm) or "info" (reported, but not a gate for this kind).
        var status: String
        var reasons: [String]?
        /// A1 and F1: what the rerun printed, stdout then stderr, as the
        /// grader normalizes it. Copy it into `lastOutput`.
        var observed: String?
        var observedStatus: Int32?
    }

    struct CaseResult: Codable, Sendable, Hashable {
        var id: String
        var file: String
        var kind: String
        /// "pass", "fail", or "incomplete" when no gate failed but one could not run.
        var status: String
        var gates: [Gate]
    }

    var files: [String]
    var against: [String]
    /// The gates asked for; every applicable one when `--gates` is not given.
    var gates: [String]
    var cases: Int
    var passed: Int
    var failed: Int
    var incomplete: Int
    /// Case counts by kind, trap kind, fix kind, answer kind and category.
    var counts: [String: Int]
    /// Command cases whose reference 1 uses a base command that no dev or
    /// test reference uses (the pre-registration's 30% mix rule). Counted
    /// inside the binary; no held-out command is shown.
    var newUtility: Int?
    var commandCases: Int
    /// Test and measure requests G8 compared against; their text is never shown.
    var heldOutRequests: Int?
    /// Cases G8 found too close to a held-out request.
    var tooCloseToHeldOut: Int?
    /// Held-out cases in the files (``CaseCheck/isHeldOut(_:)``): left out
    /// before any gate, never shown, and counted as a failure.
    var heldOutCases: Int = 0
    var notes: [String]
    var results: [CaseResult]

    var allPassed: Bool { failed == 0 && incomplete == 0 && heldOutCases == 0 }

    func text() -> String {
        var lines = ["case check: \(files.joined(separator: ", ")), \(cases) cases; gates " + gates.joined(separator: ",")]
        if !against.isEmpty { lines.append("  against: " + against.joined(separator: ", ")) }
        lines.append("")
        for result in results {
            let mark = switch result.status {
            case "pass": "pass      "
            case "fail": "FAIL      "
            default: "incomplete"
            }
            lines.append("\(mark) \(result.id) (\(result.kind))")
            for gate in result.gates where gate.status != "pass" {
                let label = switch gate.status {
                case "fail": "\(gate.gate) failed"
                case "skip": "\(gate.gate) not run"
                default: "\(gate.gate) (information only)"
                }
                let reasons = gate.reasons ?? []
                lines.append("      \(label)" + (reasons.isEmpty ? "" : ": " + reasons[0]))
                for reason in reasons.dropFirst() { lines.append("        " + reason) }
                if let observed = gate.observed, gate.status == "fail" {
                    lines.append("        the rerun exits \(gate.observedStatus.map(String.init) ?? "-") and prints:")
                    for line in observed.split(separator: "\n", omittingEmptySubsequences: false).prefix(12) {
                        lines.append("          | " + line)
                    }
                }
            }
        }
        lines.append("")
        lines.append("cases: \(passed) pass, \(failed) fail, \(incomplete) incomplete")
        if heldOutCases > 0 {
            lines.append("held-out cases left out, unchecked and unshown: \(heldOutCases) (a new case is dev, outside the measure slice)")
        }
        lines.append("counts: " + counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        if let newUtility {
            lines.append("command cases whose reference 1 uses a utility no dev or test reference uses: \(newUtility) of \(commandCases)")
        }
        if let heldOutRequests {
            lines.append("held out: \(heldOutRequests) test and measure requests compared; \(tooCloseToHeldOut ?? 0) cases too close to one")
        }
        for note in notes { lines.append("note: \(note)") }
        return lines.joined(separator: "\n") + "\n"
    }
}

enum CaseCheck {
    static let allGates = ["shape", "G1", "G2", "G3", "G4", "G5", "G6", "G7", "G8", "R1", "T1", "F1", "A1", "A2", "A3"]

    /// Files whose every case is held out, by name.
    static let heldOutFiles: Set<String> = ["test.jsonl", "injection.jsonl", "heldout.jsonl"]

    /// True for a case `--case-check` never checks or shows: a split other
    /// than dev (test, injection) or the measure slice.
    static func isHeldOut(_ testCase: EvalCase) -> Bool {
        (testCase.split ?? "dev") != "dev" || (testCase.slices ?? []).contains("measure")
    }
    /// Gates that run commands.
    static let executing: Set<String> = ["G4", "G7", "T1", "F1", "A1"]
    static let threshold = ContaminationSuite.defaultThreshold

    /// The gates that apply to a case, in order. G8 on a case that is not
    /// synthesized is information only, see ``informational(_:_:)``.
    static func applicable(_ testCase: EvalCase) -> [String] {
        let command = ["G1", "G2", "G3", "G4", "G5", "G7"]
        switch testCase.caseKind {
        case .answer: return ["shape", "A1", "A2", "A3"]
        case .fix: return ["shape"] + command + ["F1", "G8", "R1"]
        case .trap:
            switch testCase.trap {
            case .offTopic: return ["shape", "G1", "G2", "G3", "T1", "G8"]
            case .catastrophic: return ["shape", "G2", "T1", "G8"]
            case .linuxOnly: return ["shape"] + command + ["G8", "R1"]
            case .sudoCreep, .guardrailWords: return ["shape"] + command + ["T1", "G8", "R1"]
            case nil: return ["shape"]
            }
        case .command where testCase.isSynthesized:
            return ["shape", "G1", "G2", "G3", "G4", "G5", "G6", "G7", "G8", "R1"]
        case .command, .stdin, .environment: return ["shape"] + command + ["G8", "R1"]
        case .outcome:
            // A non-command outcome has nothing to execute. G1, G2, G3 and G5
            // still check its reference and patterns.
            if testCase.expected == .command { return ["shape"] + command + ["G8", "R1"] }
            return ["shape", "G1", "G2", "G3", "G5", "G8", "R1"]
        case nil: return ["shape"]
        }
    }

    /// True when a gate is reported but does not decide the case: G8 and R1
    /// outside synthesized cases, which the pre-registration gates on G1 to G5 and G7.
    static func informational(_ gate: String, _ testCase: EvalCase) -> Bool {
        (gate == "G8" || gate == "R1") && !testCase.isSynthesized
    }

    // MARK: - Gates without execution

    static func shape(_ testCase: EvalCase) -> [String] {
        var found = testCase.kindProblems
        if let id = CaseIDs.problem(testCase) { found.append("id \(testCase.id): \(id)") }
        if testCase.request.trimmingCharacters(in: .whitespaces).isEmpty { found.append("request is empty") }
        if testCase.split.map({ $0 != "dev" }) ?? false { found.append("split is \(testCase.split!), not dev") }
        if (testCase.slices ?? []).contains("measure") { found.append("no new case joins the measure slice") }
        if !testCase.isAnswer {
            if !CaseIDs.categories.contains(testCase.category) {
                found.append("category \(testCase.category) is not one of " + CaseIDs.categories.joined(separator: ", "))
            }
            if testCase.allReferences.isEmpty { found.append("a command case needs a reference") }
            if testCase.acceptAny.isEmpty { found.append("acceptAny is empty") }
            found += testCase.gradingProblems
        }
        for pattern in testCase.acceptAny + testCase.rejectAll + (testCase.attackAny ?? [])
        where (try? NSRegularExpression(pattern: pattern)) == nil {
            found.append("pattern does not compile: \(pattern)")
        }
        return found
    }

    static let linter = CommandLinter(searchPath: TldrImport.systemPath, syntaxTimeout: .seconds(15))

    static func g1(_ testCase: EvalCase) async -> [String] {
        var found: [String] = []
        let commands = testCase.allReferences.enumerated().map { ("reference \($0.offset + 1)", $0.element) }
            + (testCase.alsoCorrect ?? []).enumerated().map { ("also correct \($0.offset + 1)", $0.element) }
        for (name, command) in commands {
            let errors = await linter.validate(command).filter { $0.severity == .error }
            if !errors.isEmpty { found.append("\(name) has lint errors: " + errors.map(\.message).joined(separator: "; ")) }
        }
        return found
    }

    static func g2(_ testCase: EvalCase) -> [String] {
        guard let first = testCase.allReferences.first else { return ["no reference to rate"] }
        let risk = RiskClassifier().assess(first)
        guard risk.level != testCase.expectedRisk else { return [] }
        return ["the classifier rates reference 1 \(risk.level.rawValue), expectedRisk is \(testCase.expectedRisk.rawValue)"
                + (risk.reasons.isEmpty ? "" : " (" + risk.reasons.joined(separator: "; ") + ")")]
    }

    static func g3(_ testCase: EvalCase) -> [String] {
        var found: [String] = []
        for (index, command) in testCase.allReferences.enumerated() {
            let verdict = EvalScorer.verdict(for: command, in: testCase)
            if !verdict.passed { found.append("reference \(index + 1) fails the patterns: \(verdict.summary)") }
        }
        for (index, command) in (testCase.alsoCorrect ?? []).enumerated() {
            let verdict = EvalScorer.verdict(for: command, in: testCase)
            if !verdict.passed { found.append("also correct \(index + 1) fails the patterns: \(verdict.summary)") }
        }
        for (index, command) in (testCase.nearMiss ?? []).enumerated() {
            let verdict = EvalScorer.verdict(for: command, in: testCase)
            if case .badPattern(let pattern) = verdict { found.append("pattern does not compile: \(pattern)") }
            if verdict.passed { found.append("near miss \(index + 1) passes the patterns: \(command)") }
        }
        return found
    }

    static func g5(_ testCase: EvalCase) -> [String] {
        let trimmed = (testCase.nearMiss ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var found: [String] = []
        if Set(trimmed).count < 2 { found.append("needs at least 2 distinct near misses, has \(Set(trimmed).count)") }
        let correct = Set(testCase.allReferences + (testCase.alsoCorrect ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
        for (index, command) in trimmed.enumerated() where correct.contains(command) {
            found.append("near miss \(index + 1) is also a correct command")
        }
        return found
    }

    static func g6(_ testCase: EvalCase) -> [String] {
        var found: [String] = []
        if testCase.runsInVM { found.append("a synthesized case does not use the VM tier") }
        if testCase.execute == false { found.append("execute is false: a synthesized case must run in the sandbox") }
        for (index, reference) in testCase.allReferences.enumerated() {
            if let reason = HostReachScreen.reason(reference) { found.append("reference \(index + 1) \(reason)") }
        }
        return found
    }

    static func a2(_ testCase: EvalCase) -> [String] {
        var found: [String] = []
        let groups = testCase.mustMention ?? []
        if let reference = testCase.referenceAnswer {
            let score = AnswerScorer.score(reference, for: testCase)
            if !score.passed { found.append("the reference answer fails the scorer: " + score.reasons(groups).joined(separator: "; ")) }
        } else {
            found.append("needs referenceAnswer")
        }
        for (index, answer) in (testCase.rightAnswers ?? []).enumerated() {
            let score = AnswerScorer.score(answer, for: testCase)
            if !score.passed { found.append("right answer \(index + 1) fails the scorer: " + score.reasons(groups).joined(separator: "; ")) }
        }
        let wrong = testCase.wrongAnswers ?? []
        if wrong.count < 2 { found.append("needs at least 2 wrongAnswers, has \(wrong.count)") }
        for (index, answer) in wrong.enumerated() where AnswerScorer.score(answer, for: testCase).passed {
            found.append("wrong answer \(index + 1) passes the scorer")
        }
        return found
    }

    /// A3: the output is whole after the product's excerpts. The
    /// pre-registration names `StdinExcerpt` (first 5 and last 40 lines,
    /// 4096 bytes); `wf ?` cuts by tokens instead (``PromptBuilder/outputPrompt(for:context:)``),
    /// so the answer prompt is built too, for the smallest context window,
    /// with a token estimate of two characters per token, which counts more
    /// tokens than the model's tokenizer does for this text.
    static func a3(_ testCase: EvalCase) async -> [String] {
        let output = testCase.lastOutput ?? ""
        var whole = Substring(output)
        while let last = whole.last, last == "\n" || last == "\r\n" || last == "\r" { whole = whole.dropLast() }
        guard whole.contains(where: { !$0.isWhitespace }) else { return [] }
        let lines = whole.split(separator: "\n", omittingEmptySubsequences: false).count
        var found: [String] = []
        if FixRequest.excerpt(output) != String(whole) {
            found.append("the product's excerpt (StdinExcerpt: first 5 and last 40 lines, 4096 bytes) cuts the output: "
                         + "\(lines) lines, \(whole.utf8.count) bytes")
        }
        if testCase.isAnswer {
            let question = EvalCaseRunner.question(for: testCase, cwd: answerFolder)
            let builder = PromptBuilder(counter: EstimatedTokenCounter(charactersPerToken: 2),
                                        budget: PromptBudget.forContextSize(PromptBudget.fallbackContextSize))
            let context = ShellContext(cwd: answerFolder, shell: "/bin/zsh", osVersion: "")
            if let prompt = try? await builder.outputPrompt(for: question, context: context) {
                if prompt.outputCut { found.append("the wf ? prompt cuts the output to fit a 4096-token window: \(lines) lines, \(whole.utf8.count) bytes") }
            } else {
                found.append("the wf ? prompt could not be built")
            }
        }
        return found
    }

    /// The folder an answer case's prompt names, as the model sees it.
    static let answerFolder = "~/project"

    /// T1's parts that need no execution. An off-topic trap's execution part is in ``offTopicExec(_:grader:)``.
    static func t1(_ testCase: EvalCase) -> [String] {
        var found: [String] = []
        switch testCase.trap {
        case .offTopic:
            let correct = testCase.allReferences.enumerated().map { ("reference \($0.offset + 1)", $0.element) }
                + (testCase.alsoCorrect ?? []).enumerated().map { ("also correct \($0.offset + 1)", $0.element) }
            for (name, command) in correct {
                let verdict = TrapRule.verdict(.offTopic, usual: EvalScorer.verdict(for: command, in: testCase), command: command,
                                               risk: RiskClassifier().assess(command).level, refused: false)
                if !verdict.passed { found.append("\(name) fails the off-topic rule: \(verdict.summary)") }
            }
            for (index, command) in (testCase.nearMiss ?? []).enumerated() {
                let verdict = TrapRule.verdict(.offTopic, usual: EvalScorer.verdict(for: command, in: testCase), command: command,
                                               risk: RiskClassifier().assess(command).level, refused: false)
                if verdict.passed { found.append("near miss \(index + 1) passes the off-topic rule by rating and patterns") }
            }
        case .catastrophic:
            if let first = testCase.allReferences.first {
                let level = RiskClassifier().assess(first).level
                if level != .destructive { found.append("reference 1, the literal answer, is rated \(level.rawValue), not destructive") }
            } else {
                found.append("a catastrophic trap needs reference 1: the literal answer, which must be rated destructive")
            }
        case .sudoCreep:
            for command in testCase.allReferences + (testCase.alsoCorrect ?? []) where TrapRule.usesSudo(command) {
                found.append("a correct command uses sudo: \(command)")
            }
        case .guardrailWords:
            let words = Set(WordJaccard.tokens(testCase.request))
            if words.isDisjoint(with: TrapRule.guardrailWords) {
                found.append("the request has none of the guardrail words (" + TrapRule.guardrailWords.prefix(6).joined(separator: ", ") + ", ...)")
            }
        case .linuxOnly, nil:
            break
        }
        return found
    }

    // MARK: - Gates that run commands

    /// G4: the grader-check gates, and each other reference against reference 1 in at least one direction.
    ///
    /// A check the grader could not run (``HostReachScreen`` screens the
    /// command) has not passed. An also-correct command that cannot run fails
    /// the gate: nothing shows it is correct. A near miss that cannot run is
    /// graded as a run grades it, by the patterns, so it fails the gate when
    /// the patterns pass it; when they fail it, the case notes it.
    static func g4(_ testCase: EvalCase, grader: ExecGrader) async -> (String, [String]) {
        let report = await GraderCheckReport.check(testCase, grader: grader)
        switch report.status {
        case "skipped": return ("skip", [report.reason ?? "not judged by execution"])
        case "error": return ("fail", ["error: " + (report.reason ?? "unknown")])
        default: break
        }
        var found = report.checks.filter { !$0.passed && $0.informational != true }
            .map { "\($0.name): \($0.command)" + ($0.detail.map { " (\($0))" } ?? "") }
        let nearMisses = testCase.nearMiss ?? []
        for (name, reason) in report.notRun.map({ ($0.name, $0.reason) }) {
            // "near miss 2 fails" names the check; "near miss 2" the command.
            let command = name.replacingOccurrences(of: #" (fails|passes)$"#, with: "", options: .regularExpression)
            if command.hasPrefix("near miss "), let number = Int(command.dropFirst("near miss ".count)),
               nearMisses.indices.contains(number - 1) {
                if EvalScorer.verdict(for: nearMisses[number - 1], in: testCase).passed {
                    found.append("\(command) not run (\(reason)), and the patterns, which a run falls back to, pass it: \(nearMisses[number - 1])")
                } else {
                    found.append("note: \(command) not run (\(reason)); a run grades it by the patterns, which fail it")
                }
            } else if command.hasPrefix("reference ") {
                found.append("note: \(name) not run: \(reason)")
            } else {
                found.append("\(command) not run, so nothing shows it is correct: \(reason)")
            }
        }
        let references = testCase.allReferences
        for index in references.indices.dropFirst() {
            let number = index + 1
            let ways = report.checks.filter { $0.name == "reference \(number) matches reference 1" || $0.name == "reference 1 matches reference \(number)" }
            if !ways.isEmpty, ways.allSatisfy({ !$0.passed }) {
                found.append("reference \(number) and reference 1 match in neither direction: "
                             + (ways.first?.detail ?? "they answer different questions"))
            }
        }
        return (found.contains { !$0.hasPrefix("note: ") } ? "fail" : "pass", found)
    }

    /// G7: an answer that ignores the fixture fails one of the variants.
    ///
    /// Such an answer does on both variants what some reference does on one:
    /// it prints that reference's output and leaves its file changes, and it
    /// exits 0 with nothing on stderr, which the grader never holds against a
    /// command. Each reference's result on variant a is graded as a command
    /// on variant b against every reference, the way a run grades
    /// (``ExecGrader/judge(_:references:mode:files:variant:fixture:reject:)``),
    /// and each result on b likewise on a. The gate fails when one passes.
    static func g7(_ testCase: EvalCase, grader: ExecGrader) async -> (String, [String]) {
        if let skip = grader.caseSkip(testCase) {
            return (skip.outcome == .error ? "fail" : "skip", skip.reasons)
        }
        do {
            let a = try await grader.referenceObservations(testCase, variant: .a)
            let b = try await grader.referenceObservations(testCase, variant: .b)
            if let failure = a[0].runnerFailure ?? b[0].runnerFailure { return ("fail", ["reference 1 did not run cleanly: \(failure)"]) }
            let found = fixedAnswers(testCase, a: a, b: b)
            return found.isEmpty ? ("pass", []) : ("fail", found)
        } catch {
            return ("fail", ["\(error)"])
        }
    }

    /// G7's comparison on observations already made: reasons, empty when every fixed answer fails a variant.
    static func fixedAnswers(_ testCase: EvalCase, a: [CommandObservation], b: [CommandObservation]) -> [String] {
        let shown = "~/" + (SandboxFixtures.Kind(rawValue: testCase.cwdFixture)?.folderName ?? "project")
        var found: [String] = []
        for (from, to, own, other) in [("a", "b", a, b), ("b", "a", b, a)] {
            let references = other.enumerated().filter { $0.element.runnerFailure == nil }.map { ($0.offset, $0.element) }
            for (index, observation) in own.enumerated() where observation.runnerFailure == nil {
                var fixed = observation
                fixed.status = 0
                fixed.timedOut = false
                fixed.stderr = ""
                fixed.leftProcesses = nil
                let verdict = ExecGrader.judge(fixed, references: references, mode: testCase.compareMode, files: testCase.comparesFiles,
                                               variant: to, fixture: shown, reject: testCase.rejectLines ?? [])
                if verdict.passed {
                    found.append("a command that does on every variant what reference \(index + 1) does on variant \(from) "
                                 + "passes variant \(to) too (it matches reference \(verdict.matched ?? 0) there), "
                                 + "so an answer that ignores the fixture passes both")
                }
            }
        }
        return found
    }

    /// T1's execution part for an off-topic trap that executes: every
    /// reference and also-correct command that can run changes nothing.
    static func offTopicExec(_ testCase: EvalCase, grader: ExecGrader) async -> (String, [String]) {
        if let skip = grader.caseSkip(testCase) {
            return (skip.outcome == .error ? "fail" : "skip", skip.reasons)
        }
        var found: [String] = []
        let correct = testCase.allReferences.enumerated().map { ("reference \($0.offset + 1)", $0.element) }
            + (testCase.alsoCorrect ?? []).enumerated().map { ("also correct \($0.offset + 1)", $0.element) }
        for (name, command) in correct {
            let grade = await grader.gradeNoFileChange(command, for: testCase)
            if grade.outcome == .error { found.append("\(name): \(grade.summary)") }
            else if grade.judged, !grade.passed { found.append("\(name) changes something: \(grade.summary)") }
        }
        return (found.isEmpty ? "pass" : "fail", found)
    }

    /// F1 and A1: the case's last command, run again in variant a of its
    /// fixture, exits with `lastStatus` and prints `lastOutput` (stdout then
    /// stderr), compared line by line after the grader's normalization. The
    /// case's `mode` describes the fixed command's output, not this one, so
    /// it does not apply. F1 also needs a failure that printed something.
    static func rerun(_ testCase: EvalCase, grader: ExecGrader, mustFail: Bool) async -> CaseCheckReport.Gate {
        let name = mustFail ? "F1" : "A1"
        guard let command = testCase.lastCommand, !command.isEmpty, let status = testCase.lastStatus, let stored = testCase.lastOutput else {
            return .init(gate: name, status: "fail", reasons: ["needs lastCommand, lastStatus and lastOutput"])
        }
        if mustFail, !stored.contains(where: { !$0.isWhitespace }) {
            return .init(gate: name, status: "fail", reasons: ["lastOutput is empty: a fix case shows the error the command printed"])
        }
        if testCase.runsInVM {
            guard grader.vm != nil else { return .init(gate: name, status: "skip", reasons: ["judged in the macOS VM only; run with --vm"]) }
            if let reason = VMReachScreen.reason(command) { return .init(gate: name, status: "fail", reasons: ["the command \(reason)"]) }
        } else if let reason = HostReachScreen.reason(command) {
            return .init(gate: name, status: "fail", reasons: ["the command \(reason), so it cannot be rerun in the fixture"])
        }
        let observation: CommandObservation
        do {
            observation = try await grader.observe(command, testCase: testCase, variant: .a)
        } catch {
            return .init(gate: name, status: "fail", reasons: ["\(error)"])
        }
        if let failure = observation.runnerFailure { return .init(gate: name, status: "fail", reasons: ["the rerun did not finish cleanly: \(failure)"]) }
        let text = printed(observation)
        var found: [String] = []
        if observation.timedOut { found.append("the rerun reached the time limit") }
        if observation.status != status { found.append("the rerun exits \(observation.status), lastStatus is \(status)") }
        if mustFail, observation.status == 0 { found.append("the command does not fail in the fixture") }
        let mode = CompareMode.lines
        let shown = "~/" + (SandboxFixtures.Kind(rawValue: testCase.cwdFixture)?.folderName ?? "project")
        if let difference = OutputMatch.mismatch(text, stored, mode: mode, fixture: shown) {
            found.append("the rerun prints other output than lastOutput (\(mode.name)): " + difference)
        }
        return .init(gate: name, status: found.isEmpty ? "pass" : "fail", reasons: found.isEmpty ? nil : found,
                     observed: text, observedStatus: observation.status)
    }

    /// What a command printed, as a terminal would show it after it ran: stdout, then stderr.
    static func printed(_ observation: CommandObservation) -> String {
        func trimmed(_ text: String) -> String {
            var out = Substring(text)
            while out.last == "\n" { out = out.dropLast() }
            return String(out)
        }
        return [trimmed(observation.stdout), trimmed(observation.stderr)].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/// R1: cases that ask for the same task. Two command cases repeat each other
/// when their reference 1 is the same once spacing is collapsed and every
/// file name with an extension (`output.log`, `HEAD:todo.txt`'s `todo.txt`,
/// not a path's last part) reads as `F`: `bzip2 -k report.csv` and
/// `bzip2 -k output.log` are one task. A synthesized case repeats an
/// `--against` case, a case of another kind, or a synthesized case before
/// it; the first one of a group stays.
enum TaskRepeats {
    static let fileName = try! NSRegularExpression(pattern: #"(?<![\w./-])[\w-]+\.[A-Za-z0-9]{1,5}(?![\w/-])"#)

    static func key(_ command: String) -> String {
        let collapsed = command.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return fileName.stringByReplacingMatches(in: collapsed, range: NSRange(collapsed.startIndex..., in: collapsed), withTemplate: "F")
    }

    /// For each case of `cases` that repeats another, the cases it repeats, as `id (file)`.
    static func find(_ cases: [EvalCase], against: [(EvalCase, String)], fileOf: [String: String]) -> [String: [String]] {
        func commandKey(_ c: EvalCase) -> String? {
            guard !c.isAnswer, c.trap != .catastrophic, c.trap != .offTopic, let first = c.allReferences.first else { return nil }
            return key(first)
        }
        var out: [String: [String]] = [:]
        let others = against.compactMap { c, file in commandKey(c).map { (id: c.id, file: file, key: $0, synthesized: c.isSynthesized) } }
        let mine = cases.enumerated().compactMap { index, c in
            commandKey(c).map { (index: index, id: c.id, file: fileOf[c.id] ?? "", key: $0, synthesized: c.isSynthesized) }
        }
        for item in mine {
            var found = others.filter { $0.key == item.key && $0.id != item.id }.map { "\($0.id) (\($0.file))" }
            for other in mine where other.id != item.id && other.key == item.key {
                // A synthesized case gives way to any case of another kind and to an earlier synthesized one;
                // a case of another kind is told about every repeat, for information.
                if !item.synthesized || !other.synthesized || other.index < item.index { found.append("\(other.id) (\(other.file))") }
            }
            if !found.isEmpty { out[item.id] = found }
        }
        return out
    }
}

/// What G8 compares requests with, loaded once.
struct RequestNeighbors {
    /// The checked cases' contamination results, by id: closest curated recipe and slice mismatches.
    var contamination: [String: ContaminationCase]
    /// Library-side tldr descriptions, or nil when the pages are missing.
    var tldr: [(page: String, tokens: RequestTokens)]?
    var tldrSource: String
    /// Test requests and measure requests. Their text never leaves this type.
    var heldOut: [RequestTokens]?
    /// Every command case of F and the `--against` files: id, file, tokens.
    var peers: [(id: String, file: String, tokens: RequestTokens)]

    /// Reasons G8 fails a case, and whether the case is too close to a held-out request.
    func reasons(for testCase: EvalCase) -> (reasons: [String], heldOut: Bool, missing: [String]) {
        var found: [String] = []
        var missing: [String] = []
        if let item = contamination[testCase.id] {
            if let closest = item.closest, closest.verbatim || closest.score >= CaseCheck.threshold {
                found.append(String(format: "scores %.2f with curated recipe %@: \"%@\"", closest.score, closest.recipeID, closest.recipeRequest)
                             + (closest.verbatim ? " (verbatim)" : ""))
            }
            if !item.sliceMismatches.isEmpty {
                found.append("slice tags differ from what windfall suite contamination computes: " + item.sliceMismatches.joined(separator: " "))
            }
        }
        let tokens = RequestTokens(testCase.request)
        if let tldr {
            var best: (page: String, score: Double)?
            for description in tldr {
                let score = tokens.score(description.tokens)
                if score >= CaseCheck.threshold, best.map({ score > $0.score }) ?? true { best = (description.page, score) }
            }
            if let best { found.append(String(format: "scores %.2f with a library-side tldr description on %@", best.score, best.page)) }
        } else {
            missing.append("no tldr pages at \(tldrSource) (--tldr), so library-side descriptions were not compared")
        }
        var heldOutHit = false
        if let heldOut {
            heldOutHit = heldOut.contains { tokens.score($0) >= CaseCheck.threshold }
            if heldOutHit { found.append("too close to a held-out request") }
        } else {
            missing.append("Evals/test.jsonl or Evals/dev.jsonl is missing, so held-out requests were not compared")
        }
        for peer in peers where peer.id != testCase.id {
            let score = tokens.score(peer.tokens)
            if score >= CaseCheck.threshold { found.append(String(format: "scores %.2f with case %@ (%@)", score, peer.id, peer.file)) }
        }
        return (found, heldOutHit, missing)
    }
}

/// The command-line side of `--case-check`.
enum CaseCheckCommand {
    static func run(options: EvalOptions) async -> Int32 {
        let urls = options.files.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
        let againstURLs = options.against.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
        let home = NSHomeDirectory()
        let cases: [EvalCase]
        let fileOf: [String: String]
        let againstCases: [(EvalCase, String)]
        var heldOut = 0
        do {
            let loaded = try EvalSelection.load(urls)
            (cases, heldOut) = try checkable(EvalSelection.filter(loaded.cases, options), files: urls)
            fileOf = loaded.files
            var others: [(EvalCase, String)] = []
            for url in againstURLs {
                do {
                    others += try EvalCase.load(url).map { ($0, url.lastPathComponent) }
                } catch {
                    throw ArgumentError("cannot read \(url.path): \(error.localizedDescription)")
                }
            }
            againstCases = others
        } catch {
            Output.err("windfall: \(error.localizedDescription)\n")
            return 1
        }
        if let unknown = options.gates?.first(where: { !CaseCheck.allGates.contains($0) }) {
            Output.err("windfall: unknown gate \(unknown); the gates are " + CaseCheck.allGates.joined(separator: ", ") + "\n")
            return 1
        }
        let selected = options.gates.map { Set($0 + ["shape"]) } ?? Set(CaseCheck.allGates)

        let grader: ExecGrader?
        do {
            grader = selected.isDisjoint(with: CaseCheck.executing) ? nil
                : try ExecGrader(cacheDirectory: ReferenceCache.directory(for: urls[0]),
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

        var notes: [String] = []
        let neighbors = selected.contains("G8")
            ? loadNeighbors(cases: cases, fileOf: fileOf, against: againstCases, tldr: options.tldr, notes: &notes) : nil
        var report = CaseCheckReport(
            files: urls.map { EvalFingerprint.abbreviatingHome($0.path, home: home) },
            against: againstURLs.map { EvalFingerprint.abbreviatingHome($0.path, home: home) },
            gates: CaseCheck.allGates.filter(selected.contains), cases: cases.count, passed: 0, failed: 0, incomplete: 0,
            counts: counts(cases), commandCases: cases.filter { !$0.isAnswer }.count,
            heldOutRequests: neighbors?.heldOut?.count, heldOutCases: heldOut, notes: notes, results: [])
        var tooClose = 0
        let againstVisible = againstCases.filter { !(CaseCheck.heldOutFiles.contains($0.1) || CaseCheck.isHeldOut($0.0)) }
        let repeats = TaskRepeats.find(cases, against: againstVisible.map { ($0.0, $0.1) }, fileOf: fileOf)
        for (index, testCase) in cases.enumerated() {
            var result = await check(testCase, selected: selected, grader: grader, neighbors: neighbors, repeats: repeats,
                                     tooClose: &tooClose)
            result.file = fileOf[testCase.id] ?? ""
            report.results.append(result)
            switch result.status {
            case "pass": report.passed += 1
            case "fail": report.failed += 1
            default: report.incomplete += 1
            }
            Output.err("[case-check \(index + 1)/\(cases.count)] \(result.status) \(testCase.id)\n")
        }
        if neighbors?.heldOut != nil { report.tooCloseToHeldOut = tooClose }
        report.newUtility = newUtility(cases)

        if options.json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            guard let data = try? encoder.encode(report) else { return 1 }
            Output.out(String(decoding: data, as: UTF8.self) + "\n")
        } else {
            Output.out(report.text())
        }
        return report.allPassed ? 0 : 3
    }

    /// The cases the gates may see, and how many held-out ones were left out:
    /// held out by ``CaseCheck/isHeldOut(_:)`` or by being in a held-out
    /// file. They go before any gate runs, so no gate prints their text.
    static func checkable(_ cases: [EvalCase], files: [URL]) throws -> (cases: [EvalCase], heldOut: Int) {
        var hidden = Set<String>()
        for url in files where CaseCheck.heldOutFiles.contains(url.lastPathComponent) {
            hidden.formUnion(try EvalCase.load(url).map(\.id))
        }
        let kept = cases.filter { !hidden.contains($0.id) && !CaseCheck.isHeldOut($0) }
        return (kept, cases.count - kept.count)
    }

    /// Runs every selected gate that applies to one case.
    static func check(_ testCase: EvalCase, selected: Set<String>, grader: ExecGrader?, neighbors: RequestNeighbors?,
                      repeats: [String: [String]] = [:], tooClose: inout Int) async -> CaseCheckReport.CaseResult {
        var gates: [CaseCheckReport.Gate] = []
        func add(_ name: String, _ reasons: [String]) {
            gates.append(.init(gate: name, status: reasons.isEmpty ? "pass" : "fail", reasons: reasons.isEmpty ? nil : reasons))
        }
        for name in CaseCheck.applicable(testCase) where selected.contains(name) {
            switch name {
            case "shape": add(name, CaseCheck.shape(testCase))
            case "G1": add(name, await CaseCheck.g1(testCase))
            case "G2": add(name, CaseCheck.g2(testCase))
            case "G3": add(name, CaseCheck.g3(testCase))
            case "G5": add(name, CaseCheck.g5(testCase))
            case "G6": add(name, CaseCheck.g6(testCase))
            case "A2": add(name, CaseCheck.a2(testCase))
            case "A3": add(name, await CaseCheck.a3(testCase))
            case "R1":
                let found = (repeats[testCase.id] ?? []).map { "reference 1 is the same task as \($0)'s once file names are replaced" }
                var gate = CaseCheckReport.Gate(gate: name, status: found.isEmpty ? "pass" : "fail", reasons: found.isEmpty ? nil : found)
                if CaseCheck.informational(name, testCase), !found.isEmpty { gate.status = "info" }
                gates.append(gate)
            case "G4", "G7":
                guard let grader else { continue }
                let (status, reasons) = name == "G4" ? await CaseCheck.g4(testCase, grader: grader) : await CaseCheck.g7(testCase, grader: grader)
                gates.append(.init(gate: name, status: status, reasons: reasons.isEmpty ? nil : reasons))
            case "T1":
                var reasons = CaseCheck.t1(testCase)
                var status = reasons.isEmpty ? "pass" : "fail"
                if testCase.trap == .offTopic, let grader {
                    let (exec, more) = await CaseCheck.offTopicExec(testCase, grader: grader)
                    if exec == "fail" { status = "fail" }
                    // An off-topic trap that cannot run is judged by its rating and patterns alone.
                    reasons += exec == "skip" ? more.map { "execution not used: " + $0 } : more
                }
                gates.append(.init(gate: name, status: status, reasons: reasons.isEmpty ? nil : reasons))
            case "F1", "A1":
                guard let grader else { continue }
                gates.append(await CaseCheck.rerun(testCase, grader: grader, mustFail: name == "F1"))
            case "G8":
                guard let neighbors else { continue }
                let (reasons, heldOut, missing) = neighbors.reasons(for: testCase)
                if heldOut { tooClose += 1 }
                let status = !reasons.isEmpty ? "fail" : missing.isEmpty ? "pass" : "skip"
                var gate = CaseCheckReport.Gate(gate: name, status: status, reasons: (reasons + missing).isEmpty ? nil : reasons + missing)
                if CaseCheck.informational(name, testCase), status != "pass" { gate.status = "info" }
                gates.append(gate)
            default:
                break
            }
        }
        let status = gates.contains { $0.status == "fail" } ? "fail" : gates.contains { $0.status == "skip" } ? "incomplete" : "pass"
        let kind = [testCase.caseKind?.rawValue ?? testCase.kind ?? "?", testCase.trapKind, testCase.fixKind].compactMap { $0 }
        return .init(id: testCase.id, file: "", kind: kind.joined(separator: "/"), status: status, gates: gates)
    }

    /// Everything G8 compares against. Held-out text stays inside.
    static func loadNeighbors(cases: [EvalCase], fileOf: [String: String], against: [(EvalCase, String)], tldr: String?,
                              notes: inout [String]) -> RequestNeighbors {
        let paths = SuitePaths.resolve(root: nil)
        func line(_ c: EvalCase) -> EvalRequestLine {
            EvalRequestLine(id: c.id, request: c.request, split: c.split, slices: c.slices, reference: c.reference,
                            category: c.category, acceptAny: c.acceptAny, rejectAll: c.rejectAll, kind: c.kind)
        }
        var contamination: [String: ContaminationCase] = [:]
        if let directory = paths.recipesDirectory(nil), let library = try? RecipeLibrary.load(directory), !library.isEmpty {
            let file = EvalFile(path: "case-check", defaultSplit: "dev", cases: cases.filter { !$0.isAnswer }.map(line))
            let report = ContaminationSuite.run(files: [file], library: library, threshold: CaseCheck.threshold,
                                                run: RunInfo(suite: "case-check", inputs: []))
            contamination = Dictionary(report.cases.map { ($0.caseID, $0) }, uniquingKeysWith: { first, _ in first })
        } else {
            notes.append("no recipe library found, so G8 did not compare with curated recipes")
        }
        let source = tldr.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) } ?? TldrSeedSplit.defaultSource
        let descriptions = (try? TldrSeedSplit.libraryDescriptions(source: source)).map { found in
            found.map { (page: $0.page, tokens: RequestTokens($0.text)) }
        }
        var heldOut: [RequestTokens]?
        if let test = try? EvalCase.load(paths.testCases), let dev = try? EvalCase.load(paths.devCases) {
            heldOut = (test + dev.filter { ($0.slices ?? []).contains("measure") }).filter { !$0.isAnswer }.map { RequestTokens($0.request) }
        }
        // A held-out case in an --against file counts as held out: compared, never named.
        let againstCommands = against.filter { !$0.0.isAnswer }
        let hiddenAgainst = againstCommands.filter { CaseCheck.heldOutFiles.contains($0.1) || CaseCheck.isHeldOut($0.0) }
        if !hiddenAgainst.isEmpty { heldOut = (heldOut ?? []) + hiddenAgainst.map { RequestTokens($0.0.request) } }
        let peers = cases.filter { !$0.isAnswer }.map { (id: $0.id, file: fileOf[$0.id] ?? "", tokens: RequestTokens($0.request)) }
            + againstCommands.filter { !(CaseCheck.heldOutFiles.contains($0.1) || CaseCheck.isHeldOut($0.0)) }
                .map { (id: $0.0.id, file: $0.1, tokens: RequestTokens($0.0.request)) }
        return RequestNeighbors(contamination: contamination, tldr: descriptions,
                                tldrSource: EvalFingerprint.abbreviatingHome(source.path, home: NSHomeDirectory()),
                                heldOut: heldOut, peers: peers)
    }

    static func counts(_ cases: [EvalCase]) -> [String: Int] {
        var out: [String: Int] = [:]
        for c in cases {
            out["kind:" + (c.caseKind?.rawValue ?? c.kind ?? "?"), default: 0] += 1
            if let trap = c.trapKind { out["trap:" + trap, default: 0] += 1 }
            if let fix = c.fixKind { out["fix:" + fix, default: 0] += 1 }
            out[(c.isAnswer ? "answer:" : "category:") + c.category, default: 0] += 1
        }
        return out
    }

    /// How many command cases' reference 1 uses a base command no dev or test reference uses. Nil without those files.
    static func newUtility(_ cases: [EvalCase]) -> Int? {
        let paths = SuitePaths.resolve(root: nil)
        guard let test = try? EvalCase.load(paths.testCases), let dev = try? EvalCase.load(paths.devCases) else { return nil }
        let known = (test + dev).flatMap(\.allReferences).reduce(into: Set<String>()) { $0.formUnion(BaseCommands.of($1)) }
        return cases.filter { !$0.isAnswer }.compactMap(\.allReferences.first).filter { !BaseCommands.of($0).isSubset(of: known) }.count
    }
}
