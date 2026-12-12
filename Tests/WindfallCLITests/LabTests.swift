import Foundation
import FoundationModels
import Testing
import WindfallKit
import WindfallModel
import WindfallRecall
@testable import WindfallCLI

/// windfall-lab's flags, its entry point, and how a stand-in model shows up
/// in results, fingerprints and cache keys. No Core AI here: the stand-in is
/// a fake `LocalModel`.
@Suite struct LabArgumentTests {
    @Test func noLabFlagsLeavesTheLineAlone() throws {
        let line = ["eval", "--limit", "10", "--cache"]
        let (options, rest) = try LabArguments.split(line)
        #expect(options == LabOptions())
        #expect(rest == line)
    }

    @Test func labFlagsComeOutAnywhereBeforeDashes() throws {
        let (options, rest) = try LabArguments.split(["--model", "~/m/qwen3-4b", "eval", "--emulate", "core-advanced", "--limit", "3", "--reasoning", "model"])
        #expect(options == LabOptions(model: "~/m/qwen3-4b", emulation: .coreAdvanced, reasoning: .model))
        #expect(rest == ["eval", "--limit", "3"])
    }

    @Test("Each emulation mode parses", arguments: ContextEmulation.allCases)
    func emulationModes(mode: ContextEmulation) throws {
        let (options, _) = try LabArguments.split(["--model", "m", "--emulate", mode.rawValue, "eval"])
        #expect(options.emulation == mode)
    }

    @Test func defaultsAreCore3WithReasoningOff() throws {
        let (options, _) = try LabArguments.split(["--model", "m", "eval"])
        #expect(options.emulation == .core3)
        #expect(options.reasoning == .off)
    }

    @Test("Bad lab flags are errors", arguments: [
        ["--model"],
        ["--model", "--limit", "3"],
        ["--model", "m", "--emulate", "core4"],
        ["--model", "m", "--reasoning", "deep"],
        ["--emulate", "core3", "eval"],
        ["--reasoning", "off", "eval"],
    ])
    func errors(line: [String]) {
        #expect(throws: ArgumentError.self) { try LabArguments.split(line) }
    }

    @Test func wordsAfterDashesAndFlagValuesStay() throws {
        let (options, rest) = try LabArguments.split(["--label", "--model", "--model", "m", "--", "use", "--model", "x"])
        #expect(options.model == "m")
        #expect(rest == ["--label", "--model", "--", "use", "--model", "x"])
    }

    @Test func suitesPassThrough() throws {
        let line = ["suite", "risk", "--model", "m"]
        let (options, rest) = try LabArguments.split(line)
        #expect(options.model == nil)
        #expect(rest == line)
    }

    @Test func plainWindfallRejectsLabFlags() {
        #expect(throws: ArgumentError("--model works only in windfall-lab, the build with local stand-in models")) {
            try ArgumentParser.parse(["eval", "--model", "m"])
        }
    }

    @Test func onlyModelCommandsLoadTheModel() throws {
        func calls(_ line: [String]) throws -> Bool { try ArgumentParser.parse(line).command.callsModel }
        #expect(try calls(["eval"]))
        #expect(try calls(["list", "files"]))
        #expect(try calls(["explain", "ls"]))
        #expect(try !calls(["eval", "--compare", "a", "b"]))
        #expect(try !calls(["eval", "--retrieval"]))
        #expect(try !calls(["--help"]))
        #expect(try !calls(["doctor"]))
    }
}

@Suite struct LabMainTests {
    static func identity(name: String = "qwen3-0.6b", emulate: ContextEmulation = .core3, manifest: String = String(repeating: "a", count: 64),
                         reasoning: String = "off") -> LocalModelIdentity {
        LocalModelIdentity(
            backend: "coreai", name: name, manifestSHA256: manifest, emulate: emulate.rawValue,
            contextSize: emulate.fixedWindow ?? 8192, modelContextSize: 8192, reasoning: reasoning, schemaInPrompt: false,
            source: "Qwen/Qwen3-0.6B", compression: "4bit"
        )
    }

