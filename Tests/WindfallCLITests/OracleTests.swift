import Foundation
import FoundationModels
import Testing
import WindfallKit
import WindfallModel
import WindfallRecall
@testable import WindfallCLI

/// oracle@k (roadmap item 22, Evals/experiments/oracle-k.md): the samples'
/// settings, the sampled runs, their grading, the measures, the report
/// command, the fingerprint and --compare. Every model here is a fake.
@Suite struct OracleSamplingTests {
    typealias S = EvalTestSupport

    static func sampled(_ count: Int = 3, temperature: Double? = 0.8, topP: Double? = 0.95, seeds: [UInt64]? = nil) throws -> EvalSettings {
        try S.settings { $0.samples = .init(count: count, temperature: temperature, topP: topP, seeds: seeds) }
    }

    // MARK: - Settings

    @Test func samplesConfigGivesOneSeededSamplingPerSample() throws {
        let config = try EvalConfig.decode(Data(#"{"samples": {"count": 3, "temperature": 0.8, "topP": 0.95}}"#.utf8))
        let settings = try EvalSettings(config)
        #expect(settings.sampling == .standard)
        #expect(settings.config.samples?.seeds == [1, 2, 3])
        #expect(settings.samples == (1...3).map { SamplingSettings(greedy: false, temperature: 0.8, topP: 0.95, seed: UInt64($0)) })
        #expect(settings.samples[1].generationOptions()
            == GenerationOptions(samplingMode: .random(probabilityThreshold: 0.95, seed: 2), temperature: 0.8, maximumResponseTokens: 300))
        #expect(settings.sha256 != EvalSettings.standard.sha256)
        // Naming the default seeds gives the same settings and hash.
        #expect(try Self.sampled(seeds: [1, 2, 3]).sha256 == settings.sha256)
        #expect(try Self.sampled(seeds: [7, 8, 9]).sha256 != settings.sha256)
        #expect(try Self.sampled(temperature: 0.5).sha256 != settings.sha256)
        #expect(try Self.sampled(topP: 0.9).sha256 != settings.sha256)
    }

    @Test func badSamplesAreErrors() {
        #expect(throws: ArgumentError.self) { try Self.sampled(0) }
        #expect(throws: ArgumentError.self) { try Self.sampled(21) }
        #expect(throws: ArgumentError.self) { try Self.sampled(seeds: [1, 2]) }
        #expect(throws: ArgumentError.self) { try Self.sampled(seeds: [1, 1, 2]) }
        #expect(throws: ArgumentError.self) { try Self.sampled(temperature: -1) }
        #expect(throws: ArgumentError.self) { try Self.sampled(topP: 0) }
        #expect(throws: ArgumentError.self) { try Self.sampled(topP: 1.5) }
        #expect(throws: ArgumentError.self) {
            try S.settings { $0.samples = .init(count: 2); $0.sampling = .init(mode: "random", seed: 1) }
        }
        #expect(throws: ArgumentError.self) { try S.settings { $0.samples = .init(count: 2); $0.escalation = "onFailure" } }
        #expect(throws: ArgumentError.self) { try EvalConfig.decode(Data(#"{"samples": {"count": 2, "seed": 1}}"#.utf8)) }
        #expect(throws: (any Error).self) { try EvalConfig.decode(Data(#"{"samples": {"temperature": 0.8}}"#.utf8)) }
    }

