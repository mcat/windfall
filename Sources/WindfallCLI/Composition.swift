import Foundation
import WindfallApp
import WindfallKit
import WindfallModel
import WindfallRecall
import WindfallRisk

/// Saves approved, successful commands to the personal history log.
///
/// With `redactSecrets` on (roadmap item 11), the request and command are
/// stored with their secrets replaced by placeholders. The command has run
/// by then; only the saved copy changes.
struct HistoryRecorder: HistoryRecording {
    let log: HistoryLog
    /// The harness switches windfall runs with.
    var features = Composition.features

    func record(request: String, command: String, risk: RiskLevel, context: ShellContext) throws {
        let redact = features.redactSecrets
        try log.append(Recipe(
            request: redact ? SecretRedaction.redact(request) : request,
            command: redact ? SecretRedaction.redact(command) : command,
            risk: risk
        ))
    }
}

/// Builds the parts windfall needs from config and flags.
struct Composition {
    let options: GlobalOptions
    let config: ModelConfig
    let trace = AttemptTrace()
    let store: RecipeStore
    let retriever: BM25Retriever
    /// A stand-in model from windfall-lab. Nil uses the system model.
    let local: LocalModel?
    /// The config file read: `config.json` in the windfall home.
    let configURL: URL

    /// Loads config and the recipe library. A broken config is reported and ignored.
    /// - Parameters:
    ///   - tldr: also load the tldr import (roadmap item 18). The eval passes
    ///     its config's switch; normal use follows `features`.
    ///   - environment: names the windfall home that holds the config and
    ///     personal history (`WindfallDirectory`).
    init(
        options: GlobalOptions, useHistory: Bool = true, local: LocalModel? = nil,
        warn: @escaping RecipeStore.Warning = RecipeStore.standardError,
        tldr: Bool = Composition.features.tldrLibrary || Composition.features.strictTldrLibrary,
        librarySideOnly: Bool = Composition.features.strictTldrLibrary && !Composition.features.tldrLibrary,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.options = options
        self.local = local
        configURL = ModelConfig.defaultURL(environment: environment)
        do {
            config = try ModelConfig.load(from: configURL)
        } catch {
            warn("windfall: ignoring \(configURL.path): \(error.localizedDescription)")
            config = ModelConfig()
        }
        let history = (useHistory && !options.noHistory) ? HistoryLog(fileURL: HistoryLog.defaultURL(environment: environment)) : nil
        store = Self.withSafeHistory(
            RecipeStore.load(history: history, environment: environment, warn: warn, tldr: tldr, librarySideOnly: librarySideOnly)
        )
        retriever = store.retriever(parameters: .init(features: Self.features))
    }

    /// Reclassifies personal history with the current rules and drops destructive
    /// entries, so a command saved by an older version can't become an example.
    static func withSafeHistory(_ store: RecipeStore, classifier: any RiskClassifying = RiskClassifier()) -> RecipeStore {
        let personal = store.personal.compactMap { recipe -> Recipe? in
            let level = classifier.assess(recipe.command).level
            guard level < .destructive else { return nil }
            var updated = recipe
            updated.risk = level
            return updated
        }
        return RecipeStore(bundled: store.bundled, personal: personal, tldr: store.tldr)
    }

    /// The remote generator from config, or nil when none is configured.
    var remote: RemoteGenerator? {
        config.remote.map { config in
            var remote = RemoteGenerator(config: config)
            remote.features = Self.features
            return remote
        }
    }

    /// Harness changes windfall runs with: only those that passed their eval.
    ///
    /// Debug builds can turn on `requestOutcome` for the pty checks with
    /// `WINDFALL_REQUEST_OUTCOME=1`; release builds never read it, and the
    /// production set itself is unchanged.
    static var features: HarnessFeatures {
        var features = HarnessFeatures.production
        #if DEBUG
        if ProcessInfo.processInfo.environment["WINDFALL_REQUEST_OUTCOME"] == "1" {
            features.requestOutcome = true
        }
        #endif
        return features
    }

    /// The linter normal use runs, with the production switches, so the agent,
    /// `wf ?` and an accepted edit all lint the same way.
    static func linter() -> CommandLinter {
        var linter = CommandLinter()
        linter.features = features
        return linter
    }

    /// True when a debug build answers from `WINDFALL_FAKE_MODEL` instead of a model.
    static var usesFakeModel: Bool {
        #if DEBUG
        FakeModel.fromEnvironment() != nil
        #else
        false
        #endif
    }

    /// The generator normal use asks first: the on-device model or a
    /// windfall-lab stand-in, or in a debug build the fake model that
    /// `WINDFALL_FAKE_MODEL` names (see FakeModel.swift). Release builds never
    /// read that variable. The eval builds its own generators and never sees the fake.
    var primary: any CommandGenerating {
        #if DEBUG
        if let fake = FakeModel.fromEnvironment() { return fake }
        #endif
        return primaryGenerator
    }

    /// The primary on-device (or windfall-lab stand-in) generator.
    var primaryGenerator: OnDeviceGenerator {
        var generator = local?.generator() ?? OnDeviceGenerator()
        generator.builder.features = Self.features
        return generator
    }

    /// Escalation for normal use: forced by --remote, else from config.
    func escalation() throws -> WindfallApp.EscalationPolicy {
        if options.forceRemote {
            guard config.remote != nil else { throw ArgumentError(Self.noRemoteMessage(config: configURL)) }
            return .always
        }
        guard config.remote != nil else { return .never }
        switch config.escalate {
        case .never: return .never
        case .onFailure: return .onFailure
        case .always: return .always
        }
    }

    /// Seconds before an on-device call is abandoned. Normal calls take 1 to 3 s.
    static let onDeviceTimeLimit = 30

    static func noRemoteMessage(config: URL) -> String {
        "--remote needs a \"remote\" entry in \(config.path). See windfall doctor."
    }

    /// The full agent. Generators and the validator are traced so --verbose and eval can show attempts.
    /// With the fake model there is no remote, so a test never reaches the network.
    func agent(escalation: WindfallApp.EscalationPolicy, progress: @escaping @Sendable (AgentProgress) -> Void = { _ in }) -> Agent {
        let remote: (any CommandGenerating)? = Self.usesFakeModel ? nil : remote.map { TracingGenerator(inner: $0, trace: trace) }
        return Agent(
            retriever: retriever,
            primary: TracingGenerator(inner: TimeLimitedGenerator(inner: primary, seconds: Self.onDeviceTimeLimit), trace: trace),
            remote: remote,
            validator: TracingValidator(
                inner: ShellNamesValidator.wrap(Self.linter()),
                trace: trace),
            classifier: RiskClassifier(),
            escalation: escalation,
            progress: progress,
            features: Self.features,
            // Used only when their switches are on (mechanicalFixes, broadRetry, requestRules, slotCoverage and stdinRepair).
            repairer: BSDRewriter(),
            advisor: LintRetryAdvisor(),
            requestChecker: RequestChecker(features: Self.features),
            stdinRepairer: PipedInputRepairer(),
            dryRunner: config.dryRunFeedback ? SandboxDryRunner() : nil,
            // Normal use has no probe opt-in yet; production keeps the switch
            // off, so this stays nil outside the eval.
            probeRunner: Self.features.probeStep ? SandboxProbeRunner() : nil,
            dryRunOptIn: config.dryRunFeedback
        )
    }
}
