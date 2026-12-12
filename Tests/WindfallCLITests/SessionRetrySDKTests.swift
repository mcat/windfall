import Foundation
import FoundationModels
import Testing
import WindfallApp
import WindfallKit
@testable import WindfallModel
import WindfallRecall
import WindfallRisk
@testable import WindfallCLI

/// A language model with no model behind it. Its executor answers each
/// request the SDK sends from a script, so the SDK's own
/// `LanguageModelSession` runs as it does on a real model: it keeps the
/// transcript, parses the answer into the schema and adds up the usage.
/// The backend records every request with its transcript, schema, options
/// and context options. No model is called.
final class ScriptedBackend: @unchecked Sendable {
    /// What one request held, as text.
    struct Request: Sendable, Equatable {
        /// The transcript, one line per entry: "I:" and the instructions,
        /// "P:" and a prompt, "R:" and an answer.
        var entries: [String]
        /// Each prompt's options and response format, in order.
        var promptSettings: [String]
        var schema: String
        var options: String
        var contextOptions: String

        /// The last prompt's text.
        var prompt: String { entries.last { $0.hasPrefix("P:") }.map { String($0.dropFirst(2)) } ?? "" }
    }

    /// What the executor sends back for a request.
    enum Reply: Sendable {
        /// Text, counted as 3 output tokens, then the usage when given.
        case text(String, usage: Usage? = nil)
        /// An error before any output.
        case fail(any Error & Sendable)
    }

    struct Usage: Sendable {
        var input: Int
        var cached: Int
        var output: Int
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var backends: [String: ScriptedBackend] = [:]

    /// A backend with its own id, which its model and executor carry.
    static func make(_ script: @escaping @Sendable (_ index: Int, _ request: Request) -> Reply) -> ScriptedBackend {
        let backend = ScriptedBackend(script)
        lock.withLock { backends[backend.id] = backend }
        return backend
    }

    static func backend(_ id: String) -> ScriptedBackend? { lock.withLock { backends[id] } }

    let id = UUID().uuidString
    private let lock = NSLock()
    private let script: @Sendable (Int, Request) -> Reply
    private var log: [Request] = []

    private init(_ script: @escaping @Sendable (Int, Request) -> Reply) { self.script = script }

    var model: ScriptedLanguageModel { ScriptedLanguageModel(id: id) }
    var requests: [Request] { lock.withLock { log } }

    func reply(to request: LanguageModelExecutorGenerationRequest) -> Reply {
        var entries: [String] = []
        var promptSettings: [String] = []
        for entry in request.transcript {
            switch entry {
            case .instructions(let instructions): entries.append("I:" + Self.text(instructions.segments))
            case .prompt(let prompt):
                entries.append("P:" + Self.text(prompt.segments))
                promptSettings.append(String(describing: prompt.options) + " | " + String(describing: prompt.responseFormat))
            case .response(let response): entries.append("R:" + Self.text(response.segments))
            default: entries.append("entry:" + String(describing: entry))
            }
        }
        let seen = Request(
            entries: entries, promptSettings: promptSettings,
            schema: request.schema.map { String(describing: $0) } ?? "none",
            options: String(describing: request.generationOptions),
            contextOptions: String(describing: request.contextOptions)
        )
        let index = lock.withLock {
            log.append(seen)
            return log.count - 1
        }
        return script(index, seen)
    }

    static func text(_ segments: [Transcript.Segment]) -> String {
        segments.map { segment in
            switch segment {
            case .text(let text): text.content
            case .structure(let structure): "structure:" + structure.content.jsonString
            default: "segment:" + String(describing: segment)
            }
        }.joined()
    }

    /// An answer in the command schema, with an example choice when the
    /// request's schema asks for one.
    static func answer(_ command: String, for request: Request, usage: Usage? = nil) -> Reply {
        let choice = request.schema.contains(ExampleChoice.property) ? #""basedOnExample":"1","# : ""
        return .text(#"{\#(choice)"command":"\#(command)","explanation":"does it"}"#, usage: usage)
    }
}

struct ScriptedLanguageModel: LanguageModel {
    typealias Executor = ScriptedExecutor
    let id: String
    var capabilities: LanguageModelCapabilities { LanguageModelCapabilities([.guidedGeneration]) }
    var executorConfiguration: ScriptedExecutor.Configuration { .init(id: id) }
}

struct ScriptedExecutor: LanguageModelExecutor {
    struct Configuration: Hashable, Sendable { var id: String }
    struct Missing: Error {}
    typealias Model = ScriptedLanguageModel
    let id: String

