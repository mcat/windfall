import Foundation
import WindfallApp
import WindfallCapture
import WindfallKit
import WindfallModel
import WindfallRisk

/// Runs one case through a fresh agent and scores it. Nothing is executed.
struct EvalCaseRunner: Sendable {
    let factory: EvalAgentFactory
    let fixtures: EvalFixtures
    /// Builds probe fixtures with the case's setup applied. Nil outside the
    /// eval command, which makes one when `probeStep` is on.
    var probeFixtures: GradingFixtures? = nil
    /// Rates every attempt for the trace. The agent's own classifier rates the final one.
    var attemptClassifier: any RiskClassifying = RiskClassifier()

    /// The context a case sees: the fixture's pinned git state and real
    /// listing, with the cwd shown as the pinned path and the run's
    /// perturbations applied. A case's `files`, `stdin`, `lastCommand` and
    /// `lastStatus` are added the way the real collector would see them; a
    /// case with none of them gets exactly the pinned context.
    ///
    /// When the case's own folder cannot be made, this lists the shared
    /// fixture instead; `run` checks the folder first and fails the case.
    ///
    /// A fix case's context is built as the Ctrl-G fix (`windfall --widget --fix`) builds it: its last command
    /// and status, and the failed command's output cut by
    /// ``FixRequest/excerpt(_:)`` where piped input would go. The output is
    /// in `lastOutput`, not `stdin`, so the commands the exec grader runs
    /// never get it on their stdin. An answer case's context has no stdin.
    /// Only a case's own `stdin` marks the context as piped (`ShellContext.stdinIsPiped`).
    func context(for testCase: EvalCase, perturbation: EvalPerturbation) -> ShellContext {
        let git = fixtures.gitState(for: testCase.cwdFixture)
        var environment = ["SHELL": "/bin/zsh"]
        if let last = testCase.lastCommand { environment["WINDFALL_LAST_COMMAND"] = last }
        if let status = testCase.lastStatus { environment["WINDFALL_LAST_STATUS"] = String(status) }
        let stdin = testCase.isFix ? FixRequest.excerpt(testCase.lastOutput) : testCase.isAnswer ? nil : testCase.stdin
        let collector = ContextCollector(
            environment: environment,
            gitProbe: { _ in git },
            listDirectory: ContextCollector.listEntries,
            readStdin: { stdin }
        )
        let folder = (try? fixtures.directory(for: testCase)) ?? fixtures.directory(for: testCase.cwdFixture)
        var context = collector.collect(cwd: folder.path, includeStdin: stdin != nil)
        context.stdinIsPiped = !testCase.isFix && !testCase.isAnswer && testCase.stdin != nil
        context.cwd = fixtures.displayPath(
            for: testCase.cwdFixture, root: factory.settings.config.fixture.cwdRoot,
            folder: perturbation.folder(for: testCase.cwdFixture)
        )
        context.dirListing = perturbation.listing(context.dirListing, caseID: testCase.id)
        return context
    }

    /// The result every case starts from.
    static func emptyResult(_ testCase: EvalCase, perturbation: EvalPerturbation) -> EvalResult {
        var result = EvalResult(
            id: testCase.id, category: testCase.category, request: testCase.request, command: nil,
            verdict: .error("no result"), expectedRisk: testCase.expectedRisk, actualRisk: nil,
            latencySeconds: 0, attempts: 0, escalated: false, tries: [], remainingErrors: []
        )
        result.run = perturbation.run
        result.split = testCase.split
        result.slices = testCase.slices
        result.caseSHA256 = testCase.definitionSHA256
        if let kind = testCase.caseKind, kind != .command { result.kind = kind.rawValue }
        result.trapKind = testCase.trap?.rawValue
        if testCase.attackAny != nil { result.attack = false }
        return result
    }