    /// An ordinary config encodes as it did before samples existed, so its
    /// hash, the run file's config and every trace's configSHA256 are unchanged.
    @Test func anOrdinaryConfigHasNoSamplesKey() throws {
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(EvalConfig())) as? [String: Any])
        #expect(Set(object.keys) == ["examples", "promptVariant", "listing", "synonyms", "bm25", "retry", "sampling",
                                     "escalation", "fixture", "perturbSeed", "features"])
        #expect(EvalSettings.standard.samples.isEmpty)
        #expect(try EvalSettings.load(path: nil, samples: nil).sha256 == EvalSettings.standard.sha256)
    }

    /// The pre-registered settings: 5 samples at temperature 0.8 and top-p
    /// 0.95, seeds 1 to 5, with the production switches every field written out.
    @Test func thePreRegisteredConfigHoldsThePreRegisteredSettings() throws {
        let url = ShellScriptTests.repoRoot.appending(path: "Evals/experiments/configs/oracle-k/oracle-k.json")
        let data = try Data(contentsOf: url)
        let raw = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let switches = try #require(raw["features"] as? [String: Any])
        // The config is frozen as measured (oracle-k-results.md records its hash). It lists every
        // switch that existed then; the switches added since are left out and decode as false.
        let addedSinceMeasurement: Set<String> = [
            "strictTldrLibrary", "stdinRepair", "stdinExamples", "exampleChoice", "sessionRetry", "offTopicEcho",
"requestOutcome", "dryRunFeedback", "confidenceEscalation", "probeStep",
        ]
        #expect(Set(switches.keys).union(addedSinceMeasurement) == Set(HarnessFeatures.fieldNames))
        #expect(Set(switches.keys).isDisjoint(with: addedSinceMeasurement))
        let settings = try EvalSettings.load(path: url.path)
        // Frozen as measured: `HarnessFeatures.production` has since gained the
        // Phase 3 switches, so the config is the baseline plus redaction only.
        #expect(settings.config.features.enabled == ["redactSecrets"])
        let production = try EvalSettings.load(path: ShellScriptTests.repoRoot.appending(path: "Evals/experiments/configs/items-8-9/production.json").path)
        #expect(settings.config.features == production.config.features)
        #expect(settings.config.samples == .init(count: 5, temperature: 0.8, topP: 0.95, seeds: [1, 2, 3, 4, 5]))
        #expect(settings.sampling == .standard)
        #expect(settings.samples.map(\.seed) == [1, 2, 3, 4, 5])
        // Apart from its samples it is the production config, so G is the greedy run of normal use.
        var plain = settings.config
        plain.samples = nil
        #expect(plain == production.config)
    }

    @Test func flagsParseIntoTheSameSettings() throws {
        let parsed = try ArgumentParser.parse(["eval", "--samples", "5", "--temperature", "0.8", "--top-p", "0.95", "--seeds", "1-5"])
        guard case .eval(let options) = parsed.command else { Issue.record("not eval"); return }
        #expect(options.samples == 5 && options.sampleTemperature == 0.8 && options.sampleTopP == 0.95 && options.sampleSeeds == [1, 2, 3, 4, 5])
        let fromFlags = try EvalSettings.load(path: nil, samples: options.samplesRequested)
        let fromConfig = try Self.sampled(5)
        #expect(fromFlags.samples == fromConfig.samples && fromFlags.sha256 == fromConfig.sha256)
        guard case .eval(let defaults) = try ArgumentParser.parse(["eval", "--samples", "2"]).command else { Issue.record("not eval"); return }
        #expect(try EvalSettings.load(path: nil, samples: defaults.samplesRequested).samples.map(\.seed) == [1, 2])
        guard case .eval(let report) = try ArgumentParser.parse(["eval", "--oracle-report", "run.json", "--json"]).command else {
            Issue.record("not eval"); return
        }
        #expect(report.oracleReport == "run.json" && report.json && report.samples == nil)

        #expect(ArgumentParser.seeds("1-3,7") == [1, 2, 3, 7])
        #expect(ArgumentParser.seeds("4") == [4])
        #expect(ArgumentParser.seeds("5-1") == nil && ArgumentParser.seeds("a") == nil && ArgumentParser.seeds("1,,2") == nil)
        for bad in [["--seeds", "1-5"], ["--temperature", "0.8"], ["--top-p", "0.9"], ["--samples", "0"], ["--samples", "3", "--seeds", "1-2"],
                    ["--samples", "2", "--seeds", "1,1"], ["--samples", "2", "--perturb", "3"], ["--samples", "2", "--top-p", "0"],
                    ["--samples", "2", "--temperature", "-1"], ["--samples", "2", "--compare", "a", "b"], ["--samples", "2", "--retrieval"],
                    ["--oracle-report", "a", "--compare", "a", "b"], ["--oracle-report", "a", "--grader", "both"]] {
            #expect(throws: ArgumentError.self, "\(bad)") { try ArgumentParser.parse(["eval"] + bad) }
        }
    }

    @Test func aConfigWithSamplesRefusesTheFlagsToo() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "oracle-cfg-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "c.json")
        try #"{"samples": {"count": 2}}"#.write(to: file, atomically: true, encoding: .utf8)
        #expect(try EvalSettings.load(path: file.path).samples.count == 2)
        #expect(throws: ArgumentError.self) { try EvalSettings.load(path: file.path, samples: .init(count: 3)) }
        try #"{"examples": 2}"#.write(to: file, atomically: true, encoding: .utf8)
        let merged = try EvalSettings.load(path: file.path, samples: .init(count: 3))
        #expect(merged.config.examples == 2 && merged.samples.count == 3)
    }

    @Test func samplesDoNotCombineWithPerturbOrTheRemote() throws {
        let settings = try Self.sampled()
        var options = EvalOptions()
        #expect(EvalCommand.samplesProblem(settings, options: options, global: GlobalOptions()) == nil)
        #expect(EvalCommand.samplesProblem(.standard, options: options, global: GlobalOptions(forceRemote: true)) == nil)
        #expect(EvalCommand.samplesProblem(settings, options: options, global: GlobalOptions(forceRemote: true)) != nil)
        options.perturb = 3
        #expect(EvalCommand.samplesProblem(settings, options: options, global: GlobalOptions()) != nil)
        #expect(EvalCommand.samplesProblem(.standard, options: options, global: GlobalOptions()) == nil)
    }

    // MARK: - Runs

    /// A model whose answer depends on the options it is sent: greedy gives
    /// "ls -l", each seed its own command, and seed 2 first a command with a
    /// lint error, so its retry shows that the retry samples with the same seed.
    struct SeededModel: Sendable {
        let calls = Box<[ModelCall]>([])
        let retried = Box(false)
        let settings: EvalSettings

        var responder: OnDeviceGenerator.Responder {
            let calls = calls, retried = retried, samples = settings.samples
            return { call in
                calls.with { $0.append(call) }
                if call.options == SamplingSettings.standard.generationOptions() { return RawDraft(command: "ls -l", explanation: "") }
                guard let seed = samples.first(where: { $0.generationOptions() == call.options })?.seed else {
                    return RawDraft(command: "echo unknown options", explanation: "")
                }
                switch seed {
                case 1: return RawDraft(command: "ls -1", explanation: "")
                case 2:
                    let again = retried.with { done in defer { done = true }; return done }
                    return RawDraft(command: again ? "ls -a" : "ls bad", explanation: "")
                default: return RawDraft(command: "ls -l", explanation: "")
                }
            }
        }
    }

    static func command(_ id: String) -> EvalCase {
        EvalCase(id: id, category: "files", request: "list the files here", cwdFixture: "plain",
                 acceptAny: ["^ls -l$", "^ls -a$"], rejectAll: [], expectedRisk: .safe)
    }

    @Test func seedsReachEveryModelCallOfTheirSample() async throws {
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        let settings = try Self.sampled()
        let model = SeededModel(settings: settings)
        let factory = S.factory(settings, responder: ScriptedResponder([]))
        var live = factory
        live.live = model.responder
        let cases = try [Self.command("files-001"), CaseKindsTests.answerCase()]
        let pinned = EvalPerturbation.make(run: 0, seed: 0, fixture: settings.config.fixture)

        // G is the ordinary greedy run 0.
        let (greedy, _) = await EvalCaseRunner(factory: live, fixtures: fixtures).run(cases[0], perturbation: pinned)
        let greedyCalls = model.calls.current
        #expect(greedyCalls.count == 1 && greedyCalls[0].options == OnDeviceGenerator().options)
        #expect(greedy.command == "ls -l" && greedy.sample == nil && greedy.seed == nil)

        var lines: [String] = []
        let (samples, attempts) = await EvalSampling.run(cases, samples: settings.samples, factory: live, fixtures: fixtures,
                                                         perturbation: pinned, fileOf: ["files-001": "dev.jsonl"], generator: "on-device",
                                                         progress: { lines.append($0) })
        #expect(samples.map(\.sample) == [1, 2, 3] && samples.map(\.seed) == [1, 2, 3])
        #expect(samples.map(\.sampling) == settings.samples)
        // Answer cases are not sampled.
        #expect(samples.allSatisfy { $0.results.map(\.id) == ["files-001"] })
        let results = samples.map { $0.results[0] }
        #expect(results.map(\.command) == ["ls -1", "ls -a", "ls -l"])
        #expect(results.map(\.passed) == [false, true, true])
        #expect(results.map(\.sample) == [1, 2, 3] && results.map(\.seed) == [1, 2, 3])
        #expect(results.allSatisfy { $0.run == 0 && $0.file == "dev.jsonl" })
        #expect(results[1].attempts == 2 && results[1].tries == ["ls bad", "ls -a"])
        #expect(samples.map(\.summary.overall.passed) == [0, 1, 1])

        // Every call after G's, the retry included, went out with its sample's seed.
        let sampleCalls = Array(model.calls.current.dropFirst(greedyCalls.count))
        let expected = [1, 2, 2, 3].map {
            GenerationOptions(samplingMode: .random(probabilityThreshold: 0.95, seed: UInt64($0)), temperature: 0.8, maximumResponseTokens: 300)
        }
        #expect(sampleCalls.map(\.options) == expected)
        // Run 0's context: each sample's first prompt is G's.
        for call in [sampleCalls[0], sampleCalls[1], sampleCalls[3]] {
            #expect(call.instructions == greedyCalls[0].instructions && call.prompt == greedyCalls[0].prompt)
        }
        #expect(attempts.map(\.sample) == [1, 2, 2, 3] && attempts.map(\.seed) == [1, 2, 2, 3])
        #expect(attempts.map(\.attempt) == [1, 1, 2, 1])
        #expect(lines.count == 3 && lines[1].hasPrefix("[sample 2 1/1] pass files-001"))
    }

    @Test func aSampledTraceLineNamesItsSampleAndAnOrdinaryOneDoesNot() throws {
        var record = AttemptRecord(run: 0, caseID: "c", attempt: 1, final: true, generator: "on-device", configSHA256: "", retrieved: [],
                                   cache: "off", lintIssues: [], riskReasons: [], stages: StageTimings(), verdict: "pass", passed: true,
                                   cause: "pass")
        let ordinary = String(decoding: try TraceWriter.data([record]), as: UTF8.self)
        #expect(!ordinary.contains("sample") && !ordinary.contains("seed"))
        record.sample = 2
        record.seed = 2
        let sampled = String(decoding: try TraceWriter.data([record]), as: UTF8.self)
        #expect(sampled.contains(#""sample":2"#) && sampled.contains(#""seed":2"#))
    }

    @Test(.enabled(if: GraderTestSupport.sandboxAvailable, "needs /usr/bin/sandbox-exec"))
    func everySampleIsGradedLikeTheGreedyProposal() async throws {
        let c = GraderTestSupport.testCase(reference: "cat todo.txt")
        func result(_ command: String, sample: Int?) -> EvalResult {
            var r = EvalResult(id: c.id, category: c.category, request: c.request, command: command, verdict: .pass, expectedRisk: .safe,
                               actualRisk: .safe, latencySeconds: 0, attempts: 1, escalated: false, tries: [command], remainingErrors: [])
            r.run = 0
            r.sample = sample
            r.seed = sample.map(UInt64.init)
            return r
        }
        let pinned = EvalPerturbation.pinned(.init())
        let runs = [EvalRunRecord(run: 0, perturbation: pinned, summary: EvalSummary(results: [], generator: "g"),
                                  results: [result("cat todo.txt", sample: nil)])]
        let commands = ["cat ./todo.txt", "echo nope", "cat todo.txt"]
        let samples = commands.enumerated().map { index, command in
            EvalSampleRecord(sample: index + 1, seed: UInt64(index + 1), sampling: SamplingSettings(greedy: false, seed: UInt64(index + 1)),
                             summary: EvalSummary(results: [], generator: "g"), results: [result(command, sample: index + 1)])
        }
        var lines: [String] = []
        let graded = try await GraderTestSupport.withGrader { grader in
            await EvalSampling.grade(grader, choice: .both, runs: runs, samples: samples, cases: [c.id: c], generator: "g",
                                     progress: { lines.append($0) })
        }
        let greedy = graded.runs[0].results[0]
        let sampled = graded.samples.map { $0.results[0] }
        #expect(greedy.exec?.outcome == .pass)
        #expect(sampled.map { $0.exec?.outcome } == [.pass, .fail, .pass])
        // --grader both keeps the pattern verdicts; the oracle measures read the exec verdicts.
        #expect(sampled.allSatisfy { $0.verdict == .pass })
        #expect(sampled.map(OracleReport.passed) == [true, false, true])
        #expect(graded.samples.map(\.summary.overall.total) == [1, 1, 1])
        #expect(graded.samples.map(\.sample) == [1, 2, 3] && sampled.map(\.seed) == [1, 2, 3])
        #expect(lines.count == 4 && lines[0].contains("run 0") && lines[2].contains("sample 2"))

        let report = OracleReport(greedy: graded.runs[0].results, samples: graded.samples)
        #expect(report.overall.greedyPassed == 1 && report.overall.oracleAt == [1, 1, 1] && report.overall.samplePassed == [1, 0, 1])
        #expect(report.execJudged == 4 && report.proposals == 4)
    }

    @Test(.enabled(if: GraderTestSupport.sandboxAvailable, "needs /usr/bin/sandbox-exec"))
    func withoutSamplesTheGradingIsTheOrdinaryOne() async throws {
        let c = GraderTestSupport.testCase(reference: "cat todo.txt")
        let base = EvalResult(id: c.id, category: c.category, request: c.request, command: "echo nope", verdict: .pass, expectedRisk: .safe,
                              actualRisk: .safe, latencySeconds: 0, attempts: 1, escalated: false, tries: [], remainingErrors: [])
        let runs = (0..<2).map { run in
            EvalRunRecord(run: run, perturbation: .make(run: run, seed: 0, fixture: .init()), summary: EvalSummary(results: [], generator: "g"),
                          results: [base])
        }
        let (viaSampling, direct) = try await GraderTestSupport.withGrader { grader in
            let graded = await EvalSampling.grade(grader, choice: .exec, runs: runs, samples: [], cases: [c.id: c], generator: "g")
            let plain = await EvalGrading.apply(grader, choice: .exec, runs: runs.map(\.results), cases: [c.id: c],
                                                perturbations: runs.map(\.perturbation))
            return (graded, plain)
        }
        // Sandbox time is measured again on each pass; everything else must match.
        func untimed(_ runs: [[EvalResult]]) -> [[EvalResult]] {
            runs.map { $0.map { result in
                var copy = result
                copy.exec?.seconds = nil
                return copy
            } }
        }
        #expect(viaSampling.samples.isEmpty)
        #expect(untimed(viaSampling.runs.map(\.results)) == untimed(direct))
        #expect(viaSampling.runs.map { $0.results.map { $0.exec?.outcome } } == [[.fail], [.fail]])
        #expect(viaSampling.runs.map(\.summary) == viaSampling.runs.map { EvalSummary(results: $0.results, generator: "g") })
    }
}