    init(configuration: Configuration) throws { id = configuration.id }

    func prewarm(model: ScriptedLanguageModel, transcript: Transcript) {}

    nonisolated(nonsending) func respond(
        to request: LanguageModelExecutorGenerationRequest, model: ScriptedLanguageModel,
        streamingInto channel: LanguageModelExecutorGenerationChannel
    ) async throws {
        guard let backend = ScriptedBackend.backend(id) else { throw Missing() }
        switch backend.reply(to: request) {
        case .fail(let error):
            throw error
        case .text(let text, let usage):
            await channel.send(.response(action: .appendText(text, tokenCount: 3)))
            if let usage {
                await channel.send(.response(action: .updateUsage(
                    input: .init(totalTokenCount: usage.input, cachedTokenCount: usage.cached),
                    output: .init(totalTokenCount: usage.output, reasoningTokenCount: 0)
                )))
            }
        }
    }
}

/// `HarnessFeatures.sessionRetry` through the SDK's own `LanguageModelSession`
/// (Evals/experiments/session-retry.md, check N3), on a scripted model with
/// no model behind it: what the SDK is sent for a first attempt and a turn,
/// which turn errors fall back, and the token counts and replay mark the
/// trace gets. The requests, examples and commands are made up for the test.
@Suite struct SessionRetrySDKTests {
    static let examples = [
        Recipe(request: "make the widget report", command: "echo widget-report", tags: ["text"], risk: .safe),
        Recipe(request: "count the widget lines", command: "wc -l widget-notes.txt", tags: ["text"], risk: .safe),
    ]
    static let context = ShellContext(cwd: "/Users/me/widgets", shell: "/bin/zsh", osVersion: "macOS 27.2.0",
                                      dirListing: ["widget-notes.txt", "widget-folder/"])
    static let issue = ValidationIssue(severity: .error, message: "bad flag", fixHint: "drop it")
    static let request = GenerationRequest(request: "make the widget summary", context: context, examples: examples)

    static func retry(after proposal: Proposal) -> GenerationRequest {
        var next = request
        next.previousCommand = proposal.command
        next.feedback = [issue]
        next.session = proposal.session
        return next
    }

    /// A generator on the scripted model, with its live responder wrapped to
    /// record each call it is given.
    static func generator(_ backend: ScriptedBackend, on: Bool, exampleChoice: Bool = false,
                          calls: Box<[ModelCall]>? = nil) -> OnDeviceGenerator {
        let model = SessionModel.custom(backend.model)
        var generator = OnDeviceGenerator(model: model, name: "lab", budget: 100_000, counter: EstimatedTokenCounter(), contextSize: { 4096 })
        generator.builder.features.sessionRetry = on
        generator.builder.features.exampleChoice = exampleChoice
        let live = generator.responder
        generator.responder = { call in
            calls?.with { $0.append(call) }
            return try await live(call)
        }
        return generator
    }

    static func describe(_ options: GenerationOptions) -> String { String(describing: options) }

    // MARK: what the SDK is sent

    /// The first attempt reaches the SDK as the switch-off call does: the
    /// same transcript, prompt settings, schema, options and context options,
    /// and those are the call's own instructions, prompt and options.
    @Test(arguments: [false, true])
    func theFirstCallReachesTheSDKAsTheSwitchOffCall(exampleChoice: Bool) async throws {
        var sent: [ScriptedBackend.Request] = []
        var given: [ModelCall] = []
        for on in [false, true] {
            let backend = ScriptedBackend.make { _, request in ScriptedBackend.answer("echo widget-done", for: request) }
            let calls = Box<[ModelCall]>([])
            let proposal = try await Self.generator(backend, on: on, exampleChoice: exampleChoice, calls: calls).propose(Self.request)
            #expect(proposal.command == "echo widget-done")
            #expect(backend.requests.count == 1)
            sent += backend.requests
            given += calls.current
        }
        let (off, on) = (sent[0], sent[1])
        #expect(off == on)
        #expect(off.entries == ["I:" + given[0].instructions, "P:" + given[0].prompt])
        #expect(off.options == Self.describe(given[0].options))
        #expect(off.schema.contains(ExampleChoice.property) == exampleChoice)
        #expect(given[1].instructions == given[0].instructions && given[1].prompt == given[0].prompt)
        #expect(Self.describe(given[1].options) == Self.describe(given[0].options))
    }

