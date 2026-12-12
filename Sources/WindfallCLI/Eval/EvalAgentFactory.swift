import Foundation
import WindfallApp
import WindfallKit
import WindfallModel
import WindfallRisk

/// Builds the eval's agent from its settings, with a recording wrapper
/// around every stage. It makes one agent per case, because the example
/// order of a perturbed run depends on the case.
///
/// Each knob lands in one place:
/// - examples: `Agent.exampleLimit` and `PromptBuilder.maxExamples`;
/// - listing: `PromptBuilder.maxListing`;
/// - rule text: `PromptBuilder.commandRole`;
/// - example and retry templates: `PromptBuilder.exampleTemplate` and
///   `PromptBuilder.retryTemplate`;
/// - synonyms and BM25 k1, b: the retriever's parameters (see `retriever(from:)`);
/// - retry: `Agent.retry`;
/// - sampling: `OnDeviceGenerator.options`;
/// - escalation: `Agent` escalation policy.
struct EvalAgentFactory: Sendable {
    var settings: EvalSettings
    var retriever: any RecipeRetrieving
    var recorder: EvalRecorder
    /// The responder under the recording one: the live model, or a fake in tests.
    var live: OnDeviceGenerator.Responder = OnDeviceGenerator.liveResponder
    /// The plain-text responder for answer cases: nil asks the generator's
    /// model (the system model, or a stand-in's); a fake in tests.
    var liveText: OnDeviceGenerator.TextResponder?
    var cache: ResponseCache?
    var counter: any TokenCounting = SystemTokenCounter()
    /// Reports the context window. Nil uses the generator's own default (the system model).
    var contextSize: (@Sendable () -> Int)?
    /// A windfall-lab stand-in. It names the generator and opens its
    /// sessions; `live`, `counter` and `contextSize` must come from it too.
    var local: LocalModel?
    /// A long `zsh -n` timeout, so a busy Mac cannot drop a syntax error and change the retry decision.
    var validator: any CommandValidating = CommandLinter(syntaxTimeout: EvalAgentFactory.syntaxTimeout)
    var classifier: any RiskClassifying = RiskClassifier()
    var remote: (any CommandGenerating)?
    var escalation: WindfallApp.EscalationPolicy
    /// The matching per-backend profile's retry policy for the remote only
    /// (roadmap item 20). Nil leaves the remote on the agent's base policy
    /// under `.always` and on one escalation attempt under `.onFailure`.
    var remoteRetry: RetryPolicy? = nil
    var timeLimit = Composition.onDeviceTimeLimit

    /// The eval's syntax check timeout. The interactive default is 2 s.
    static let syntaxTimeout: Duration = .seconds(15)

    /// The on-device generator with the config applied. With `recording`
    /// false it calls `live` directly, for the untimed warm-up.
    func generator(recording: Bool = true) -> OnDeviceGenerator {
        var generator = contextSize.map { OnDeviceGenerator(counter: counter, contextSize: $0) } ?? OnDeviceGenerator(counter: counter)
        if let local {
            generator.name = local.identity.generatorName
            generator.model = local.model
        }
        generator.builder.maxExamples = settings.config.examples
        generator.builder.maxListing = settings.config.listing
        generator.builder.commandRole = settings.rulesText
        generator.builder.exampleTemplate = settings.exampleTemplate
        generator.builder.retryTemplate = settings.retryTemplate
        generator.builder.features = settings.config.features
        generator.options = settings.sampling.generationOptions()
        generator.responder = recording
            ? EvalResponder.make(live: live, cache: cache, sampling: settings.sampling, recorder: recorder)
            : live
        return generator
    }

    /// The answerer of answer cases: `wf ?`'s `OutputAnswerer` on the eval's
    /// generator, so its calls go through the response cache and the trace.
    /// The remote answers only when escalation is always or onFailure.
    func answerer() -> OutputAnswerer {
        var answering = generator()
        answering.textResponder = EvalResponder.makeText(
            live: liveText ?? OnDeviceGenerator.textResponder(for: answering.model), cache: cache,
            sampling: settings.sampling, recorder: recorder
        )
        var answerer = OutputAnswerer(primary: answering, remote: escalation == .never ? nil : remote as? any OutputAnswering,
                                      escalation: escalation)
        answerer.seconds = timeLimit
        return answerer
    }