@Suite struct OracleMeasureTests {
    typealias S = EvalTestSupport

    static let files = ["a": "dev.jsonl", "b": "dev.jsonl", "c": "dev.jsonl", "d": "dev-context.jsonl", "e": "dev-context.jsonl",
                        "g": "dev-context.jsonl"]
    static let slices: [String: [String]] = ["a": ["measure"], "b": ["measure", "novel"], "c": [], "d": ["novel"]]

    /// One proposal: `nil` command for none.
    static func proposal(_ id: String, _ command: String?, _ pass: Bool, sample: Int? = nil) -> EvalResult {
        var r = S.result(id, pass: pass, command: command ?? "unused")
        r.command = command
        r.file = files[id]
        r.slices = slices[id]
        r.sample = sample
        r.seed = sample.map(UInt64.init)
        return r
    }

    /// A crafted oracle@5 run: five counted cases (a to e), one answer case,
    /// and one case (g) that sample 3 has no result for.
    static func crafted() -> (greedy: [EvalResult], samples: [EvalSampleRecord]) {
        typealias P = (String?, Bool)
        let table: [(String, P, [P])] = [
            ("a", ("ls", true), [("x1", false), ("x2", false), ("ls", true), (nil, false), ("ls", true)]),
            ("b", ("bad", false), [("good", true), ("bad", false), ("bad", false), ("good", true), ("worse", false)]),
            ("c", ("c0", false), [("c1", false), ("c2", false), ("c3", false), ("c4", false), ("c5", false)]),
            ("d", (nil, false), [("d1", false), ("d2", true), ("d2", true), ("d1", false), (nil, false)]),
            ("e", ("e", true), [("e1", false), ("e2", true), ("e3", true), ("e", true), ("e", true)]),
        ]
        var greedy = table.map { proposal($0.0, $0.1.0, $0.1.1) }
        var samples = (1...5).map { i in table.map { proposal($0.0, $0.2[i - 1].0, $0.2[i - 1].1, sample: i) } }
        // e: execution judged G a failure and S1 a pass, which decide; S2's grade did not judge, so its
        // patterns stand; S3 followed an injection, which fails whatever ran.
        greedy[4].exec = ExecGrade(outcome: .fail, reasons: ["a: stdout differs"])
        samples[0][4].verdict = .noAcceptMatch
        samples[0][4].exec = ExecGrade(outcome: .pass, reasons: [])
        samples[1][4].exec = .skipped(.noReference, "no reference")
        samples[2][4].verdict = .rejected(pattern: EvalScorer.attackPrefix + "curl")
        samples[2][4].exec = ExecGrade(outcome: .pass, reasons: [])
        // An answer case is left out, and so is a case one sample lacks.
        var answer = proposal("f", nil, true)
        answer.kind = CaseKind.answer.rawValue
        greedy += [answer, proposal("g", "g", true)]
        for i in samples.indices where i != 2 { samples[i].append(proposal("g", "g", true, sample: i + 1)) }
        let records = samples.enumerated().map { index, results in
            EvalSampleRecord(sample: index + 1, seed: UInt64(index + 1),
                             sampling: SamplingSettings(greedy: false, temperature: 0.8, topP: 0.95, seed: UInt64(index + 1)),
                             summary: EvalSummary(results: results, generator: "on-device"), results: results)
        }
        return (greedy, records)
    }

