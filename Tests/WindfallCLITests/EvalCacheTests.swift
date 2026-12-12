import Foundation
import FoundationModels
import Testing
import WindfallKit
import WindfallModel
@testable import WindfallCLI

@Suite struct EvalCacheTests {
    static func temporaryCache(osBuild: String = "26B131", variant: String = "AFM 3 Core") -> ResponseCache {
        let folder = FileManager.default.temporaryDirectory.appending(path: "cache-\(UUID().uuidString)", directoryHint: .isDirectory)
        return ResponseCache(directory: folder, osBuild: osBuild, modelVariant: variant)
    }

    static func call(instructions: String = "rules", prompt: String = "request: x", options: GenerationOptions = SamplingSettings.standard.generationOptions(), contextSize: Int = 4096) -> ModelCall {
        ModelCall(instructions: instructions, prompt: prompt, options: options, tokenCount: 10, contextSize: contextSize, examplesUsed: [], listingCount: 0)
    }

    @Test func everyKeyPartMatters() throws {
        let cache = Self.temporaryCache()
        let base = try #require(cache.key(for: Self.call(), sampling: .standard))
        #expect(cache.key(for: Self.call(), sampling: .standard) == base)
        #expect(cache.key(for: Self.call(instructions: "rules!"), sampling: .standard) != base)
        #expect(cache.key(for: Self.call(prompt: "request: y"), sampling: .standard) != base)
        #expect(cache.key(for: Self.call(contextSize: 8192), sampling: .standard) != base)
        #expect(Self.temporaryCache(osBuild: "26C1").key(for: Self.call(), sampling: .standard) != base)
        #expect(Self.temporaryCache(variant: "AFM 3 Core Advanced").key(for: Self.call(), sampling: .standard) != base)
        let seeded = SamplingSettings(greedy: false, temperature: 0.5, seed: 1)
        let seededKey = cache.key(for: Self.call(options: seeded.generationOptions()), sampling: seeded)
        #expect(seededKey != nil && seededKey != base)
    }

    @Test func unrepeatableOrMismatchedCallsAreNotCached() {
        let cache = Self.temporaryCache()
        let unseeded = SamplingSettings(greedy: false, temperature: 0.5)
        #expect(cache.key(for: Self.call(options: unseeded.generationOptions()), sampling: unseeded) == nil)
        // The options sent must be the ones the settings describe.
        let seeded = SamplingSettings(greedy: false, seed: 1)
        #expect(cache.key(for: Self.call(), sampling: seeded) == nil)
    }

    @Test func secondIdenticalCallIsReplayed() async throws {
        let cache = Self.temporaryCache()
        defer { try? FileManager.default.removeItem(at: cache.directory) }
        let live = ScriptedResponder(["first", "second"])
        let recorder = EvalRecorder()
        let responder = EvalResponder.make(live: live.responder, cache: cache, sampling: .standard, recorder: recorder)
        recorder.begin()
        let one = try await responder(Self.call())
        #expect(recorder.finish().pending?.cache == "miss")
        let two = try await responder(Self.call())
        #expect(recorder.finish().pending?.cache == "hit")
        #expect(one == two)
        #expect(one.command == "first")
        #expect(live.calls.current.count == 1)
        _ = try await responder(Self.call(prompt: "request: other"))
        #expect(live.calls.current.count == 2)
    }

    @Test func repeatableErrorsAreReplayedPassingOnesAreNot() async throws {
        let cache = Self.temporaryCache()
        defer { try? FileManager.default.removeItem(at: cache.directory) }
        let attempts = Box(0)
        let guardrail: OnDeviceGenerator.Responder = { _ in
            attempts.with { $0 += 1 }
            throw WindfallModelError.guardrailViolation
        }
        let recorder = EvalRecorder()
        let responder = EvalResponder.make(live: guardrail, cache: cache, sampling: .standard, recorder: recorder)
        for _ in 0..<2 {
            await #expect(throws: WindfallModelError.guardrailViolation) { _ = try await responder(Self.call()) }
        }
        #expect(attempts.current == 1)

        let busy: OnDeviceGenerator.Responder = { _ in
            attempts.with { $0 += 1 }
            throw WindfallModelError.rateLimited
        }
        let flaky = EvalResponder.make(live: busy, cache: cache, sampling: .standard, recorder: recorder)
        for _ in 0..<2 {
            await #expect(throws: WindfallModelError.rateLimited) { _ = try await flaky(Self.call(prompt: "request: busy")) }
        }
        #expect(attempts.current == 3)

        // A parsing failure maps to a generic error but still repeats, so it is replayed with its message.
        let decoding: OnDeviceGenerator.Responder = { _ in
            attempts.with { $0 += 1 }
            throw GeneratedContent.ParsingError(rawContent: #"{"command": "pgrep slack"}"#, debugDescription: "no explanation")
        }
        let parse = EvalResponder.make(live: decoding, cache: cache, sampling: .standard, recorder: recorder)
        var messages: [String] = []
        for _ in 0..<2 {
            do { _ = try await parse(Self.call(prompt: "request: parse")) } catch { messages.append(error.localizedDescription) }
        }
        #expect(attempts.current == 4)
        #expect(messages.count == 2 && messages[0] == messages[1])
        #expect(CachedModelError(mapped: .generic("x"), raw: WindfallModelError.generic("x")) == nil)
    }

    @Test func cacheReplaysAWholeCaseThroughTheAgent() async throws {
        let cache = Self.temporaryCache()
        defer { try? FileManager.default.removeItem(at: cache.directory) }
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        let testCase = EvalCase(id: "c", category: "files", request: "find big files here", cwdFixture: "plain",
                                acceptAny: [#"\bls\b"#], rejectAll: [], expectedRisk: .safe)
        let live = ScriptedResponder(["ls bad", "ls -lS"])
        let runner = EvalCaseRunner(factory: EvalTestSupport.factory(.standard, responder: live, cache: cache), fixtures: fixtures)
        let (first, firstRecords) = await runner.run(testCase, perturbation: .pinned(.init()))
        let (second, secondRecords) = await runner.run(testCase, perturbation: .pinned(.init()))
        #expect(live.calls.current.count == 2)
        #expect(first.command == second.command)
        #expect(first.verdict == second.verdict)
        #expect(first.tries == ["ls bad", "ls -lS"])
        #expect(firstRecords.map(\.cache) == ["miss", "miss"])
        #expect(secondRecords.map(\.cache) == ["hit", "hit"])
        #expect(second.cacheHits == 2 && second.modelCalls == 2)
    }
}
