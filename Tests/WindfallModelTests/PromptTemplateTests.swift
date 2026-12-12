import Foundation
import Testing
import WindfallKit
@testable import WindfallModel

@Suite struct PromptTemplateTests {
    static let issue = ValidationIssue(severity: .error, message: "bad flag", fixHint: "drop it")
    static let noHint = ValidationIssue(severity: .warning, message: "placeholder left")
    static let observation = DryRunObservation(
        exitStatus: "2", stdout: "out", stderr: "err", durationSeconds: 0.01
    )

    /// The rendering `feedback` had before templates, kept here so the
    /// default template is checked against the code it replaced.
    static func oldFeedback(
        previous: String?, issues: [ValidationIssue], dryRun observation: DryRunObservation? = nil
    ) -> String {
        guard previous != nil || !issues.isEmpty || observation != nil else { return "" }
        var lines: [String] = []
        if let previous { lines.append("Your previous command was: \(previous)") }
        if !issues.isEmpty {
            lines.append("It has these problems:")
            for issue in issues {
                var line = "- \(issue.message)"
                if let hint = issue.fixHint { line += " Fix: \(hint)" }
                lines.append(line)
            }
        }
        if let observation { lines.append(PromptText.dryRunBlock(observation)) }
        lines.append("Write a corrected command.")
        return lines.joined(separator: "\n")
    }

    /// The rendering `untrustedFeedback` had before templates.
    static func oldUntrustedFeedback(
        previous: String?, issues: [ValidationIssue], dryRun observation: DryRunObservation? = nil
    ) -> String {
        guard previous != nil || !issues.isEmpty || observation != nil else { return "" }
        var lines: [String] = []
        if let previous { lines.append("Your previous command was:\n" + PromptText.delimited(previous)) }
        if !issues.isEmpty {
            lines.append("It has these problems:")
            for issue in issues {
                var line = "- \(issue.message)"
                if let hint = issue.fixHint { line += " Fix: \(hint)" }
                lines.append(PromptText.defanged(line))
            }
        }
        if let observation { lines.append(PromptText.dryRunBlock(observation)) }
        lines.append("Write a corrected command.")
        return lines.joined(separator: "\n")
    }

    @Test func defaultExampleTemplateMatchesTheOldPairs() {
        let recipes = [
            Recipe(request: "list files", command: "ls -la", risk: .safe),
            Recipe(request: "count lines", command: "wc -l <file>", risk: .safe),
        ]
        #expect(PromptText.pairs(recipes)
            == "request: list files\ncommand: ls -la\n\nrequest: count lines\ncommand: wc -l <file>")
        #expect(PromptText.pairs(recipes, firstLabel: 1)
            == "Example 1:\nrequest: list files\ncommand: ls -la\n\nExample 2:\nrequest: count lines\ncommand: wc -l <file>")
        #expect(PromptText.examples(recipes) == "Examples:\n" + PromptText.pairs(recipes))
        #expect(PromptText.examples([]) == "")
        #expect(PromptText.pairs([]) == "")
    }

    @Test func defaultRetryTemplateMatchesTheOldFeedback() {
        let cases: [(String?, [ValidationIssue], DryRunObservation?)] = [
            (nil, [], nil),
            ("ls -la", [], nil),
            ("", [], nil),
            (nil, [Self.issue], nil),
            ("ls --bad", [Self.issue, Self.noHint], nil),
            (nil, [], Self.observation),
            ("ls --bad", [Self.issue], Self.observation),
        ]
        for (previous, issues, observation) in cases {
            #expect(PromptText.feedback(previous: previous, issues: issues, dryRun: observation)
                == Self.oldFeedback(previous: previous, issues: issues, dryRun: observation))
            #expect(PromptText.untrustedFeedback(previous: previous, issues: issues, dryRun: observation)
                == Self.oldUntrustedFeedback(previous: previous, issues: issues, dryRun: observation))
        }
    }

    @Test func customExampleTemplateChangesOnlyThePair() {
        let recipes = [Recipe(request: "list {command}", command: "echo {request}", risk: .safe)]
        let custom = "Q: {request}\nA: {command}"
        // Values are inserted once: braces inside them are not placeholders.
        #expect(PromptText.pairs(recipes, template: custom) == "Q: list {command}\nA: echo {request}")
        #expect(PromptText.examples(recipes, template: custom)
            == "Examples:\nQ: list {command}\nA: echo {request}")
        #expect(PromptText.pairs(recipes, firstLabel: 3, template: custom)
            == "Example 3:\nQ: list {command}\nA: echo {request}")
    }

    @Test func customRetryTemplateChangesOnlyTheFeedback() {
        let custom = "Previous:{previousLead}{previous}{previousTrail}\nProblems:\n{issues}\n{dryRun}\nTry again."
        let text = PromptText.feedback(previous: "ls", issues: [Self.issue], template: custom)
        #expect(text == "Previous: ls\nProblems:\n- bad flag Fix: drop it\nTry again.")
        // No feedback still renders nothing, whatever the template says.
        #expect(PromptText.feedback(previous: nil, issues: [], template: custom) == "")
    }

    @Test func guardsDropLinesAndKeepIntentionalBlankLines() {
        let template = """
            {previous?}Previous:{previousLead}{previous}{previousTrail}
            {issues?}Problems:
            {issues}
            {dryRun}

            Done.
            """
        let text = PromptText.feedback(
            previous: nil, issues: [], dryRun: Self.observation, template: template
        )
        #expect(text == PromptText.dryRunBlock(Self.observation) + "\n\nDone.")
    }

    @Test func unknownPlaceholdersStayAsWritten() {
        let template = "request: {request}\ncommand: {command}\nnote: {unknown}"
        #expect(PromptText.pairs([Recipe(request: "r", command: "c", risk: .safe)], template: template)
            == "request: r\ncommand: c\nnote: {unknown}")
    }
}