    static func fake(_ identity: LocalModelIdentity = identity()) -> LocalModel {
        LocalModel(identity: identity, model: .system, counter: EstimatedTokenCounter(charactersPerToken: 4))
    }

    /// Records the loader's calls.
    static func loader(_ calls: Box<[(URL, ContextEmulation, LocalReasoning)]>, fails: Bool = false) -> LocalModelLoader {
        { folder, emulation, reasoning in
            calls.with { $0.append((folder, emulation, reasoning)) }
            if fails { throw ArgumentError("no such export") }
            return fake(identity(emulate: emulation))
        }
    }

    @Test func noModelMeansNoLoad() async {
        let calls = Box<[(URL, ContextEmulation, LocalReasoning)]>([])
        #expect(await WindfallCLI.labMain(["--version"], load: Self.loader(calls)) == 0)
        #expect(calls.current.isEmpty)
    }

    @Test func compareDoesNotLoadTheModel() async {
        let calls = Box<[(URL, ContextEmulation, LocalReasoning)]>([])
        let status = await WindfallCLI.labMain(["--model", "/tmp/m", "eval", "--compare", "/nonexistent/a.json", "/nonexistent/b.json"], load: Self.loader(calls))
        #expect(status == 1)
        #expect(calls.current.isEmpty)
    }

    @Test func aBadCommandLineFailsBeforeLoading() async {
        let calls = Box<[(URL, ContextEmulation, LocalReasoning)]>([])
        #expect(await WindfallCLI.labMain(["--model", "/tmp/m", "eval", "--limit", "0"], load: Self.loader(calls)) == 2)
        #expect(calls.current.isEmpty)
    }

    @Test func tokensLoadsWithTheGivenModeAndNeedsATrace() async {
        let calls = Box<[(URL, ContextEmulation, LocalReasoning)]>([])
        let status = await WindfallCLI.labMain(["--model", "/tmp/m", "--emulate", "core-advanced", "--reasoning", "model", "tokens"], load: Self.loader(calls))
        #expect(status == 2)
        #expect(calls.current.count == 1)
        #expect(calls.current.first?.0.path == "/tmp/m")
        #expect(calls.current.first?.1 == .coreAdvanced)
        #expect(calls.current.first?.2 == .model)
    }

    @Test func aFailedLoadIsAnError() async {
        let calls = Box<[(URL, ContextEmulation, LocalReasoning)]>([])
        #expect(await WindfallCLI.labMain(["--model", "/tmp/m", "tokens", "t.jsonl"], load: Self.loader(calls, fails: true)) == 1)
        #expect(await WindfallCLI.labMain(["tokens", "t.jsonl"], load: Self.loader(calls)) == 2)
    }