    /// The name results and run files give the local generator.
    var localName: String { local?.identity.generatorName ?? "on-device" }

    /// The validator with the config's switches, when it is the command linter.
    var configuredValidator: any CommandValidating {
        guard var linter = validator as? CommandLinter else { return validator }
        linter.features = settings.config.features
        return linter
    }

    func agent(
        perturbation: EvalPerturbation, caseID: String,
        dryRunner: (any DryRunning)? = nil,
        probeRunner: (any ProbeRunning)? = nil
    ) -> Agent {
        let primary = RecordingGenerator(
            inner: TimeLimitedGenerator(inner: generator(), seconds: timeLimit), recorder: recorder
        )
        let optedIn = settings.config.features.dryRunFeedback
        return Agent(
            retriever: RecordingRetriever(inner: retriever, recorder: recorder, perturbation: perturbation, caseID: caseID),
            primary: primary,
            remote: remote.map { RecordingGenerator(inner: $0, recorder: recorder) },
            validator: RecordingValidator(inner: configuredValidator, recorder: recorder),
            classifier: RecordingClassifier(inner: classifier, recorder: recorder),
            escalation: escalation,
            exampleLimit: settings.config.examples,
            retry: settings.retryPolicy,
            remoteRetry: remoteRetry,
            // A remote eval must score the remote. A failed call is an error, not an on-device answer.
            fallsBackOnRemoteError: false,
            features: settings.config.features,
            // Used only when their switches are on (mechanicalFixes, broadRetry, requestRules, slotCoverage and stdinRepair).
            repairer: BSDRewriter(),
            advisor: LintRetryAdvisor(),
            requestChecker: RecordingRequestChecker(inner: RequestChecker(features: settings.config.features), recorder: recorder),
            stdinRepairer: RecordingPipedInputRepairer(inner: PipedInputRepairer(), recorder: recorder),
            // The eval's opt-in is its config's `features.dryRunFeedback`;
            // it never reads the user's config.json.
            dryRunner: optedIn ? dryRunner : nil,
            probeRunner: probeRunner,
            dryRunOptIn: optedIn
        )
    }
}

/// The request checker (roadmap item 17) with its issues added to the
/// attempt the recorder holds, next to the lint issues, so the trace shows
/// everything the agent saw. The agent calls it only when `requestRules` or
/// `slotCoverage` is on, right after lint, so a run with both off records
/// what it always did. Its time counts as lint time. `RequestChecker.source(of:)`
/// tells its issues from the linter's. The recorder finds the attempt by the
/// command the model gave, so after a `mechanicalFixes` rewrite the checker's
/// issues reach the result but not that attempt's trace.
struct RecordingRequestChecker: RequestChecking {
    let inner: any RequestChecking
    let recorder: EvalRecorder

    func check(request: String, command: String) -> [ValidationIssue] {
        let (issues, seconds) = timed { inner.check(request: request, command: command) }
        let linted = recorder.lintIssues(for: command)
        recorder.linted(linted + issues.filter { !linted.contains($0) }, command: command, seconds: seconds)
        return issues
    }
}

/// The piped-input repairer (`HarnessFeatures.stdinRepair`) with each repair
/// it makes handed to the recorder, so the trace shows it with its lint. The
/// agent calls it only with the switch on and piped input, after the last
/// attempt, so any other run records what it always did.
struct RecordingPipedInputRepairer: PipedInputRepairing {
    let inner: any PipedInputRepairing
    let recorder: EvalRecorder

    func repair(_ command: String) -> PipedInputRepair? {
        let repair = inner.repair(command)
        if let repair { recorder.pipedInputRepairMade(repair) }
        return repair
    }
}

extension ModelStatus {
    /// The context window when the model is available.
    var contextSize: Int? {
        if case .available(let size, _) = self { return size }
        return nil
    }

    /// The variant's display name when the model is available.
    var variant: String? {
        if case .available(_, let name) = self { return name }
        return nil
    }
}