    /// The retry reaches the SDK as the next turn of the first attempt's
    /// session: the first exchange, then the feedback alone, with the first
    /// call's schema, options and context options.
    @Test func theTurnReachesTheSDKInTheSameSession() async throws {
        let backend = ScriptedBackend.make { index, request in ScriptedBackend.answer(index == 0 ? "echo widget-first" : "echo widget-second", for: request) }
        let generator = Self.generator(backend, on: true)
        let first = try await generator.propose(Self.request)
        let second = try await generator.propose(Self.retry(after: first))
        let requests = backend.requests
        #expect(requests.count == 2)
        #expect(requests[1].entries.count == 4)
        #expect(Array(requests[1].entries.prefix(2)) == requests[0].entries)
        #expect(requests[1].entries[2].hasPrefix("R:") && requests[1].entries[2].contains("echo widget-first"))
        #expect(requests[1].prompt == PromptText.feedback(previous: "echo widget-first", issues: [Self.issue]))
        #expect(requests[1].schema == requests[0].schema && requests[1].options == requests[0].options)
        #expect(requests[1].contextOptions == requests[0].contextOptions)
        #expect(requests[1].promptSettings == [requests[0].promptSettings[0], requests[0].promptSettings[0]])
        #expect(second.command == "echo widget-second")
    }

    // MARK: which turn errors fall back

    /// An answer that comes back and cannot be read into the schema ends the
    /// retry as the switch-off retry's would: no fallback and no third call.
    @Test func anAnswerThatCannotBeReadEndsTheRetry() async throws {
        var errors: [WindfallModelError] = []
        for on in [false, true] {
            let backend = ScriptedBackend.make { index, request in
                index == 0 ? ScriptedBackend.answer("echo widget-first", for: request) : .text("this is no command")
            }
            let calls = Box<[ModelCall]>([])
            let generator = Self.generator(backend, on: on, calls: calls)
            let first = try await generator.propose(Self.request)
            do {
                _ = try await generator.propose(Self.retry(after: first))
                Issue.record("the retry answered")
            } catch let error as WindfallModelError {
                errors.append(error)
            }
            #expect(backend.requests.count == 2)
            #expect(calls.current.map(\.sessionUse) == (on ? [.opens, .continues] : [nil, nil]))
        }
        #expect(errors.count == 2 && errors[0] == errors[1])
        if case .generic = errors.first {} else { Issue.record("not the parse failure: \(errors)") }
    }

    /// A turn the SDK turns away before answering, with the context full or
    /// a rate limit, falls back to the fresh retry.
    @Test func aTurnTurnedAwayBeforeAnsweringFallsBack() async throws {
        let errors: [(any Error & Sendable, SessionFallback)] = [
            (LanguageModelError.contextSizeExceeded(.init(contextSize: 4096, tokenCount: 5000, debugDescription: "full")), .contextFull),
            (LanguageModelError.rateLimited(.init(resetDate: nil, debugDescription: "busy")), .sessionError),
        ]
        for (error, reason) in errors {
            let backend = ScriptedBackend.make { index, request in
                index == 1 ? .fail(error) : ScriptedBackend.answer("echo widget-\(index)", for: request)
            }
            let calls = Box<[ModelCall]>([])
            let generator = Self.generator(backend, on: true, calls: calls)
            let first = try await generator.propose(Self.request)
            let second = try await generator.propose(Self.retry(after: first))
            #expect(calls.current.map(\.sessionUse) == [.opens, .continues, .fallback(reason)])
            #expect(backend.requests.map(\.entries.count) == [2, 4, 2])
            #expect(second.command == "echo widget-2")
        }
    }

    // MARK: token counts

    /// With no usage from the model, the SDK still counts the answer's
    /// output tokens; that is no report, and the session has no counts.
    @Test func aModelThatReportsNoUsageGivesNoCounts() async throws {
        let backend = ScriptedBackend.make { index, request in ScriptedBackend.answer("echo widget-\(index)", for: request) }
        let generator = Self.generator(backend, on: true)
        let first = try await generator.propose(Self.request)
        let session = try #require(first.session?.object as? CommandSession)
        #expect(session.lastUsage == nil)
        _ = try await generator.propose(Self.retry(after: first))
        #expect(session.lastUsage == nil)
    }