    @Test func tokensComparesATracesCounts() async throws {
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        let testCase = EvalCase(id: "c", category: "files", request: "find big files here", cwdFixture: "plain",
                                acceptAny: [#"\bls\b"#], rejectAll: [], expectedRisk: .safe)
        let runner = EvalCaseRunner(factory: EvalTestSupport.factory(.standard, responder: ScriptedResponder(["ls bad", "ls -lS"])), fixtures: fixtures)
        let (_, records) = await runner.run(testCase, perturbation: .pinned(.init()))
        let url = FileManager.default.temporaryDirectory.appending(path: "trace-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        try TraceWriter.data(records).write(to: url)

        let loaded = try LabTokens.load(url)
        #expect(loaded.count == 2)
        #expect(await LabTokens.run(.init(trace: url.path), local: Self.fake()) == 0)

        let rows = [LabTokens.Row(caseID: "a", recorded: 100, standIn: 110), LabTokens.Row(caseID: "b", recorded: 3000, standIn: 2700)]
        let text = LabTokens.report(rows, generators: ["on-device"], standIn: "coreai/x", budget: 2800)
        #expect(text.contains("mean 1.000, min 0.900, median 1.100, max 1.100; mean absolute error 10.0%"))
        #expect(text.contains("over the 2800-token budget: recorded 1, coreai/x 0"))
        #expect(LabTokens.parse(["tokens", "t.jsonl"]) == .init(trace: "t.jsonl"))
        #expect(LabTokens.parse(["eval"]) == nil)
    }
}

@Suite struct LabEvalTests {
    typealias S = EvalTestSupport

    static func factory(_ local: LocalModel, responder: ScriptedResponder, cache: ResponseCache? = nil) -> EvalAgentFactory {
        var factory = S.factory(.standard, responder: responder, cache: cache)
        factory.local = local
        let window = local.contextSize
        factory.contextSize = { window }
        return factory
    }

    @Test func resultsAndTracesNameTheStandIn() async throws {
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        let testCase = EvalCase(id: "c", category: "files", request: "find big files here", cwdFixture: "plain",
                                acceptAny: [#"\bls\b"#], rejectAll: [], expectedRisk: .safe)
        let scripted = ScriptedResponder(["ls -lS"])
        let factory = Self.factory(LabMainTests.fake(), responder: scripted)
        #expect(factory.localName == "coreai/qwen3-0.6b@core3")
        #expect(factory.generator().name == "coreai/qwen3-0.6b@core3")
        let (result, records) = await EvalCaseRunner(factory: factory, fixtures: fixtures).run(testCase, perturbation: .pinned(.init()))
        #expect(result.generator == "coreai/qwen3-0.6b@core3")
        #expect(records.map(\.generator) == ["coreai/qwen3-0.6b@core3"])
        #expect(records.first?.contextSize == 4096)
        #expect(scripted.calls.current.first?.contextSize == 4096)
    }

    @Test("The emulated window sets the budget", arguments: [(ContextEmulation.core3, 2800), (.coreAdvanced, 6896)])
    func emulatedBudget(mode: ContextEmulation, budget: Int) {
        let local = LabMainTests.fake(LabMainTests.identity(emulate: mode))
        let window = Self.factory(local, responder: ScriptedResponder(["ls"])).generator().contextSize()
        #expect(window == mode.fixedWindow)
        #expect(PromptBudget.forContextSize(window) == budget)
    }

    @Test func systemGeneratorIsStillOnDevice() {
        let factory = S.factory(.standard, responder: ScriptedResponder(["ls"]))
        #expect(factory.localName == "on-device")
        #expect(factory.generator().name == "on-device")
        #expect(factory.generator().model.isSystem)
        #expect(EvalCaseRunner.generatorName(.onDevice) == "on-device")
        #expect(EvalCaseRunner.generatorName(.remote(provider: "fm", model: "pcc"), local: "coreai/x@core3") == "fm/pcc")
    }
}

@Suite struct LabCacheKeyTests {
    static func cache(local: LocalModelIdentity?, variant: String = "coreai/qwen3-0.6b") -> ResponseCache {
        ResponseCache(
            directory: FileManager.default.temporaryDirectory.appending(path: "cache-\(UUID().uuidString)", directoryHint: .isDirectory),
            osBuild: "26B131", modelVariant: variant, localModel: local.map(ResponseCache.localModelTag)
        )
    }

    static let call = EvalCacheTests.call()

    /// The key material before stand-ins existed, field for field.
    private struct OldKeyMaterial: Encodable {
        var format: Int
        var instructions: String
        var prompt: String
        var sampling: SamplingSettings
        var maximumResponseTokens: Int
        var schemaSHA256: String
        var osBuild: String
        var modelVariant: String
        var contextSize: Int
    }

    @Test func systemModelKeysAreUnchanged() throws {
        let cache = Self.cache(local: nil, variant: "AFM 3 Core")
        let old = EvalHash.sha256(json: OldKeyMaterial(
            format: ResponseCache.formatVersion, instructions: Self.call.instructions, prompt: Self.call.prompt,
            sampling: .standard, maximumResponseTokens: OnDeviceGenerator.maximumResponseTokens,
            schemaSHA256: ResponseCache.schemaSHA256, osBuild: "26B131", modelVariant: "AFM 3 Core", contextSize: Self.call.contextSize
        ))
        #expect(cache.key(for: Self.call, sampling: .standard) == old)
    }

    @Test func standInsNeverShareKeys() throws {
        let base = LabMainTests.identity()
        var otherManifest = base
        otherManifest.manifestSHA256 = String(repeating: "b", count: 64)
        var otherName = base
        otherName.name = "smollm3-3b"
        var otherEmulation = base
        otherEmulation.emulate = "none"
        var otherReasoning = base
        otherReasoning.reasoning = "model"
        var otherTemplate = base
        otherTemplate.templateProbeSHA256 = String(repeating: "d", count: 64)
        var otherRuntime = base
        otherRuntime.runtime = "coreai-models 0000000"
        let keys = try [nil, base, otherManifest, otherName, otherEmulation, otherReasoning, otherTemplate, otherRuntime].map {
            try #require(Self.cache(local: $0).key(for: Self.call, sampling: .standard))
        }
        #expect(Set(keys).count == keys.count)
        #expect(Self.cache(local: base).key(for: Self.call, sampling: .standard) == keys[1])
    }

    /// Core AI drops the seed, topK and topP, so a stand-in's random draws never repeat.
    @Test func standInRandomSamplingIsNeverCached() throws {
        let seeded = SamplingSettings(greedy: false, temperature: 1.0, topK: 40, seed: 42)
        let call = EvalCacheTests.call(options: seeded.generationOptions())
        #expect(Self.cache(local: LabMainTests.identity()).key(for: call, sampling: seeded) == nil)
        #expect(Self.cache(local: nil, variant: "AFM 3 Core").key(for: call, sampling: seeded) != nil)
        let noTemperature = SamplingSettings(greedy: false, topP: 0.9, seed: 1)
        #expect(Self.cache(local: LabMainTests.identity()).key(for: EvalCacheTests.call(options: noTemperature.generationOptions()), sampling: noTemperature) == nil)
        #expect(Self.cache(local: LabMainTests.identity()).key(for: Self.call, sampling: .standard) != nil)
    }

    @Test func standInSamplingWarning() throws {
        #expect(EvalCommand.standInSamplingWarning(.standard, caching: true) == nil)
        let hot = try #require(EvalCommand.standInSamplingWarning(SamplingSettings(greedy: false, temperature: 1.0, topK: 40, seed: 42), caching: true))
        #expect(hot.contains("ignores seed, topK and topP"))
        #expect(hot.contains("no seed"))
        #expect(hot.hasSuffix("--cache does not store these answers"))
        let cold = try #require(EvalCommand.standInSamplingWarning(SamplingSettings(greedy: false, topK: 40), caching: false))
        #expect(cold.contains("decodes greedily"))
        #expect(!cold.contains("--cache"))
    }

    @Test func entriesRecordTheStandIn() async throws {
        let cache = Self.cache(local: LabMainTests.identity())
        defer { try? FileManager.default.removeItem(at: cache.directory) }
        let key = try #require(cache.key(for: Self.call, sampling: .standard))
        cache.store(ResponseCache.Entry(key: key, call: Self.call, draft: RawDraft(command: "ls", explanation: ""), error: nil, seconds: 1, environment: cache))
        #expect(cache.load(key)?.localModel == cache.localModel)
        #expect(Self.cache(local: nil).load(key) == nil)
    }
}

@Suite struct LabFingerprintTests {
    static func fingerprint(local: LocalModelIdentity?, generator: String) async throws -> EvalFingerprint {
        let url = FileManager.default.temporaryDirectory.appending(path: "eval-\(UUID().uuidString).jsonl")
        try Data().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        return await EvalFingerprint.collect(.init(
            evalFile: url, cases: [], store: RecipeStore(bundled: EvalTestSupport.recipes, personal: []), settings: .standard,
            model: local == nil ? .available(contextSize: 4096, variant: "AFM 3 Core") : nil, generator: generator,
            local: local, perturbRuns: 1, cacheDirectory: nil, arguments: []
        ))
    }

    @Test func standInFieldsAreRecorded() async throws {
        let identity = LabMainTests.identity()
        let print = try await Self.fingerprint(local: identity, generator: identity.generatorName)
        #expect(print.generator == "coreai/qwen3-0.6b@core3")
        #expect(print.modelVariant == "coreai/qwen3-0.6b")
        #expect(print.contextSize == 4096)
        #expect(print.localModel == identity)
        #expect(print.text().contains("local model coreai/qwen3-0.6b (manifest aaaaaaaaaaaa, Qwen/Qwen3-0.6B, 4bit), emulate core3, window 4096 of 8192"))
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(print)) as? [String: Any]
        let local = json?["localModel"] as? [String: Any]
        #expect(local?["manifestSHA256"] as? String == identity.manifestSHA256)
        #expect(local?["emulate"] as? String == "core3")
    }

    @Test func systemFingerprintHasNoStandIn() async throws {
        let print = try await Self.fingerprint(local: nil, generator: "on-device")
        #expect(print.localModel == nil)
        #expect(print.modelVariant == "AFM 3 Core")
        let json = String(decoding: try JSONEncoder().encode(print), as: UTF8.self)
        #expect(!json.contains("localModel"))
        #expect(!print.text().contains("local model"))
    }

    @Test func compareShowsWhichStandInChanged() async throws {
        let core3 = LabMainTests.identity()
        var advanced = LabMainTests.identity(emulate: .coreAdvanced)
        advanced.manifestSHA256 = String(repeating: "c", count: 64)
        let a = try await Self.fingerprint(local: core3, generator: core3.generatorName)
        let b = try await Self.fingerprint(local: advanced, generator: advanced.generatorName)
        let afm = try await Self.fingerprint(local: nil, generator: "on-device")
        let differences = EvalComparison.differences(a, b)
        #expect(differences.contains("generator: coreai/qwen3-0.6b@core3 -> coreai/qwen3-0.6b@core-advanced"))
        #expect(differences.contains("local model: coreai/qwen3-0.6b aaaaaaaaaaaa -> coreai/qwen3-0.6b cccccccccccc"))
        #expect(differences.contains("emulation: core3 4096 -> core-advanced 8192"))
        var dated = core3
        dated.templateProbeSHA256 = String(repeating: "e", count: 64)
        dated.runtime = "coreai-models c8e00c01800b"
        let c = try await Self.fingerprint(local: dated, generator: dated.generatorName)
        let templateChange = EvalComparison.differences(a, c)
        #expect(templateChange.contains("chat template: - -> eeeeeeeeeeee"))
        #expect(templateChange.contains("stand-in runtime: - -> coreai-models c8e00c01800b"))
        #expect(c.text().contains(", template eeeeeeeeeeee"))
        #expect(differences.contains("context size: 4096 -> 8192"))
        let againstAFM = EvalComparison.differences(afm, a)
        #expect(againstAFM.contains("model: AFM 3 Core -> coreai/qwen3-0.6b"))
        #expect(againstAFM.contains("local model: - -> coreai/qwen3-0.6b aaaaaaaaaaaa"))
        #expect(!EvalComparison.differences(afm, afm).contains { $0.hasPrefix("local model") || $0.hasPrefix("emulation") || $0.hasPrefix("reasoning") })
    }
}

/// The commands that generate reach the stand-in, not the system model. The
/// stand-in's check throws before any session opens, so no model runs.
@Suite(.serialized) struct LabRoutingTests {
    struct Sentinel: Error, LocalizedError {
        var errorDescription: String? { "sentinel stand-in reached" }
    }

    /// A stand-in that records each call's prompt and then refuses it.
    static func sentinel(_ prompts: Box<[String]>) -> LocalModel {
        let model = SessionModel.custom(SystemLanguageModel.default) { _, prompt, _ in
            prompts.with { $0.append(prompt) }
            throw Sentinel()
        }
        return LocalModel(identity: LabMainTests.identity(), model: model, counter: EstimatedTokenCounter(charactersPerToken: 4))
    }

    static let context = ShellContext(cwd: "~/project", shell: "/bin/zsh", osVersion: "macOS 27.2.1", dirListing: ["README.md"])

    @Test func compositionGeneratesOnTheStandIn() async throws {
        let prompts = Box<[String]>([])
        let home = try TemporaryHome()
        let parts = Composition(options: GlobalOptions(noHistory: true), useHistory: false, local: Self.sentinel(prompts), warn: { _ in },
                                environment: home.environment)
        let agent = parts.agent(escalation: .never)
        await #expect(throws: (any Error).self) { _ = try await agent.propose("list the files here", context: Self.context) }
        #expect(prompts.current.count == 1)
        #expect(prompts.current.first?.contains("list the files here") == true)
        await #expect(throws: (any Error).self) { _ = try await agent.explain("ls -l", context: Self.context) }
        #expect(prompts.current.count == 2)
        #expect(prompts.current.last?.contains("ls -l") == true)
        #expect(parts.trace.entries.allSatisfy { $0.generator == "coreai/qwen3-0.6b@core3" })
    }

    /// Through windfall-lab's entry point, as `windfall-lab --model DIR "request"` and
    /// `explain` run, in a windfall home of the test's own with the outcome
    /// log on. That home has no config, so no remote: nothing leaves the Mac.
    /// `--no-history` keeps the failed request out of the outcome log as well
    /// as out of personal history.
    @Test func proposeAndExplainReachTheStandIn() async throws {
        let home = try TemporaryHome(outcomeLog: true)
        let prompts = Box<[String]>([])
        let model = Self.sentinel(prompts)
        let loader: LocalModelLoader = { _, _, _ in model }
        #expect(await WindfallCLI.labMain(["--model", "/tmp/m", "--no-history", "list the files here"], load: loader,
                                          environment: home.environment) == 1)
        #expect(prompts.current.count == 1)
        #expect(prompts.current.first?.contains("list the files here") == true)
        #expect(home.outcomeRecords.isEmpty, "--no-history: \(home.outcomeRecords)")
        #expect(!home.hasHistory)
        #expect(await WindfallCLI.labMain(["--model", "/tmp/m", "explain", "ls -l"], load: loader, environment: home.environment) == 1)
        #expect(prompts.current.count == 2)
        #expect(prompts.current.last?.contains("ls -l") == true)
        #expect(home.outcomeRecords.isEmpty)
        #expect(!home.hasHistory)
    }

    /// Without `--no-history` the same request is recorded, as before: it
    /// failed, so as an error, and nothing goes to personal history.
    @Test func aFailedRequestIsRecordedWithoutNoHistory() async throws {
        let home = try TemporaryHome(outcomeLog: true)
        let prompts = Box<[String]>([])
        let model = Self.sentinel(prompts)
        let loader: LocalModelLoader = { _, _, _ in model }
        #expect(await WindfallCLI.labMain(["--model", "/tmp/m", "list the files here"], load: loader, environment: home.environment) == 1)
        #expect(prompts.current.count == 1)
        let records = home.outcomeRecords
        #expect(records.count == 1)
        #expect(records.first?.mode == .direct && records.first?.decision == .error && records.first?.request == "list the files here")
        #expect(!home.hasHistory)
    }
}