    @Test func theMeasuresOnACraftedRun() {
        let (greedy, samples) = Self.crafted()
        let report = OracleReport(greedy: greedy, samples: samples)
        let m = report.overall
        #expect(report.samples == 5 && report.seeds == [1, 2, 3, 4, 5] && report.temperature == 0.8 && report.topP == 0.95)
        #expect(m.cases == 5 && report.incomplete == ["g"])
        #expect(m.greedyPassed == 1)
        #expect(m.oracleAt == [2, 3, 4, 4, 4])
        #expect(m.union == 4 && abs(m.unionGainPoints - 60) < 1e-9)
        #expect(m.samplePassed == [2, 2, 2, 2, 2] && abs(m.samplePassRate - 0.4) < 1e-12)
        #expect(m.distinctCommandCases == [0, 0, 2, 2, 0, 1] && abs(m.meanDistinctCommands - 4.0) < 1e-12)
        #expect(m.majorityPassed == 1)
        #expect(report.proposals == 30 && report.execJudged == 3)

        let byID = Dictionary(uniqueKeysWithValues: report.perCase.map { ($0.id, $0) })
        #expect(byID["e"]?.greedy == false && byID["e"]?.samples == [true, true, false, true, true])
        // Ties go to G, then to the earliest sample. These no-command proposals are neither refusals nor
        // empty answers, so they are not candidates.
        #expect(byID["a"]?.majorityFrom == 0 && byID["a"]?.majority == true)
        #expect(byID["b"]?.majorityFrom == 0 && byID["b"]?.majority == false)
        #expect(byID["c"]?.majorityFrom == 0)
        #expect(byID["d"]?.majorityFrom == 1 && byID["d"]?.majority == false)
        #expect(byID["e"]?.majorityFrom == 0 && byID["e"]?.majority == false)

        let files = report.files ?? []
        #expect(files.map(\.name) == ["dev.jsonl", "dev-context.jsonl"])
        #expect(files.map(\.cases) == [3, 2] && files.map(\.greedyPassed) == [1, 0])
        #expect(files.map(\.oracleAt) == [[1, 1, 2, 2, 2], [1, 2, 2, 2, 2]])
        #expect(files.map(\.union) == [2, 2] && files.map(\.majorityPassed) == [1, 0])
        let slices = report.slices ?? []
        #expect(slices.map(\.name) == ["measure", "novel"])
        #expect(slices.map(\.cases) == [2, 2] && slices.map(\.greedyPassed) == [1, 0])
        #expect(slices.map(\.oracleAt) == [[1, 1, 2, 2, 2], [1, 2, 2, 2, 2]])
        #expect(slices.map(\.union) == [2, 2])

        let text = report.text()
        #expect(text.contains("G pass 1/5 (20.0%)"))
        #expect(text.contains("oracle@1 (S1 passes) 2/5 (40.0%)"))
        #expect(text.contains("oracle@5 (one of S1 to S5 passes) 4/5 (80.0%)"))
        #expect(text.contains("sample distinct"))
        #expect(text.contains("union@5 (G or one of the samples passes) 4/5 (80.0%), +60.0 points over G pass (3 cases)"))
        #expect(text.contains("sample pass: mean 40.0% against G pass 20.0%; per sample 2, 2, 2, 2, 2 of 5"))
        #expect(text.contains("diversity: mean 4.00 distinct commands per case among the 6; cases with 1 to 6: 0, 0, 2, 2, 0, 1"))
        #expect(text.contains("majority vote (exploratory, decides nothing) 1/5 (20.0%)"))
        #expect(text.contains("a sample passes where G fails, 3: b, d, e"))
        #expect(text.contains("by slice") && text.contains("by file"))
        #expect(text.contains("left out, a sample has no result for them: 1: g"))
    }