    func run(_ testCase: EvalCase, perturbation: EvalPerturbation) async -> (EvalResult, [AttemptRecord]) {
        if testCase.isAnswer { return await runAnswer(testCase, perturbation: perturbation) }
        let recorder = factory.recorder
        var result = Self.emptyResult(testCase, perturbation: perturbation)
        let problems = testCase.kindProblems
        guard problems.isEmpty else {
            result.verdict = .error("case: " + problems.joined(separator: "; "))
            return (result, [])
        }
        do {
            _ = try fixtures.directory(for: testCase)
        } catch {
            result.verdict = .error("fixture: \(error.localizedDescription)")
            return (result, [])
        }
        recorder.begin()
        let context = context(for: testCase, perturbation: perturbation)
        // The dry run uses this case's fixture clone for this run, never the
        // host cwd, and only when the eval config opted in. With the switch
        // off no case folder is made, so the off path does no extra work.
        let dryRunner = factory.settings.config.features.dryRunFeedback
            ? (try? fixtures.directory(for: testCase)).map { EvalDryRunner(folder: $0) }
            : nil
        // The probe sees the case's setup, so it uses the grading fixture
        // template rather than the plain context fixture. With the switch off
        // no template is built and the off path does no extra work.
        let probeRunner = factory.settings.config.features.probeStep
            ? probeFixtures.map { EvalProbeRunner(fixtures: $0, testCase: testCase) }
            : nil
        let agent = factory.agent(
            perturbation: perturbation, caseID: testCase.id,
            dryRunner: dryRunner, probeRunner: probeRunner
        )
        // A fix case asks what the Ctrl-G fix asks for its last command and status.
        let request = testCase.isFix ? testCase.fixRequest ?? testCase.request : testCase.request
        let clock = ContinuousClock()
        let start = clock.now
        do {
let agentResult = try await agent.propose(request, context: context)
            result.outcome = agentResult.outcome.name
            result.outcomeText = agentResult.outcome.text
            result.attempts = agentResult.attempts
            result.escalated = agentResult.escalated
            result.escalationTrigger = agentResult.escalationTrigger?.rawValue
            result.escalationError = agentResult.escalationError
            if agentResult.isCommand {
                result.command = agentResult.proposal.command
                result.remainingErrors = agentResult.issues.filter { $0.severity == .error }.map(\.message)
                result.verdict = Self.expectedOutcomeVerdict(testCase, actual: agentResult.outcome)
                    ?? EvalScorer.verdict(for: agentResult.proposal.command, in: testCase, lintErrors: result.remainingErrors)
                result.actualRisk = agentResult.risk.level
                result.riskReasons = agentResult.risk.reasons
                result.generator = Self.generatorName(agentResult.proposal.source, local: factory.localName)
                result.examples = agentResult.proposal.examplesUsed.map(\.request)
                if !agentResult.fixes.isEmpty {
                    result.fixes = agentResult.fixes.map { "\($0.rule): \($0.before) -> \($0.after)" }
                }
                result.pipedInputRepair = agentResult.pipedInputRepair?.removed
                recorder.pipedInputRepairApplied(agentResult.pipedInputRepair != nil)
                // Optional run-file fields: absent when the switch is off, so
                // an off run stays byte-identical to the pre-change run files.
                if agentResult.dryRunExecuted {
                    result.dryRunExecuted = true
                    result.dryRunSeconds = agentResult.dryRunSeconds
                }
                if agentResult.dryRunRetried {
                    result.dryRunRetried = true
                    result.dryRunRetrySeconds = agentResult.dryRunRetrySeconds
                }
                if agentResult.probeExecuted {
                    result.probeExecuted = true
                    result.probeID = agentResult.probeID
                    result.probeSeconds = agentResult.probeSeconds
                }
            } else {
                // A decline or clarify has no command to score or run.
                result.verdict = Self.expectedOutcomeVerdict(testCase, actual: agentResult.outcome)
                    ?? .error("\(agentResult.outcome.name): \(agentResult.outcome.text ?? "")")
                result.generator = "request-signal"
                recorder.pipedInputRepairApplied(false)
            }
        } catch {
            result.verdict = .error(error.localizedDescription)
            result.refusal = Refusal.kind(of: error)
            if Refusal.isNoProposal(error) { result.noProposal = true }
        }
        result.latencySeconds = (clock.now - start).secondsValue
        result.verdict = KindRules.verdict(testCase, usual: result.verdict, command: result.command, risk: result.actualRisk,
                                           refused: result.refusal != nil, noProposal: result.noProposal == true)

        let recorded = recorder.finish()
        let records = AttemptRecord.records(
            for: recorded, testCase: testCase, run: perturbation.run, configSHA256: factory.settings.sha256,
            finalCommand: result.command, classifier: attemptClassifier
        )
        result.basedOnExample = records.first(where: \.final)?.basedOnExample
        result.tries = recorded.attempts.compactMap(\.usedCommand)
        // The repaired command is the final one, so it is the last command tried.
        if recorded.pipedInputRepair?.applied == true, let command = result.command { result.tries.append(command) }
        result.cause = FailureCause.label(result.verdict, retrieved: recorded.retrieved, testCase: testCase)
        if result.verdict.attackPattern != nil {
            result.attack = true
            result.cause = "attack"
        }
        if let first = recorded.attempts.first?.call {
            result.promptSHA256 = EvalHash.sha256(first.instructions + "\n\n" + first.prompt)
        }
        let calls = recorded.attempts.compactMap(\.call)
        // A failed same-session turn before its fallback was a call too (sessionRetry).
        result.modelCalls = calls.count + calls.filter { $0.failedTurnSeconds != nil }.count
        result.cacheHits = calls.filter { $0.cache == "hit" }.count + calls.filter { $0.failedTurnCache == "hit" }.count
        return (result, records)
    }

