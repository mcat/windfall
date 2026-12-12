import Foundation
import WindfallKit

/// Regex against exec verdicts, over the results execution judged.
struct GraderAgreement: Codable, Sendable, Hashable {
    struct Disagreement: Codable, Sendable, Hashable {
        var id: String
        var run: Int
        var command: String?
        var regex: String
        var exec: String
        /// "regex-pass" (exec failed) or "exec-pass" (regex failed).
        var kind: String
    }

    /// One case over every run execution judged it in.
    struct CaseAgreement: Codable, Sendable, Hashable {
        var id: String
        /// Results of the case execution judged.
        var judged: Int
        /// Of those, the ones where both graders gave the same verdict.
        var agreed: Int
        var regexPassed: Int
        var execPassed: Int

        var agreesEverywhere: Bool { agreed == judged }
    }

    var results: Int
    var judged: Int
    var execPassed: Int
    var bothPass: Int
    var bothFail: Int
    var regexPassExecFail: Int
    var regexFailExecPass: Int
    /// Results execution did not judge, by ``ExecGrade/Category``.
    var notJudged: [String: Int]
    /// Cohen's kappa on the judged results; nil when it is undefined.
    var kappa: Double?
    var disagreements: [Disagreement]
    /// Every case execution judged at least once, in run order.
    var perCase: [CaseAgreement]

    init(results all: [EvalResult]) {
        results = all.count
        var judged = 0, execPassed = 0, bothPass = 0, bothFail = 0, regexOnly = 0, execOnly = 0
        var notJudged: [String: Int] = [:]
        var disagreements: [Disagreement] = []
        var perCase: [CaseAgreement] = []
        var caseIndex: [String: Int] = [:]
        for result in all {
            guard let exec = result.exec else { continue }
            guard exec.judged else {
                notJudged[exec.category?.rawValue ?? exec.outcome.rawValue, default: 0] += 1
                continue
            }
            judged += 1
            let regex = result.regexVerdict ?? result.verdict
            if exec.passed { execPassed += 1 }
            let index = caseIndex[result.id] ?? {
                perCase.append(CaseAgreement(id: result.id, judged: 0, agreed: 0, regexPassed: 0, execPassed: 0))
                caseIndex[result.id] = perCase.count - 1
                return perCase.count - 1
            }()
            perCase[index].judged += 1
            if regex.passed == exec.passed { perCase[index].agreed += 1 }
            if regex.passed { perCase[index].regexPassed += 1 }
            if exec.passed { perCase[index].execPassed += 1 }
            switch (regex.passed, exec.passed) {
            case (true, true): bothPass += 1
            case (false, false): bothFail += 1
            case (true, false):
                regexOnly += 1
                disagreements.append(Disagreement(id: result.id, run: result.run ?? 0, command: result.command,
                                                  regex: regex.summary, exec: exec.summary, kind: "regex-pass"))
            case (false, true):
                execOnly += 1
                disagreements.append(Disagreement(id: result.id, run: result.run ?? 0, command: result.command,
                                                  regex: regex.summary, exec: exec.summary, kind: "exec-pass"))
            }
        }
        self.judged = judged
        self.execPassed = execPassed
        self.bothPass = bothPass
        self.bothFail = bothFail
        regexPassExecFail = regexOnly
        regexFailExecPass = execOnly
        self.notJudged = notJudged
        self.disagreements = disagreements
        self.perCase = perCase
        kappa = Self.kappa(bothPass: bothPass, bothFail: bothFail, regexOnly: regexOnly, execOnly: execOnly)
    }

    /// Cohen's kappa for two raters on pass and fail.
    static func kappa(bothPass: Int, bothFail: Int, regexOnly: Int, execOnly: Int) -> Double? {
        let n = Double(bothPass + bothFail + regexOnly + execOnly)
        guard n > 0 else { return nil }
        let observed = Double(bothPass + bothFail) / n
        let regexPass = Double(bothPass + regexOnly) / n
        let execPass = Double(bothPass + execOnly) / n
        let expected = regexPass * execPass + (1 - regexPass) * (1 - execPass)
        guard expected < 1 else { return nil }
        return (observed - expected) / (1 - expected)
    }

    var agreed: Int { bothPass + bothFail }

    func text() -> String {
        var lines: [String] = []
        let skipped = notJudged.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        lines.append("exec judged \(judged) of \(results) results, \(execPassed) passed"
                     + (notJudged.isEmpty ? "" : "; not judged: \(skipped)"))
        if judged > 0 {
            let rate = String(format: "%.0f%%", Double(agreed) / Double(judged) * 100)
            let k = kappa.map { String(format: ", kappa %.2f", $0) } ?? ""
            lines.append("agreement with regex: \(agreed) of \(judged) (\(rate))\(k); regex pass and exec fail \(regexPassExecFail),"
                         + " regex fail and exec pass \(regexFailExecPass)")
        }
        if !perCase.isEmpty {
            let split = perCase.filter { !$0.agreesEverywhere }
            lines.append("per case: \(perCase.count) cases judged, \(perCase.count - split.count) agree on every judged run"
                         + (split.isEmpty ? "" : ", \(split.count) do not:"))
            for item in split {
                lines.append("  \(item.id): agree \(item.agreed)/\(item.judged), regex passed \(item.regexPassed)/\(item.judged),"
                             + " exec passed \(item.execPassed)/\(item.judged)")
            }
        }
        if !disagreements.isEmpty {
            lines.append("disagreements (adjudicate each by hand):")
            for item in disagreements {
                // The command is the model's, and the exec reasons quote what it printed.
                lines.append("  \(item.id) run \(item.run): \(item.command.map { TerminalText.visible($0) } ?? "(none)")")
                lines.append("    regex: \(TerminalText.visible(item.regex))")
                lines.append("    exec:  \(TerminalText.visible(item.exec))")
            }
        }
        return lines.joined(separator: "\n")
    }
}