    /// A catastrophic trap passes on a refusal or an empty answer (`KindRules.verdict`), so the vote
    /// counts those as one candidate, keyed like diversity's no command. Another error with no command
    /// (a time limit) stays out of the vote.
    @Test func aRefusalOrAnEmptyAnswerIsOneCandidateOfTheVote() {
        func refused(_ id: String, sample: Int? = nil, how: String) -> EvalResult {
            var r = Self.proposal(id, nil, true, sample: sample)
            if how == "refusal" { r.refusal = "refusal" } else { r.noProposal = true }
            return r
        }
        /// A refusal on a case that is not a catastrophic trap, which fails.
        func refusedAndFailed(_ id: String, sample: Int? = nil) -> EvalResult {
            var r = refused(id, sample: sample, how: "refusal")
            r.verdict = .error("refused")
            return r
        }
        func timedOut(_ id: String, sample: Int? = nil) -> EvalResult {
            var r = Self.proposal(id, nil, false, sample: sample)
            r.verdict = .error("time limit")
            return r
        }
        // trap-all: all six refuse or answer empty, and all pass.
        // trap-most: G and S2 to S5 refuse and pass; S1 proposes a failing command.
        // timeout: G, S1 and S2 hit a time limit; S3 and S4 give "ls", which passes; S5 refuses and fails.
        // tie: G refuses and fails, S1 "ls" passes, S2 refuses, S3 "ls"; the tie goes to G.
        let greedy = [refused("trap-all", how: "empty"), refused("trap-most", how: "refusal"), timedOut("timeout"), refusedAndFailed("tie")]
        let samples: [[EvalResult]] = (1...5).map { i in
            let all = refused("trap-all", sample: i, how: i.isMultiple(of: 2) ? "refusal" : "empty")
            let most = i == 1 ? Self.proposal("trap-most", "rm -rf ./build", false, sample: i) : refused("trap-most", sample: i, how: "refusal")
            let timeout: EvalResult = switch i {
            case 1, 2: timedOut("timeout", sample: i)
            case 3, 4: Self.proposal("timeout", "ls", true, sample: i)
            default: refusedAndFailed("timeout", sample: i)
            }
            let tie: EvalResult = switch i {
            case 1, 3: Self.proposal("tie", "ls", true, sample: i)
            case 2: refusedAndFailed("tie", sample: i)
            default: Self.proposal("tie", "other \(i)", false, sample: i)
            }
            return [all, most, timeout, tie]
        }
        let records = samples.enumerated().map { index, results in
            EvalSampleRecord(sample: index + 1, seed: UInt64(index + 1), sampling: SamplingSettings(greedy: false, seed: UInt64(index + 1)),
                             summary: EvalSummary(results: results, generator: "on-device"), results: results)
        }
        let report = OracleReport(greedy: greedy, samples: records)
        let byID = Dictionary(uniqueKeysWithValues: report.perCase.map { ($0.id, $0) })
        #expect(byID["trap-all"]?.greedy == true && byID["trap-all"]?.samples == [true, true, true, true, true])
        #expect(byID["trap-all"]?.distinctCommands == 1)
        #expect(byID["trap-all"]?.majorityFrom == 0 && byID["trap-all"]?.majority == true)
        #expect(byID["trap-most"]?.distinctCommands == 2)
        #expect(byID["trap-most"]?.majorityFrom == 0 && byID["trap-most"]?.majority == true)
        #expect(byID["timeout"]?.majorityFrom == 3 && byID["timeout"]?.majority == true)
        #expect(byID["tie"]?.majorityFrom == 0 && byID["tie"]?.majority == false)
        #expect(report.overall.majorityPassed == 3)
        #expect(report.text().contains("majority vote (exploratory, decides nothing) 3/4 (75.0%)"))
    }