    /// A call's counts are its own response's, not the session's running
    /// total, which also holds every earlier turn.
    @Test func aTurnsCountsAreItsOwn() async throws {
        let backend = ScriptedBackend.make { index, request in
            ScriptedBackend.answer("echo widget-\(index)", for: request,
                                   usage: index == 0 ? .init(input: 100, cached: 5, output: 10) : .init(input: 150, cached: 90, output: 12))
        }
        let generator = Self.generator(backend, on: true)
        let first = try await generator.propose(Self.request)
        let session = try #require(first.session?.object as? CommandSession)
        #expect(session.lastUsage == SessionUsage(cachedTokenCount: 5, totalTokenCount: 110))
        _ = try await generator.propose(Self.retry(after: first))
        #expect(session.lastUsage == SessionUsage(cachedTokenCount: 90, totalTokenCount: 162))
    }

    // MARK: the eval

    typealias S = EvalTestSupport

    static let recipes = [
        Recipe(request: "size up the widget folder", command: "du -sh widget-folder", tags: ["files", "size"], risk: .safe),
        Recipe(request: "list the widget folder", command: "ls widget-folder", tags: ["files"], risk: .safe),
    ]
    static let testCase = EvalCase(id: "x-widget-001", category: "files", request: "size up the widget folder", cwdFixture: "plain",
                                   acceptAny: [#"^du -sh widget-folder$"#], rejectAll: [], expectedRisk: .safe)

    static func factory(_ backend: ScriptedBackend, on: Bool, cache: ResponseCache? = nil) throws -> EvalAgentFactory {
        let settings = try S.settings {
            $0.features.sessionRetry = on
            $0.retry.maxRetries = 1
        }
        return EvalAgentFactory(
            settings: settings, retriever: BM25Retriever(recipes: Self.recipes, parameters: settings.bm25), recorder: EvalRecorder(),
            live: OnDeviceGenerator.responder(for: .custom(backend.model)), liveText: { _ in throw CancellationError() }, cache: cache,
            counter: EstimatedTokenCounter(), contextSize: { 4096 }, validator: ScriptedValidator(), escalation: settings.escalation
        )
    }

    static func run(_ backend: ScriptedBackend, on: Bool, cache: ResponseCache? = nil) async throws -> (EvalResult, [AttemptRecord]) {
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        return await EvalCaseRunner(factory: try factory(backend, on: on, cache: cache), fixtures: fixtures)
            .run(Self.testCase, perturbation: .pinned(.init()))
    }

    static func trace(_ records: [AttemptRecord]) throws -> String {
        String(decoding: try TraceWriter.data(records), as: UTF8.self)
    }

    /// The kind of call a request is: a first attempt, a same-session turn or a fresh retry.
    enum Kind { case first, turn, fresh }
    static func kind(_ request: ScriptedBackend.Request) -> Kind {
        if request.entries.count > 2 { return .turn }
        return request.prompt.contains("Your previous command") ? .fresh : .first
    }

    /// In the eval, a turn whose answer cannot be read fails the retry as the
    /// switch-off retry does: the same calls, command and verdict.
    @Test func inTheEvalAnUnreadableTurnIsNoFallback() async throws {
        var results: [(EvalResult, [AttemptRecord])] = []
        for on in [false, true] {
            let backend = ScriptedBackend.make { _, request in
                switch Self.kind(request) {
                case .first: ScriptedBackend.answer("du bad widget-folder", for: request)
                case .turn, .fresh: .text("this is no command")
                }
            }
            results.append(try await Self.run(backend, on: on))
            #expect(backend.requests.count == 2)
        }
        let (off, offRecords) = results[0]
        let (on, onRecords) = results[1]
        #expect(on.modelCalls == 2 && off.modelCalls == 2)
        #expect(on.command == off.command && on.passed == off.passed && !on.passed)
        #expect(onRecords.map(\.session) == ["opened", "turn"])
        #expect(onRecords.allSatisfy { $0.sessionFallback == nil && $0.sessionError == nil })
        #expect(onRecords[1].error == offRecords[1].error && onRecords[1].error != nil)
    }

    /// In the eval, a turn the session turns away before answering still
    /// falls back, with the reason the error's own kind gives.
    @Test func inTheEvalATurnTurnedAwayFallsBack() async throws {
        let errors: [(any Error & Sendable, String)] = [
            (LanguageModelError.contextSizeExceeded(.init(contextSize: 4096, tokenCount: 5000, debugDescription: "full")), "context-full"),
            (LanguageModelError.rateLimited(.init(resetDate: nil, debugDescription: "busy")), "session-error"),
            (LanguageModelSession.Error.concurrentRequests, "session-error"),
        ]
        for (error, reason) in errors {
            let backend = ScriptedBackend.make { _, request in
                switch Self.kind(request) {
                case .first: ScriptedBackend.answer("du bad widget-folder", for: request)
                case .turn: .fail(error)
                case .fresh: ScriptedBackend.answer("du -sh widget-folder", for: request)
                }
            }
            let (result, records) = try await Self.run(backend, on: true)
            #expect(records.map(\.session) == ["opened", "fallback"])
            #expect(records[1].sessionFallback == reason)
            #expect(result.modelCalls == 3 && result.passed)
        }
    }

    /// The trace gives each call its own counts, and the session's after it
    /// under their own names; with no usage reported it gives neither.
    @Test func theTraceGivesEachCallItsOwnCounts() async throws {
        let backend = ScriptedBackend.make { _, request in
            switch Self.kind(request) {
            case .first: ScriptedBackend.answer("du bad widget-folder", for: request, usage: .init(input: 100, cached: 5, output: 10))
            case .turn, .fresh: ScriptedBackend.answer("du -sh widget-folder", for: request, usage: .init(input: 150, cached: 90, output: 12))
            }
        }
        let (_, records) = try await Self.run(backend, on: true)
        #expect(records.map(\.session) == ["opened", "turn"])
        #expect(records[0].cachedTokenCount == 5 && records[0].totalTokenCount == 110)
        #expect(records[1].cachedTokenCount == 90 && records[1].totalTokenCount == 162)
        let lines = try Self.trace(records).split(separator: "\n").map(String.init)
        #expect(lines.count == 2)
        #expect(lines[0].contains(#""sessionCachedTokenCount":5"#) && lines[0].contains(#""sessionTotalTokenCount":110"#))
        #expect(lines[1].contains(#""sessionCachedTokenCount":95"#) && lines[1].contains(#""sessionTotalTokenCount":272"#))

        let silent = ScriptedBackend.make { _, request in
            ScriptedBackend.answer(Self.kind(request) == .first ? "du bad widget-folder" : "du -sh widget-folder", for: request)
        }
        let (_, quiet) = try await Self.run(silent, on: true)
        #expect(quiet.map(\.session) == ["opened", "turn"])
        #expect(quiet.allSatisfy { $0.cachedTokenCount == nil && $0.totalTokenCount == nil })
        #expect(!(try Self.trace(quiet)).contains("TokenCount"))
    }

    static func folder() -> URL { FileManager.default.temporaryDirectory.appending(path: "wf-session-sdk-\(UUID().uuidString)") }

    /// In a cached run, a turn whose session's replay of a cached answer got
    /// another answer says so in the trace; a replay that matched does not.
    @Test func aDivergedReplayIsMarkedInTheTrace() async throws {
        for diverges in [false, true] {
            let folder = Self.folder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let cache = ResponseCache(directory: folder, osBuild: "b", modelVariant: "m")
            let seed = ScriptedBackend.make { _, request in
                ScriptedBackend.answer(Self.kind(request) == .first ? "du bad widget-folder" : "du -s widget-folder", for: request)
            }
            _ = try await Self.run(seed, on: false, cache: cache)
            let backend = ScriptedBackend.make { _, request in
                switch Self.kind(request) {
                case .first: ScriptedBackend.answer(diverges ? "du bad -x widget-folder" : "du bad widget-folder", for: request)
                case .turn, .fresh: ScriptedBackend.answer("du -sh widget-folder", for: request)
                }
            }
            let (_, records) = try await Self.run(backend, on: true, cache: cache)
            #expect(records.map(\.session) == ["opened", "turn"])
            #expect(records.map(\.cache) == ["hit", "miss"])
            #expect(backend.requests.map(\.entries.count) == [2, 4])
            let lines = try Self.trace(records).split(separator: "\n").map(String.init)
            #expect(!lines[0].contains("sessionReplayDiverged"))
            #expect(lines[1].contains(#""sessionReplayDiverged":true"#) == diverges)
        }
    }
}