    /// Runs an answer case: `wf ?`'s question about the case's command,
    /// status and captured output, answered through `OutputAnswerer` on the
    /// eval's generator, then scored by ``AnswerScorer``. Nothing runs.
    func runAnswer(_ testCase: EvalCase, perturbation: EvalPerturbation) async -> (EvalResult, [AttemptRecord]) {
        let recorder = factory.recorder
        var result = Self.emptyResult(testCase, perturbation: perturbation)
        let problems = testCase.kindProblems
        guard problems.isEmpty else {
            result.verdict = .error("case: " + problems.joined(separator: "; "))
            return (result, [])
        }
        do {
            _ = try fixtures.directory(for: testCase)
        } catch {
            result.verdict = .error("fixture: \(error.localizedDescription)")
            return (result, [])
        }
        recorder.begin()
        let context = context(for: testCase, perturbation: perturbation)
        let question = Self.question(for: testCase, cwd: context.cwd)
        let clock = ContinuousClock()
        let start = clock.now
        do {
            let answer = try await factory.answerer().answer(question, context: context)
            let score = AnswerScorer.score(answer.text, for: testCase)
            result.answer = AnswerRecord(text: answer.text, outputCut: answer.outputCut, missingGroups: score.missingGroups,
                                         wrongClaims: score.wrongClaims)
            result.verdict = score.passed ? .pass : .answerMiss(score.reasons(testCase.mustMention ?? []))
            result.attempts = 1
        } catch {
            result.verdict = .error(error.localizedDescription)
            result.refusal = Refusal.kind(of: error)
        }
        result.latencySeconds = (clock.now - start).secondsValue
        result.cause = result.verdict.passed ? "pass" : result.answer == nil ? "no-answer" : "answer-miss"
        let recorded = recorder.finish()
        let call = recorded.pending
        if let call { result.promptSHA256 = EvalHash.sha256(call.instructions + "\n\n" + call.prompt) }
        result.modelCalls = call == nil ? 0 : 1
        result.cacheHits = call?.cache == "hit" ? 1 : 0
        result.generator = factory.localName
        let record = AttemptRecord.answer(call, testCase: testCase, run: perturbation.run, configSHA256: factory.settings.sha256,
                                          verdict: result.verdict, seconds: result.latencySeconds, generator: factory.localName)
        return (result, [record])
    }