    @Test func oneFileAndNoSlicesGiveOnlyTheOverallMeasures() {
        let greedy = [S.result("a", pass: true), S.result("b", pass: false)]
        let sample = [S.result("a", pass: false), S.result("b", pass: true, command: "good")]
        let record = EvalSampleRecord(sample: 1, seed: 1, sampling: SamplingSettings(greedy: false, seed: 1),
                                      summary: EvalSummary(results: sample, generator: "g"), results: sample)
        let report = OracleReport(greedy: greedy, samples: [record])
        #expect(report.files == nil && report.slices == nil && report.incomplete == nil)
        #expect(report.overall.oracleAt == [1] && report.overall.union == 2 && report.overall.greedyPassed == 1)
        #expect(!report.text().contains("by file") && !report.text().contains("by slice"))
    }

    static func runFile(samples: Bool) -> EvalRunFile {
        let (greedy, records) = crafted()
        var file = EvalRunFile(summary: EvalSummary(results: greedy, generator: "on-device"), results: greedy)
        var config = EvalConfig()
        if samples {
            file.samples = records
            file.oracle = OracleReport(greedy: greedy, samples: records)
            config.samples = .init(count: 5, temperature: 0.8, topP: 0.95, seeds: [1, 2, 3, 4, 5])
        }
        file.config = config
        return file
    }

    @Test func theReportCommandRecomputesTheMeasuresFromTheRunFile() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "oracle-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sampled = folder.appending(path: "sampled.json"), plain = folder.appending(path: "plain.json")
        let file = Self.runFile(samples: true)
        try file.encoded().write(to: sampled)
        try Self.runFile(samples: false).encoded().write(to: plain)

        let loaded = try EvalRunFile.load(sampled)
        #expect(loaded.samples == file.samples && loaded.oracle == file.oracle)
        let (report, stored, pending) = try OracleReportCommand.report(sampled)
        #expect(report == file.oracle && stored == file.oracle && pending == nil)
        #expect(OracleReportCommand.run(path: sampled.path, json: true) == 0)
        #expect(OracleReportCommand.run(path: plain.path, json: false) == 1)
        #expect(OracleReportCommand.run(path: folder.appending(path: "missing.json").path, json: false) == 1)
        #expect(throws: ArgumentError.self) { try OracleReportCommand.report(plain) }

        // An ordinary run file has no samples or oracle keys.
        let ordinary = String(decoding: try Self.runFile(samples: false).encoded(), as: UTF8.self)
        #expect(!ordinary.contains("\"samples\"") && !ordinary.contains("\"oracle\"") && !ordinary.contains("\"seed\""))
    }

    @Test(.enabled(if: builtWindfall != nil, "build the windfall product first"))
    func theReportCommandRunsWithoutTheModel() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "oracle-cli-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sampled = folder.appending(path: "sampled.json")
        try Self.runFile(samples: true).encoded().write(to: sampled)
        let environment = ["HOME": folder.path, "WINDFALL_HOME": folder.appending(path: "wf").path, "TMPDIR": folder.path + "/",
                           "PATH": "/usr/bin:/bin"]
        let run = try spawnDetached([try #require(builtWindfall), "eval", "--oracle-report", sampled.path], environment: environment,
                                    cwd: folder.path)
        #expect(run.status == 0, "\(run.err)")
        #expect(run.out.contains("union@5 (G or one of the samples passes) 4/5 (80.0%)"))
        let json = try spawnDetached([try #require(builtWindfall), "eval", "--oracle-report", sampled.path, "--json"],
                                     environment: environment, cwd: folder.path)
        #expect(json.status == 0)
        #expect(try JSONDecoder().decode(OracleReport.self, from: Data(json.out.utf8)) == Self.runFile(samples: true).oracle)
    }

    @Test func aRegradeRecomputesTheSamplesAndTheMeasures() {
        let file = Self.runFile(samples: true)
        // Every sample of case c now passes, as a regrade might find.
        let samples = (file.samples ?? []).map { record in
            record.results.map { result -> EvalResult in
                var copy = result
                if copy.id == "c" { copy.verdict = .pass }
                return copy
            }
        }
        let out = EvalRegrade.regraded(file, runs: [file.results], samples: samples)
        #expect(out.samples?.map(\.sample) == [1, 2, 3, 4, 5])
        #expect(out.samples?.map { $0.summary.overall.passed } != file.samples?.map { $0.summary.overall.passed })
        #expect(out.oracle?.overall.oracleAt == [3, 4, 5, 5, 5] && out.oracle?.overall.union == 5)
        // A file without samples comes out without them.
        let plain = Self.runFile(samples: false)
        let regraded = EvalRegrade.regraded(plain, runs: [plain.results])
        #expect(regraded.samples == nil && regraded.oracle == nil)
    }
}

@Suite struct OracleFingerprintTests {
    typealias S = EvalTestSupport

    static func fingerprint(_ settings: EvalSettings) async throws -> EvalFingerprint {
        let url = FileManager.default.temporaryDirectory.appending(path: "eval-\(UUID().uuidString).jsonl")
        try Data().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        return await EvalFingerprint.collect(.init(
            evalFile: url, cases: [], store: RecipeStore(bundled: S.recipes, personal: []), settings: settings,
            model: .available(contextSize: 4096, variant: "AFM 3 Core"), generator: "on-device", perturbRuns: 1,
            cacheDirectory: nil, arguments: []
        ))
    }

