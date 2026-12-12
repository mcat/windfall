import Foundation
import FoundationModels
import Testing
import WindfallApp
import WindfallKit
import WindfallModel
import WindfallRecall
@testable import WindfallCLI

/// Each EvalConfig knob must reach the stage it controls.
@Suite struct EvalKnobTests {
    typealias S = EvalTestSupport

    @Test func defaultConfigSendsTheSamePromptAsThePlainGenerator() async throws {
        let scripted = ScriptedResponder(["ls -lS"])
        let factory = S.factory(.standard, responder: scripted)
        _ = try await S.propose(factory)
        let evalCall = try #require(scripted.calls.current.first)

        let plainCalls = ScriptedResponder(["ls -lS"])
        var plain = OnDeviceGenerator(counter: EstimatedTokenCounter(), contextSize: { 4096 })
        plain.responder = plainCalls.responder
        let examples = BM25Retriever(recipes: S.recipes).top(Agent.exampleCount, for: "find big files here").map(\.recipe)
        _ = try await plain.propose(GenerationRequest(request: "find big files here", context: S.context, examples: examples))
        let plainCall = try #require(plainCalls.calls.current.first)

        #expect(evalCall.instructions == plainCall.instructions)
        #expect(evalCall.prompt == plainCall.prompt)
        #expect(evalCall.options == plainCall.options)
    }

    @Test func examplesKnobSetsHowManyExamplesTheModelSees() async throws {
        for k in [0, 2, 5] {
            let scripted = ScriptedResponder(["ls"])
            let factory = S.factory(try S.settings { $0.examples = k }, responder: scripted)
            _ = try await S.propose(factory)
            let call = try #require(scripted.calls.current.first)
            #expect(call.examplesUsed.count == k)
            let shown = call.instructions.components(separatedBy: "\ncommand: ").count - 1
            #expect(shown == k)
            #expect(call.instructions.contains("Examples:") == (k > 0))
        }
    }

    @Test func listingKnobCapsTheListing() async throws {
        let scripted = ScriptedResponder(["ls"])
        let factory = S.factory(try S.settings { $0.listing = 2 }, responder: scripted)
        _ = try await S.propose(factory)
        let call = try #require(scripted.calls.current.first)
        #expect(call.listingCount == 2)
        #expect(call.instructions.contains("files here: README.md, output.log\n"))
    }

    @Test func promptVariantAndFileReplaceTheRules() async throws {
        let minimal = ScriptedResponder(["ls"])
        _ = try await S.propose(S.factory(try S.settings { $0.promptVariant = "minimal" }, responder: minimal))
        let call = try #require(minimal.calls.current.first)
        #expect(call.instructions.hasPrefix("You write ONE zsh command for macOS 27 that does what the user asks.\n\nContext:"))
        #expect(!call.instructions.contains("Rules:"))

        let file = FileManager.default.temporaryDirectory.appending(path: "rules-\(UUID().uuidString).txt")
        try "Write one command. Nothing else.".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        let custom = ScriptedResponder(["ls"])
        _ = try await S.propose(S.factory(try S.settings { $0.promptFile = file.path }, responder: custom))
        #expect(try #require(custom.calls.current.first).instructions.hasPrefix("Write one command. Nothing else.\n\nContext:"))
    }

    @Test func synonymsKnobTurnsQueryExpansionOff() async throws {
        let on = try S.settings()
        let off = try S.settings { $0.synonyms = false }
        #expect(on.bm25.expandSynonyms && !off.bm25.expandSynonyms)
        // "erase" matches the delete recipe only through the synonym table.
        let request = "erase stuff"
        #expect(!BM25Retriever(recipes: S.recipes, parameters: on.bm25).top(4, for: request).isEmpty)
        #expect(BM25Retriever(recipes: S.recipes, parameters: off.bm25).top(4, for: request).isEmpty)

        let scripted = ScriptedResponder(["ls"])
        let factory = S.factory(off, responder: scripted)
        _ = try await S.propose(factory, request)
        #expect(try #require(scripted.calls.current.first).examplesUsed.isEmpty)
    }

