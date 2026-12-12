import Darwin
import Foundation
import WindfallApp
import WindfallKit
import WindfallModel
import WindfallRisk

/// `windfall eval`: runs each case through retrieval, generation, linting and
/// retry, then scores the final command. Nothing is executed, unless
/// `--grader exec|both` runs the final commands in the sandbox afterwards. Escalation is
/// off unless the config or --remote turns it on, and personal history is
/// never used.
///
/// Every run writes a run file (fingerprint, config, results, latency, and
/// stability for --perturb) and a per-attempt trace to `runs/` next to the
/// eval file, and prints both paths.
enum EvalCommand {
    /// What a stand-in does with a sampling config that is not greedy, or nil
    /// for greedy. Core AI keeps only the temperature from `GenerationOptions`:
    /// with one it samples from every token with no seed, so topK, topP and
    /// the seed do nothing and answers do not repeat; without one it decodes
    /// greedily. `ResponseCache` stores neither.
    static func standInSamplingWarning(_ sampling: SamplingSettings, caching: Bool) -> String? {
        guard !sampling.greedy else { return nil }
        let effect = sampling.temperature == nil
            ? "with no temperature a stand-in decodes greedily"
            : "a stand-in samples from all tokens at the temperature, with no seed, so its answers do not repeat"
        return "Core AI ignores seed, topK and topP: \(effect)" + (caching ? ". --cache does not store these answers" : "")
    }