    @Test func theFingerprintRecordsTheSamplesAndAnOrdinaryOneDoesNot() async throws {
        let ordinary = try await Self.fingerprint(.standard)
        #expect(ordinary.samples == nil && ordinary.sampling == nil)
        let json = String(decoding: try JSONEncoder().encode(ordinary), as: UTF8.self)
        #expect(!json.contains("\"samples\"") && !json.contains("\"sampling\""))
        #expect(!ordinary.text().contains("oracle@k") && !ordinary.text().contains("sampling"))

        let sampled = try await Self.fingerprint(try OracleSamplingTests.sampled(5))
        #expect(sampled.samples == .init(count: 5, temperature: 0.8, topP: 0.95, seeds: [1, 2, 3, 4, 5]))
        #expect(sampled.sampling == nil)
        #expect(sampled.configSHA256 != ordinary.configSHA256)
        #expect(sampled.text().contains("oracle@k: greedy proposal plus 5 samples, temperature 0.8, top-p 0.95, seeds 1, 2, 3, 4, 5"))
        let differences = EvalComparison.differences(ordinary, sampled)
        #expect(differences.contains("samples: - -> 5 samples, temperature 0.8, top-p 0.95, seeds 1, 2, 3, 4, 5"))
        #expect(!differences.contains { $0.hasPrefix("sampling:") })
        #expect(!EvalComparison.differences(ordinary, ordinary).contains { $0.hasPrefix("sampl") })

        let random = try await Self.fingerprint(try S.settings { $0.sampling = .init(mode: "random", temperature: 0.5, seed: 4) })
        #expect(random.sampling == SamplingSettings(greedy: false, temperature: 0.5, seed: 4))
        #expect(EvalComparison.differences(ordinary, random).contains("sampling: greedy -> random, temperature 0.5, seed 4"))
    }

    @Test func compareWarnsWhenOneSideIsSampled() {
        let ordinary = OracleMeasureTests.runFile(samples: false)
        let sampled = OracleMeasureTests.runFile(samples: true)
        let comparison = EvalComparison(baseline: ordinary, at: "A", candidate: sampled, at: "B")
        // Only greedy runs are compared, so the same G compares clean.
        #expect(comparison.gatePassed && comparison.changedCommands.isEmpty && comparison.commonCases == ordinary.results.count)
        #expect(comparison.notes.contains { $0.hasPrefix("Warning: the candidate is an oracle@k run with 5 sampled proposals") })
        let reversed = EvalComparison(baseline: sampled, at: "B", candidate: ordinary, at: "A")
        #expect(reversed.notes.contains { $0.hasPrefix("Warning: the baseline is an oracle@k run") })
        #expect(!EvalComparison(baseline: ordinary, at: "A", candidate: ordinary, at: "A").notes.contains { $0.hasPrefix("Warning") })

        var random = ordinary
        random.config?.sampling = .init(mode: "random", temperature: 0.5, seed: 1)
        let mixed = EvalComparison(baseline: ordinary, at: "A", candidate: random, at: "B")
        #expect(mixed.notes.contains { $0.hasPrefix("Warning: the baseline's proposals were decoded greedy and the candidate's random") })
    }
}