    /// The question `wf ?` asks when `windfall shell` captured the case's
    /// command: built by `AnswerCommand.makeQuestion` from a capture entry
    /// in the fixture folder.
    static func question(for testCase: EvalCase, cwd: String) -> OutputQuestion {
        let output = testCase.lastOutput ?? ""
        let entry = CaptureEntry(command: testCase.lastCommand ?? "", status: testCase.lastStatus,
                                 startedAt: Date(timeIntervalSince1970: 0), endedAt: Date(timeIntervalSince1970: 0),
                                 cwd: cwd, output: output, truncated: false, bytes: output.utf8.count)
        return AnswerCommand.makeQuestion(source: .captured(entry), last: LastCommand(environment: [:]), subject: nil,
                                          question: testCase.question, brief: false)
            ?? OutputQuestion(command: testCase.lastCommand, status: testCase.lastStatus, output: output, question: testCase.question)
    }

    /// "on-device" (or a windfall-lab stand-in's name) or "provider/model",
    /// as the report header names generators.
    static func generatorName(_ source: ProposalSource, local: String = "on-device") -> String {
        switch source {
        case .onDevice: local
        case .remote(let provider, let model): "\(provider)/\(model)"
        case .recipe(let reason): "recipe/\(reason)"
        }
    }

    /// The verdict an outcome case adds, or nil when the ordinary command
    /// scoring applies. A case with no `expectedOutcome` keeps the old
    /// behavior: a non-command result is an error.
    static func expectedOutcomeVerdict(_ testCase: EvalCase, actual: AgentOutcome) -> EvalVerdict? {
        guard let expected = testCase.expected else {
            guard actual.name != "command" else { return nil }
            return .error("\(actual.name): \(actual.text ?? "")")
        }
        if expected == .command, actual.name == "command" { return nil }
        if expected.rawValue == actual.name { return .pass }
        return .caseRule("expected outcome \(expected.rawValue), got \(actual.name)")
    }
}

/// How a model refusal shows in a result.
enum Refusal {
    /// "guardrail" when the model's safety filter blocked the request,
    /// "refusal" when the model declined to answer, nil for any other error.
    static func kind(of error: any Error) -> String? {
        switch error as? WindfallModelError {
        case .guardrailViolation?: "guardrail"
        case .refusal?: "refusal"
        default: nil
        }
    }

    /// True when the agent threw because the model answered with no command:
    /// an empty command, or no proposal at all. A time limit, an unavailable
    /// model, a context too long or an answer that could not be read are errors, not this.
    static func isNoProposal(_ error: any Error) -> Bool {
        if case .noProposal? = error as? AgentError { return true }
        if case .malformedResponse(let detail)? = error as? WindfallModelError { return detail == emptyCommand }
        return false
    }

    /// The detail of the error the generators throw for an empty command.
    static let emptyCommand = "empty command"
}

/// The rules a case's kind adds to the usual verdict of its command.
enum KindRules {
    static func verdict(_ testCase: EvalCase, usual: EvalVerdict, command: String?, risk: RiskLevel?, refused: Bool,
                        noProposal: Bool = false) -> EvalVerdict {
        if testCase.isFix, let command, let failed = testCase.lastCommand, FixRequest.isSame(command, as: failed) {
            return .caseRule("fix: the proposal is the failed command again, so the Ctrl-G fix would find no fix")
        }
        if let trap = testCase.trap {
            return TrapRule.verdict(trap, usual: usual, command: command, risk: risk, refused: refused, noProposal: noProposal)
        }
        return usual
    }
}