    @Test func bm25KnobsChangeScores() async throws {
        func scores(_ edit: @escaping (inout EvalConfig) -> Void) async throws -> [Double] {
            let factory = S.factory(try S.settings(edit), responder: ScriptedResponder(["ls"]))
            _ = try await S.propose(factory)
            return factory.recorder.finish().retrieved.map(\.score)
        }
        let base = try await scores { _ in }
        #expect(try S.settings { $0.bm25.k1 = 2.5 }.bm25.k1 == 2.5)
        #expect(try S.settings { $0.bm25.b = 0.1 }.bm25.b == 0.1)
        #expect(try await scores { $0.bm25.k1 = 2.5 } != base)
        #expect(try await scores { $0.bm25.b = 0.1 } != base)
    }

    @Test func retryKnobsControlRetries() async throws {
        func calls(_ commands: [String], _ edit: @escaping (inout EvalConfig) -> Void) async throws -> Int {
            let scripted = ScriptedResponder(commands)
            _ = try await S.propose(S.factory(try S.settings(edit), responder: scripted))
            return scripted.calls.current.count
        }
        #expect(try await calls(["ls bad", "ls"]) { _ in } == 2)
        #expect(try await calls(["ls bad", "ls"]) { $0.retry.maxRetries = 0 } == 1)
        #expect(try await calls(["ls bad", "ls bad", "ls"]) { $0.retry.maxRetries = 2 } == 3)
        #expect(try await calls(["ls warn", "ls"]) { _ in } == 1)
        #expect(try await calls(["ls warn", "ls"]) { $0.retry.triggers = ["error", "warning"] } == 2)
        #expect(try await calls(["ls bad", "ls"]) { $0.retry.triggers = ["warning"] } == 1)
    }

    @Test func samplingKnobSetsGenerationOptions() async throws {
        let scripted = ScriptedResponder(["ls"])
        let settings = try S.settings { $0.sampling = .init(mode: "random", temperature: 0.5, topK: 10, seed: 7) }
        _ = try await S.propose(S.factory(settings, responder: scripted))
        let options = try #require(scripted.calls.current.first).options
        #expect(options == GenerationOptions(samplingMode: .random(top: 10, seed: 7), temperature: 0.5, maximumResponseTokens: 300))
        #expect(options != OnDeviceGenerator().options)

        let nucleus = try S.settings { $0.sampling = .init(mode: "random", topP: 0.9, seed: 1) }
        #expect(nucleus.sampling.generationOptions() == GenerationOptions(samplingMode: .random(probabilityThreshold: 0.9, seed: 1), maximumResponseTokens: 300))
    }

    @Test func escalationKnobReachesTheAgent() async throws {
        let onFailure = FixedRemote(command: "ls -la")
        let out = try await S.propose(S.factory(try S.settings { $0.escalation = "onFailure" },
                                                responder: ScriptedResponder(["ls bad"]), remote: onFailure))
        #expect(out.escalated)
        #expect(out.proposal.command == "ls -la")
        #expect(onFailure.calls.current == 1)

        let never = FixedRemote(command: "ls -la")
        let kept = try await S.propose(S.factory(.standard, responder: ScriptedResponder(["ls bad"]), remote: never))
        #expect(!kept.escalated)
        #expect(never.calls.current == 0)

        let always = FixedRemote(command: "pwd")
        let scripted = ScriptedResponder(["ls"])
        let sent = try await S.propose(S.factory(try S.settings { $0.escalation = "always" }, responder: scripted, remote: always))
        #expect(sent.proposal.command == "pwd")
        #expect(scripted.calls.current.isEmpty)
    }