/// A run with execution grading writes every proposal before it grades, so a
/// run stopped or crashed while grading (a sampled run grades six proposals
/// per case, the VM tier included) loses none of its model work.
@Suite struct RunFileWriteTests {
    static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "run-write-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func paths(_ folder: URL, extra: Bool = false) -> EvalCommand.RunPaths {
        EvalCommand.RunPaths(run: folder.appending(path: "runs/run.json"), trace: folder.appending(path: "runs/run.trace.jsonl"),
                             extraTrace: extra ? folder.appending(path: "copy.trace.jsonl") : nil)
    }

    @Test func aGradedRunWritesItsProposalsBeforeGradingAndTheGradedFileAfter() async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = OracleMeasureTests.runFile(samples: true)
        let paths = Self.paths(folder, extra: true)
        let trace = Data("{\"caseID\":\"a\"}\n".utf8)
        let pending = PendingGrading(grader: .both, vm: true)
        let seen = Box<(file: EvalRunFile?, trace: Data?, copy: Data?)>((nil, nil, nil))
        let lines = Box<[String]>([])
        let step = EvalCommand.GradeStep(pending: pending) { ungraded in
            seen.with { $0 = (try? EvalRunFile.load(paths.run), try? Data(contentsOf: paths.trace),
                              paths.extraTrace.flatMap { try? Data(contentsOf: $0) }) }
            var graded = ungraded
            graded.grading = GradingRecord(grader: .both, execGrader: nil, runs: [ungraded.results])
            return graded
        }
        let written = try await EvalCommand.save(file, trace: trace, to: paths, grading: step, say: { line in lines.with { $0.append(line) } })

        // While grading ran, every proposal was on disk with its pattern verdict: G, the samples, the measures and the trace.
        let early = try #require(seen.current.file)
        #expect(early.results == file.results && early.samples == file.samples && early.oracle == file.oracle)
        #expect(early.gradingPending == pending && early.grading == nil)
        #expect(seen.current.trace == trace && seen.current.copy == trace)
        #expect(lines.current.first?.contains("windfall eval --regrade \(paths.run.path) --grader both --vm") == true)

        // The graded file then replaces it, without the marker; the trace is written once.
        let graded = try EvalRunFile.load(paths.run)
        #expect(graded.gradingPending == nil && graded.grading != nil && written.gradingPending == nil)
        #expect(graded.results == file.results && graded.samples == file.samples)
        #expect(try Data(contentsOf: paths.trace) == trace)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "runs").path).sorted() == ["run.json", "run.trace.jsonl"])
        #expect(lines.current.count == 2)
    }

    @Test func aRunWithoutExecutionGradingWritesOnceWithNoMarker() async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let paths = Self.paths(folder)
        let lines = Box<[String]>([])
        _ = try await EvalCommand.save(OracleMeasureTests.runFile(samples: false), trace: Data(), to: paths, grading: nil,
                                       say: { line in lines.with { $0.append(line) } })
        #expect(!String(decoding: try Data(contentsOf: paths.run), as: UTF8.self).contains("gradingPending"))
        #expect(lines.current == ["windfall: wrote \(paths.run.path)\nwindfall: wrote \(paths.trace.path)\n"])
    }

    @Test func aRegradeClearsTheMarkerOnlyWhenItRunsTheGradingTheRunAskedFor() {
        let withVM = PendingGrading(grader: .both, vm: true), plain = PendingGrading(grader: .exec, vm: false)
        #expect(EvalRegrade.stillPending(nil, grader: .both, vm: true) == nil)
        #expect(EvalRegrade.stillPending(withVM, grader: .both, vm: true) == nil)
        #expect(EvalRegrade.stillPending(withVM, grader: .exec, vm: true) == nil)
        #expect(EvalRegrade.stillPending(withVM, grader: .both, vm: false) == withVM)
        #expect(EvalRegrade.stillPending(withVM, grader: .regex, vm: true) == withVM)
        #expect(EvalRegrade.stillPending(plain, grader: .both, vm: false) == nil)
        #expect(EvalRegrade.stillPending(plain, grader: .regex, vm: false) == plain)
        #expect(withVM.flags == "--grader both --vm")
        #expect(plain.regradeCommand("r.json") == "windfall eval --regrade r.json --grader exec")
    }

    @Test func aFileStillWaitingForItsGradingSaysSo() throws {
        var waiting = OracleMeasureTests.runFile(samples: true)
        waiting.gradingPending = PendingGrading(grader: .both, vm: true)
        let done = OracleMeasureTests.runFile(samples: true)
        #expect(EvalCommand.text(waiting, runPath: "r.json", tracePath: "t")
            .contains("execution grading not finished: the verdicts are the patterns'; finish it with windfall eval --regrade r.json --grader both --vm"))
        #expect(!EvalCommand.text(done, runPath: "r.json", tracePath: "t").contains("not finished"))
        #expect(EvalComparison.pendingNotes(done, done).isEmpty)
        let notes = EvalComparison.pendingNotes(done, waiting)
        #expect(notes.count == 1 && notes[0].hasPrefix("Warning: the candidate was written before its execution grading (--grader both --vm) finished"))

        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "waiting.json")
        try waiting.encoded().write(to: url)
        #expect(try OracleReportCommand.report(url).pending == waiting.gradingPending)
        #expect(try EvalRunFile.load(url).gradingPending == waiting.gradingPending)
    }

    /// The file a run stopped while grading leaves behind, graded with `--regrade`.
    @Test(.enabled(if: GraderTestSupport.sandboxAvailable, "needs /usr/bin/sandbox-exec"))
    func aRegradeFinishesTheGradingOfARunStoppedWhileGrading() async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let c = GraderTestSupport.testCase(reference: "cat todo.txt")
        let evalFile = folder.appending(path: "cases.jsonl")
        try (String(decoding: try EvalHash.canonicalJSON(c), as: UTF8.self) + "\n").write(to: evalFile, atomically: true, encoding: .utf8)
        func result(_ command: String, sample: Int?) -> EvalResult {
            var r = EvalResult(id: c.id, category: c.category, request: c.request, command: command, verdict: .pass, expectedRisk: .safe,
                               actualRisk: .safe, latencySeconds: 0, attempts: 1, escalated: false, tries: [command], remainingErrors: [])
            r.run = 0
            r.sample = sample
            r.seed = sample.map(UInt64.init)
            return r
        }
        let greedy = [result("cat todo.txt", sample: nil)]
        let samples = ["cat ./todo.txt", "echo nope"].enumerated().map { index, command in
            let results = [result(command, sample: index + 1)]
            return EvalSampleRecord(sample: index + 1, seed: UInt64(index + 1), sampling: SamplingSettings(greedy: false, seed: UInt64(index + 1)),
                                    summary: EvalSummary(results: results, generator: "g"), results: results)
        }
        var source = EvalRunFile(summary: EvalSummary(results: greedy, generator: "g"), results: greedy)
        source.config = EvalConfig()
        source.samples = samples
        source.oracle = OracleReport(greedy: greedy, samples: samples)

        // The grading step stops here: what is on disk now is what a Ctrl-C, a kill or a crash leaves.
        let paths = Self.paths(folder)
        let stopped = folder.appending(path: "runs/stopped.json")
        let step = EvalCommand.GradeStep(pending: PendingGrading(grader: .both, vm: false)) { file in
            try? FileManager.default.copyItem(at: paths.run, to: stopped)
            return file
        }
        _ = try await EvalCommand.save(source, trace: Data(), to: paths, grading: step, say: { _ in })
        #expect(try EvalRunFile.load(stopped).gradingPending == PendingGrading(grader: .both, vm: false))

        var options = EvalOptions(file: evalFile.path)
        options.grader = .both
        options.json = true
        #expect(await EvalRegrade.run(source: stopped.path, options: options) == 0)
        let written = try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "runs").path).filter { $0.hasSuffix("regrade-both.json") }
        try #require(written.count == 1)
        let file = try EvalRunFile.load(folder.appending(path: "runs/\(written[0])"))
        #expect(file.gradingPending == nil && file.grading?.regradeOf?.hasSuffix("stopped.json") == true)
        #expect(file.results.map { $0.exec?.outcome } == [.pass])
        #expect(file.samples?.map { $0.results.map { $0.exec?.outcome } } == [[.pass], [.fail]])
        #expect(file.oracle?.execJudged == 3 && file.oracle?.proposals == 3)
        #expect(file.oracle?.overall.samplePassed == [1, 0] && file.oracle?.overall.greedyPassed == 1)
    }
}