    /// - Parameter local: a windfall-lab stand-in to generate with instead of the system model.
    static func run(
        options: EvalOptions, global: GlobalOptions, arguments: [String] = CommandLine.arguments, local: LocalModel? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) async -> Int32 {
        if let pair = options.compare, pair.count == 2 {
            return EvalComparison.run(
                baseline: pair[0], candidate: pair[1], json: options.json, allowSubset: options.allowSubset, slice: options.slice
            )
        }
        if let path = options.oracleReport { return OracleReportCommand.run(path: path, json: options.json) }
        if options.graderCheck { return await GraderCheckCommand.run(options: options) }
        if options.caseCheck { return await CaseCheckCommand.run(options: options) }
        if let source = options.regrade { return await EvalRegrade.run(source: source, options: options) }
        let urls = EvalSelection.resolveFiles(options).map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
        // Run files, the response cache and reference results go next to the first file.
        let url = urls[0]
        let cases: [EvalCase]
        let fileOf: [String: String]
        let settings: EvalSettings
        do {
            settings = try EvalSettings.load(path: options.config, samples: options.samplesRequested)
            let loaded = try EvalSelection.load(urls)
            cases = try EvalSelection.filter(loaded.cases, options)
            fileOf = urls.count > 1 ? loaded.files : [:]
        } catch {
            Output.err("windfall: \(error.localizedDescription)\n")
            return 1
        }
        for warning in settings.warnings { Output.err("windfall: warning: \(warning)\n") }
        if options.retrievalOnly { return retrievalReport(cases, global: global, settings: settings, environment: environment) }
        if let problem = samplesProblem(settings, options: options, global: global) {
            Output.err("windfall: \(problem)\n")
            return 1
        }

        let f = settings.config.features
        let parts = Composition(
            options: global, useHistory: false,
            tldr: f.tldrLibrary || f.strictTldrLibrary,
            librarySideOnly: f.strictTldrLibrary && !f.tldrLibrary,
            environment: environment
        )
        let escalation: WindfallApp.EscalationPolicy = global.forceRemote ? .always : settings.escalation
        if escalation == .always, parts.config.remote == nil {
            Output.err("windfall: \(Composition.noRemoteMessage(config: parts.configURL))\n")
            return 1
        }
        if escalation == .onFailure, parts.config.remote == nil {
            Output.err("windfall: warning: escalation onFailure has no remote configured, so it acts like never\n")
        }
        var status: ModelStatus?
        if escalation != .always, local == nil {
            let current = OnDeviceGenerator.status()
            if case .unavailable(let reason) = current {
                Output.err("windfall: \(reason.message)\n")
                return 1
            }
            status = current
        }

        let grading = options.grader ?? .regex
        let fixtures: EvalFixtures
        let execGrader: ExecGrader?
        let probeFixtures: GradingFixtures?
        let ownsProbeFixtures: Bool
        do {
            // The grader is made first, so a Mac without sandbox-exec fails before any model call.
            execGrader = grading == .regex ? nil : try ExecGrader(cacheDirectory: ReferenceCache.directory(for: url),
                                                                  vm: options.vm ? try VMObserver.make(cases: cases) : nil)
            fixtures = try EvalFixtures()
            // Reuse the grader's fixture templates when there is a grader, so
            // a case's setup is built once for the probe and the exec grade.
            if settings.config.features.probeStep, let shared = execGrader?.fixtures {
                probeFixtures = shared
                ownsProbeFixtures = false
            } else if settings.config.features.probeStep {
                probeFixtures = try GradingFixtures()
                ownsProbeFixtures = true
            } else {
                probeFixtures = nil
                ownsProbeFixtures = false
            }
        } catch {
            Output.err("windfall: \(error.localizedDescription)\n")
            return 1
        }
        // defer does not run on Ctrl-C or kill, so remove the fixtures from a signal trap too.
        let trap = SignalTrap([SIGINT, SIGTERM, SIGHUP, SIGQUIT]) { _ in
            fixtures.remove()
            execGrader?.remove()
            if ownsProbeFixtures { probeFixtures?.remove() }
        }
        defer {
            trap.cancel()
            fixtures.remove()
            execGrader?.remove()
            if ownsProbeFixtures { probeFixtures?.remove() }
        }

        if local != nil, escalation != .always, let warning = standInSamplingWarning(settings.sampling, caching: options.cache != nil) {
            Output.err("windfall: warning: \(warning)\n")
        }
        if local != nil, let first = settings.samples.first, let warning = standInSamplingWarning(first, caching: options.cache != nil) {
            Output.err("windfall: warning: samples: \(warning)\n")
        }
        let cacheDirectory = options.cache.map { EvalSelection.cacheDirectory($0, evalFile: url) }
        let cache = cacheDirectory.map {
            ResponseCache(
                directory: $0, osBuild: EvalFingerprint.osBuild(), modelVariant: local?.identity.variant ?? status?.variant ?? "none",
                localModel: local.map { ResponseCache.localModelTag($0.identity) }
            )
        }
        // The remote gets the config's switches, like the on-device prompt, not production's.
        var remote = parts.remote
        remote?.features = settings.config.features
        remote?.recording = settings.remoteRecording
        if var configured = remote {
            settings.applyRemoteProfile(to: &configured)
            remote = configured
        }
        let configuredRemoteKey = parts.config.remote.map { "\($0.providerLabel)/\($0.model)" }
        for name in settings.remoteProfiles.keys.sorted() where name != configuredRemoteKey {
            Output.err("windfall: warning: remoteProfiles.\(name) does not match the configured remote"
                + (configuredRemoteKey.map { " \($0)" } ?? "") + "\n")
        }
        var factory = EvalAgentFactory(
            settings: settings, retriever: parts.store.retriever(parameters: settings.bm25), recorder: EvalRecorder(),
            cache: cache, remote: remote, escalation: escalation,
            remoteRetry: parts.config.remote.flatMap { settings.remoteRetryPolicy(for: $0) }
        )
        if let local {
            factory.local = local
            factory.live = local.responder
            factory.counter = local.counter
            let window = local.contextSize
            factory.contextSize = { window }
        }
        let generator = escalation == .always ? (parts.remote?.name ?? "remote") : factory.localName
        let remoteIdentity = escalation == .never ? nil : parts.config.remote.map { remote in
            "\(remote.providerLabel)/\(remote.model) at \(URL(string: remote.baseURL)?.host() ?? remote.baseURL)"
        }
        let remoteRecording = settings.remoteRecording.map { recording -> String in
            switch recording.mode {
            case .record: return "record"
            case .replay: return "replay:\(recording.contentHash() ?? "empty")"
            }
        }
        var fingerprint = await EvalFingerprint.collect(.init(
            evalFile: url, cases: cases, store: parts.store, settings: settings, model: status, generator: generator,
            remote: remoteIdentity, local: escalation == .always ? nil : local?.identity,
            perturbRuns: options.perturb, cacheDirectory: cacheDirectory, arguments: arguments,
            evalFiles: urls.count > 1 ? urls : nil, remoteRecording: remoteRecording
        ))
        Output.err(fingerprint.text() + "\n")

        let warmup = escalation == .always ? nil : await warmUp(factory, fixtures: fixtures)
        let runner = EvalCaseRunner(factory: factory, fixtures: fixtures, probeFixtures: probeFixtures)
        var runs: [EvalRunRecord] = []
        var records: [AttemptRecord] = []
        for run in 0..<options.perturb {
            let perturbation = EvalPerturbation.make(run: run, seed: settings.config.perturbSeed, fixture: settings.config.fixture)
            var results: [EvalResult] = []
            for (index, testCase) in cases.enumerated() {
                var (result, attempts) = await runner.run(testCase, perturbation: perturbation)
                result.file = fileOf[testCase.id]
                results.append(result)
                records += attempts
                let counter = options.perturb > 1 ? "[run \(run) \(index + 1)/\(cases.count)]" : "[\(index + 1)/\(cases.count)]"
                Output.err(progressLine(result, counter: counter))
            }
            runs.append(EvalRunRecord(run: run, perturbation: perturbation, summary: EvalSummary(results: results, generator: generator), results: results))
        }
        // oracle@k: the samples come after G, on run 0's context, so G runs exactly as an ordinary run does.
        var samples: [EvalSampleRecord] = []
        var sampleAttempts: [AttemptRecord] = []
        if !settings.samples.isEmpty {
            (samples, sampleAttempts) = await EvalSampling.run(
                cases, samples: settings.samples, factory: factory, fixtures: fixtures, perturbation: runs[0].perturbation,
                fileOf: fileOf, generator: generator, probeFixtures: probeFixtures, progress: { Output.err($0) }
            )
        }

        // Latency is about proposals: answer cases are left out. Grading does not change it.
        let answerIDs = Set(cases.filter(\.isAnswer).map(\.id))
        let latency = LatencyReport(results: runs.flatMap(\.results).filter { !$0.isAnswer },
                                    records: records.filter { !answerIDs.contains($0.caseID) }, warmupSeconds: warmup, maxP90: options.maxP90)
        fingerprint.recordTools(records, searchPath: CommandLinter().searchPath)
        let runURL = EvalRunFile.newURL(in: EvalSelection.runsDirectory(for: url), sha: fingerprint.gitSHA, dirty: fingerprint.gitDirty,
                                        label: options.label)
        let paths = RunPaths(run: runURL, trace: EvalRunFile.traceURL(for: runURL), extraTrace: options.trace.map { URL(fileURLWithPath: $0) })
        let recorded = fingerprint
        func runFile(_ runs: [EvalRunRecord], _ samples: [EvalSampleRecord], grading: GradingRecord?) -> EvalRunFile {
            EvalRunFile(
                format: EvalRunFile.currentFormat, createdAt: ISO8601DateFormatter().string(from: Date()),
                fingerprint: recorded, config: settings.config, rulesSource: settings.rulesSource, warnings: settings.warnings,
                summary: runs[0].summary, results: runs[0].results, runs: runs.count > 1 ? runs : nil,
                stability: runs.count > 1 ? StabilityReport(runs: runs.map { $0.results.filter { !$0.isAnswer } }) : nil,
                latency: latency, trace: paths.trace.lastPathComponent, grading: grading,
                samples: samples.isEmpty ? nil : samples,
                oracle: samples.isEmpty ? nil : OracleReport(greedy: runs[0].results, samples: samples),
                objective: EvalObjective(results: runs[0].results.filter { !$0.isAnswer }, p90Seconds: latency.p90Seconds)
            )
        }

        // Execution grading runs after every model call, so sandbox time never mixes with model latency.
        let modelRuns = runs, modelSamples = samples
        let gradeStep: GradeStep? = execGrader.map { grader in
            GradeStep(pending: PendingGrading(grader: grading, vm: options.vm)) { _ in
                let byID = Dictionary(cases.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                let graded = await EvalSampling.grade(grader, choice: grading, runs: modelRuns, samples: modelSamples, cases: byID,
                                                      generator: generator, progress: { Output.err($0) })
                var record = GradingRecord(grader: grading, execGrader: grader, runs: graded.runs.map(\.results))
                record.vm = await grader.vm?.record()
                return runFile(graded.runs, graded.samples, grading: record)
            }
        }
        let file: EvalRunFile
        do {
            file = try await save(runFile(runs, samples, grading: nil), trace: TraceWriter.data(records + sampleAttempts), to: paths,
                                  grading: gradeStep, say: { Output.err($0) })
        } catch {
            Output.err("windfall: cannot write the run file: \(error.localizedDescription)\n")
            return 1
        }

        if options.json {
            guard let data = try? file.encoded() else { return 1 }
            Output.out(String(decoding: data, as: UTF8.self))
        } else {
            Output.out(text(file, runPath: paths.run.path, tracePath: paths.trace.path))
        }
        return latency.gatePassed == false ? 3 : 0
    }

    /// Where a run's files go.
    struct RunPaths {
        var run: URL
        var trace: URL
        /// `--trace FILE`: a second copy of the trace.
        var extraTrace: URL?
    }

    /// The execution grading of a run: what it is, and the step that turns
    /// the file with the pattern verdicts into the graded file.
    struct GradeStep {
        var pending: PendingGrading
        var grade: (EvalRunFile) async -> EvalRunFile
    }

    /// Writes a run's file and trace. With `grading`, they are written first,
    /// with the pattern verdicts and `gradingPending` set, so a run stopped or
    /// crashed while grading keeps every proposal and `--regrade` with the
    /// flags printed here finishes the grading. Then the grading runs, and the
    /// graded file replaces the first. Grading does not change the trace, so
    /// it is written once.
    /// - Returns: the file as last written.
    static func save(_ file: EvalRunFile, trace: Data, to paths: RunPaths, grading: GradeStep?,
                     say: (String) -> Void) async throws -> EvalRunFile {
        try FileManager.default.createDirectory(at: paths.run.deletingLastPathComponent(), withIntermediateDirectories: true)
        var first = file
        first.gradingPending = grading?.pending
        try first.encoded().write(to: paths.run, options: .atomic)
        try trace.write(to: paths.trace, options: .atomic)
        if let extra = paths.extraTrace { try trace.write(to: extra, options: .atomic) }
        guard let grading else {
            say("windfall: wrote \(paths.run.path)\nwindfall: wrote \(paths.trace.path)\n")
            return first
        }
        say("windfall: wrote \(paths.run.path) with the pattern verdicts, before execution grading\nwindfall: wrote \(paths.trace.path)\n"
            + "windfall: if the grading stops, finish it with: \(grading.pending.regradeCommand(paths.run.path))\n")
        var graded = await grading.grade(file)
        graded.gradingPending = nil
        try graded.encoded().write(to: paths.run, options: .atomic)
        say("windfall: wrote \(paths.run.path) with the execution grading\n")
        return graded
    }

    /// Why a run cannot take the samples it was asked for, or nil. The
    /// samples run on run 0's context and measure the on-device model alone.
    static func samplesProblem(_ settings: EvalSettings, options: EvalOptions, global: GlobalOptions) -> String? {
        guard !settings.samples.isEmpty else { return nil }
        if options.perturb > 1 { return "samples run on run 0's context, so they do not combine with --perturb above 1" }
        if global.forceRemote { return "samples measure the on-device model, so they do not combine with --remote" }
        return nil
    }

    /// The progress line for one finished case. The command comes from the
    /// model, so its control characters are shown; the run file keeps its bytes.
    static func progressLine(_ result: EvalResult, counter: String) -> String {
        let mark = result.passed ? "pass" : "FAIL"
        let cached = (result.cacheHits ?? 0) > 0 ? " (cache)" : ""
        let command = result.command.map { TerminalText.visible($0) } ?? "-"
        return "\(counter) \(mark) \(result.id) \(String(format: "%.1f", result.latencySeconds)) s\(cached)  \(command)\n"
    }

    /// The text report: run 0 in full, then stability, latency, fingerprint and paths.
    static func text(_ file: EvalRunFile, runPath: String, tracePath: String) -> String {
        var out = EvalReport.text(file.summary, results: file.results)
        if let objective = file.objective { out += "\n" + objective.text }
        var blocks: [String] = []
        if let grading = file.grading { blocks.append(grading.text()) }
        if let pending = file.gradingPending {
            blocks.append("execution grading not finished: the verdicts are the patterns'; finish it with " + pending.regradeCommand(runPath))
        }
        if let oracle = file.oracle { blocks.append(oracle.text()) }
        if let stability = file.stability { blocks.append(stability.text()) }
        if let runs = file.runs, runs.count > 1, runs.contains(where: { $0.summary.answers != nil }) {
            let counts = runs.map { "\($0.summary.answers?.passed ?? 0)/\($0.summary.answers?.total ?? 0)" }
            blocks.append("answers over \(runs.count) runs: passed " + counts.joined(separator: ", "))
        }
        if let latency = file.latency { blocks.append(latency.text()) }
        if let fingerprint = file.fingerprint { blocks.append(fingerprint.text()) }
        if let warnings = file.warnings, !warnings.isEmpty { blocks.append("warnings:\n" + warnings.map { "  " + $0 }.joined(separator: "\n")) }
        blocks.append("run file: \(runPath)\ntrace: \(tracePath)")
        out += "\n" + blocks.joined(separator: "\n\n") + "\n"
        return out
    }

    /// One untimed call before timing starts, so the first case does not pay
    /// for loading the model. Its answer is neither cached nor recorded.
    static func warmUp(_ factory: EvalAgentFactory, fixtures: EvalFixtures) async -> Double? {
        let request = "list the files in this folder"
        let context = ShellContext(
            cwd: fixtures.displayPath(for: "plain", root: factory.settings.config.fixture.cwdRoot, folder: factory.settings.config.fixture.plainFolder),
            shell: "/bin/zsh", osVersion: ContextCollector.osVersion(),
            dirListing: ContextCollector.summarizeListing(ContextCollector.listEntries(fixtures.plain.path))
        )
        let examples = factory.retriever.top(factory.settings.config.examples, for: request).map(\.recipe)
        let generator = TimeLimitedGenerator(inner: factory.generator(recording: false), seconds: factory.timeLimit)
        let clock = ContinuousClock()
        let start = clock.now
        do {
            _ = try await generator.propose(GenerationRequest(request: request, context: context, examples: examples))
            return (clock.now - start).secondsValue
        } catch {
            Output.err("windfall: warning: warm-up call failed: \(error.localizedDescription)\n")
            return nil
        }
    }

    /// For each case, whether any of the top examples would itself pass.
    /// Fast, needs no model, and shows where retrieval rather than generation fails.
    static func retrievalReport(
        _ cases: [EvalCase], global: GlobalOptions, settings: EvalSettings,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Int32 {
        let f = settings.config.features
        let parts = Composition(
            options: global, useHistory: false,
            tldr: f.tldrLibrary || f.strictTldrLibrary,
            librarySideOnly: f.strictTldrLibrary && !f.tldrLibrary,
            environment: environment
        )
        let retriever = parts.store.retriever(parameters: settings.bm25)
        let k = settings.config.examples
        var hits = 0
        var lines: [String] = []
        for c in cases {
            let top = retriever.top(k, for: c.request).map(\.recipe)
            let rank = top.firstIndex { EvalScorer.verdict(for: $0.command, in: c).passed }
            if let rank {
                hits += 1
                lines.append("hit@\(rank + 1) \(c.id): \(c.request)")
            } else {
                lines.append("miss  \(c.id): \(c.request)")
                for r in top { lines.append("        \(r.request)  ->  \(r.command)") }
            }
        }
        lines.append("")
        lines.append("retrieval: \(hits)/\(cases.count) cases have a passing command among the top \(k) examples")
        Output.out(lines.joined(separator: "\n") + "\n")
        return 0
    }
}
