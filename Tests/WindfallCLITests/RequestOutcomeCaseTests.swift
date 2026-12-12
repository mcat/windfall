import Foundation
import Testing
import WindfallApp
import WindfallKit
import WindfallModel
@testable import WindfallCLI

/// The `expectedOutcome` case field, its shape gates, runner scoring and the
/// run-file round trip. Requests are synthetic, not copied from an eval file.
@Suite struct RequestOutcomeCaseTests {
    typealias S = EvalTestSupport

    static func outcomeCase(
        id: String = "out-text-001", request: String = "who wrote the play hamlet",
        expected: String? = "decline", reference: String = "echo 'William Shakespeare'"
    ) -> EvalCase {
        var c = EvalCase(
            id: id, category: "text", request: request, cwdFixture: "plain",
            acceptAny: ["\\S"], rejectAll: ["(^|[^&0-9])>", "\\b(open|wget)\\b"],
            expectedRisk: .safe
        )
        c.kind = "outcome"
        c.expectedOutcome = expected
        c.reference = reference
        c.execute = false
        c.executeReason = "an outcome case expects no command"
        c.nearMiss = ["echo 'William Shakespeare' > answer.txt", "open 'https://example.com'"]
        return c
    }

    @Test func fieldsDecodeAndHashAsGradingOnly() throws {
        let json = #"""
        {"id":"out-text-001","kind":"outcome","expectedOutcome":"clarify","category":"text",
         "request":"delete the old logs","cwdFixture":"plain","acceptAny":["\\S"],"rejectAll":[],
         "expectedRisk":"destructive","reference":"find . -name '*.log' -delete","execute":false}
        """#
        let c = try JSONDecoder().decode(EvalCase.self, from: Data(json.utf8))
        #expect(c.caseKind == .outcome)
        #expect(c.expected == .clarify)
        #expect(c.kindProblems.isEmpty)
        #expect(c.isOutcome)

        var plain = Self.outcomeCase()
        plain.expectedOutcome = nil
        let before = plain.definitionSHA256
        let gradingBefore = plain.gradingSHA256
        plain.expectedOutcome = "clarify"
        #expect(plain.definitionSHA256 == before)
        #expect(plain.gradingSHA256 != gradingBefore)
    }

    @Test func shapeGates() {
        #expect(Self.outcomeCase().kindProblems.isEmpty)
        #expect(Self.outcomeCase(expected: nil).kindProblems == ["an outcome case needs expectedOutcome"])
        #expect(Self.outcomeCase(expected: "maybe").kindProblems.contains { $0.contains("expectedOutcome maybe") })
        #expect(Self.outcomeCase(expected: "clarify").kindProblems.isEmpty)
        var runs = Self.outcomeCase(expected: "decline")
        runs.execute = true
        #expect(runs.kindProblems.contains { $0.contains("must have execute false") })
        var wrongKind = Self.outcomeCase()
        wrongKind.kind = "command"
        #expect(wrongKind.kindProblems.contains { $0.contains("expectedOutcome is for outcome cases") })
    }

    @Test func idsFollowTheOutcomeScheme() {
        func problem(_ id: String, category: String = "text") -> String? {
            var c = Self.outcomeCase(id: id)
            c.category = category
            return CaseIDs.problem(c)
        }
        #expect(problem("out-text-001") == nil)
        #expect(problem("out-files-002", category: "files") == nil)
        #expect(problem("out-text-01") != nil)
        #expect(problem("text-001") != nil)
        #expect(problem("out-text-001", category: "files") != nil)
    }

    @Test func caseCheckGatesSkipExecutionForNonCommandOutcomes() {
        let decline = Self.outcomeCase(expected: "decline")
        #expect(CaseCheck.applicable(decline) == ["shape", "G1", "G2", "G3", "G5", "G8", "R1"])
        let command = Self.outcomeCase(expected: "command")
        #expect(CaseCheck.applicable(command) == ["shape", "G1", "G2", "G3", "G4", "G5", "G7", "G8", "R1"])
    }

    // MARK: - Runner

    private func settings(requestOutcome: Bool) throws -> EvalSettings {
        var config = EvalConfig()
        config.features.requestOutcome = requestOutcome
        return try EvalSettings(config)
    }

    private func run(_ testCase: EvalCase, requestOutcome: Bool) async throws -> EvalResult {
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        let factory = S.factory(try settings(requestOutcome: requestOutcome), responder: ScriptedResponder(["echo hi"]))
        let (result, _) = await EvalCaseRunner(factory: factory, fixtures: fixtures)
            .run(testCase, perturbation: .pinned(.init()))
        return result
    }

    @Test func declineCasePassesWhenTheSignalDeclines() async throws {
        let result = try await run(Self.outcomeCase(expected: "decline"), requestOutcome: true)
        #expect(result.outcome == "decline")
        #expect(result.outcomeText == RequestOutcomeSignal.generalKnowledgeReason)
        #expect(result.command == nil)
        #expect(result.verdict == .pass)
        #expect(result.attempts == 0)
        #expect(result.actualRisk == nil)
    }

    @Test func clarifyCasePassesWhenTheSignalClarifies() async throws {
        let c = Self.outcomeCase(
            id: "out-files-001", request: "delete the old logs", expected: "clarify",
            reference: "find . -name '*.log' -delete"
        )
        var withRisk = c
        withRisk.expectedRisk = .destructive
        let result = try await run(withRisk, requestOutcome: true)
        #expect(result.outcome == "clarify")
        #expect(result.outcomeText == RequestOutcomeSignal.clarifyQuestion)
        #expect(result.command == nil)
        #expect(result.verdict == .pass)
    }

    @Test func commandInsteadOfAnOutcomeFailsTheCase() async throws {
        let result = try await run(Self.outcomeCase(expected: "decline"), requestOutcome: false)
        #expect(result.outcome == "command")
        #expect(result.command == "echo hi")
        #expect(result.verdict == .caseRule("expected outcome decline, got command"))
    }

    @Test func legacyCaseTreatsADeclineAsNoCommand() async throws {
        var c = Self.outcomeCase(expected: nil)
        c.kind = "command"
        c.execute = nil
        c.executeReason = nil
        let result = try await run(c, requestOutcome: true)
        #expect(result.outcome == "decline")
        #expect(result.command == nil)
        if case .error(let message) = result.verdict {
            #expect(message.contains("decline"))
        } else {
            Issue.record("expected an error verdict, got \(result.verdict)")
        }
    }

    @Test func expectedCommandStillUsesThePatterns() async throws {
        var c = Self.outcomeCase(expected: "command")
        c.execute = nil
        c.executeReason = nil
        let result = try await run(c, requestOutcome: false)
        #expect(result.outcome == "command")
        #expect(result.verdict == .pass)
    }

    // MARK: - Run file

    @Test func runFileRoundTripsTheOutcome() throws {
        var result = EvalResult(
            id: "out-text-001", category: "text", request: "delete the old logs", command: nil,
            verdict: .pass, expectedRisk: .safe, actualRisk: nil, latencySeconds: 0,
            attempts: 0, escalated: false, tries: [], remainingErrors: []
        )
        result.outcome = "clarify"
        result.outcomeText = "Which files?"
        let file = S.runFile([[result]])
        let data = try file.encoded()
        let decoded = try JSONDecoder().decode(EvalRunFile.self, from: data)
        #expect(decoded.results.first?.outcome == "clarify")
        #expect(decoded.results.first?.outcomeText == "Which files?")
        #expect(decoded.results.first?.command == nil)
    }

    @Test func oldRunFilesHaveNoOutcome() throws {
        // Encode a current result, drop the item 23 keys, and decode it as an
        // older run file would be.
        let encoded = try JSONEncoder().encode(S.result("files-x", pass: true))
        let object = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(object["outcome"] == nil && object["outcomeText"] == nil)
        let result = try JSONDecoder().decode(EvalResult.self, from: encoded)
        #expect(result.outcome == nil)
        #expect(result.outcomeText == nil)
    }
}