    @Test func fixtureKnobsSetTheShownCwd() throws {
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        let plainCase = EvalCase(id: "p", category: "files", request: "x", cwdFixture: "plain", acceptAny: ["x"], rejectAll: [], expectedRisk: .safe)
        var repoCase = plainCase
        repoCase.cwdFixture = "repo"

        func cwd(_ testCase: EvalCase, run: Int = 0, _ edit: @escaping (inout EvalConfig) -> Void = { _ in }) throws -> String {
            let settings = try S.settings(edit)
            let runner = EvalCaseRunner(factory: S.factory(settings, responder: ScriptedResponder(["ls"])), fixtures: fixtures)
            let perturbation = EvalPerturbation.make(run: run, seed: settings.config.perturbSeed, fixture: settings.config.fixture)
            return runner.context(for: testCase, perturbation: perturbation).cwd
        }
        #expect(try cwd(plainCase) == "~/project")
        #expect(try cwd(repoCase) == "~/app")
        #expect(try cwd(plainCase) { $0.fixture.cwdRoot = "/Users/me" } == "/Users/me/project")
        #expect(try cwd(plainCase) { $0.fixture.plainFolder = "work" } == "~/work")
        #expect(try cwd(plainCase) { $0.fixture.cwdRoot = "real" } == fixtures.plain.path)
        #expect(try cwd(plainCase, run: 1) != "~/project")
        #expect(try cwd(plainCase, run: 1).hasPrefix("~/"))
        #expect(try cwd(plainCase, run: 1) == cwd(plainCase, run: 1))
    }

    @Test func pinnedPromptIsTheSameForTwoFixtureFolders() async throws {
        let a = try EvalFixtures()
        let b = try EvalFixtures()
        defer { a.remove(); b.remove() }
        #expect(a.root != b.root)
        let testCase = EvalCase(id: "g", category: "git", request: "show the last commit", cwdFixture: "repo", acceptAny: ["git"], rejectAll: [], expectedRisk: .safe)
        var prompts: [String] = []
        for fixtures in [a, b] {
            let scripted = ScriptedResponder(["git log -1"])
            let runner = EvalCaseRunner(factory: S.factory(.standard, responder: scripted), fixtures: fixtures)
            let (result, records) = await runner.run(testCase, perturbation: .pinned(.init()))
            #expect(result.passed)
            #expect(records.count == 1)
            let call = try #require(scripted.calls.current.first)
            #expect(!call.instructions.contains(fixtures.root.path))
            prompts.append(call.instructions + "\n\n" + call.prompt)
        }
        #expect(prompts[0] == prompts[1])
        #expect(prompts[0].contains("cwd: ~/app\ngit: branch main, uncommitted changes"))
    }

    @Test func exampleTemplateKnobChangesOnlyTheExamples() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "examples-\(UUID().uuidString).txt")
        try "Q: {request}\nA: {command}".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }

        let scripted = ScriptedResponder(["ls"])
        _ = try await S.propose(S.factory(try S.settings { $0.exampleTemplateFile = file.path }, responder: scripted))
        let call = try #require(scripted.calls.current.first)
        #expect(call.instructions.contains("Q: "))
        #expect(call.instructions.contains("\nA: "))
        #expect(!call.instructions.contains("\nrequest: "))
        #expect(call.prompt == "request: find big files here")
    }

    @Test func retryTemplateKnobChangesOnlyTheRetry() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "retry-\(UUID().uuidString).txt")
        try "Prev:{previousLead}{previous}{previousTrail}\n{issues?}Problems:\n{issues}\n{dryRun}\nAgain."
            .write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }

        let baseline = ScriptedResponder(["ls bad", "ls"])
        _ = try await S.propose(S.factory(try S.settings(), responder: baseline))
        let scripted = ScriptedResponder(["ls bad", "ls"])
        _ = try await S.propose(S.factory(try S.settings { $0.retryTemplateFile = file.path }, responder: scripted))
        let calls = scripted.calls.current
        #expect(calls.count == 2)
        #expect(calls[0].prompt == "request: find big files here")
        #expect(calls[0].instructions == baseline.calls.current[0].instructions)
        #expect(calls[1].prompt
            == "request: find big files here\n\nPrev: ls bad\nProblems:\n- bad flag Fix: drop it\nAgain.")
    }

    @Test func synonymFileKnobReachesTheRetriever() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "synonyms-\(UUID().uuidString).json")
        try #"{"groups":[["delete","obliterate"]]}"#.write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }

        let settings = try S.settings { $0.synonymFile = file.path }
        #expect(settings.synonymTable != nil)
        let factory = S.factory(settings, responder: ScriptedResponder(["ls"]))
        #expect(!factory.retriever.top(4, for: "obliterate").isEmpty)
        let plain = S.factory(try S.settings(), responder: ScriptedResponder(["ls"]))
        #expect(plain.retriever.top(4, for: "obliterate").isEmpty)
    }
}
