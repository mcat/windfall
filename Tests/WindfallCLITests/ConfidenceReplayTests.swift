import Foundation
import Testing
import WindfallApp
import WindfallKit
@testable import WindfallModel
@testable import WindfallCLI

struct ReplayRetriever: RecipeRetrieving {
    let hits: [ScoredRecipe]
    func top(_ k: Int, for request: String) -> [ScoredRecipe] { Array(hits.prefix(k)) }
}

struct ReplayPrimary: CommandGenerating {
    let name = "on-device"
    let command: String
    let requests = Box<[GenerationRequest]>([])

    func propose(_ request: GenerationRequest) async throws -> Proposal {
        requests.with { $0.append(request) }
        return Proposal(command: command, explanation: "local", source: .onDevice, examplesUsed: request.examples)
    }

    func explain(_ text: String, context: ShellContext) async throws -> String { "" }
}

struct ReplayClassifier: RiskClassifying {
    func assess(_ command: String) -> RiskAssessment { RiskAssessment(level: .safe) }
}

private let replayContext = ShellContext(cwd: "/tmp", shell: "/bin/zsh", osVersion: "macOS 27.2.0")

struct ReplayWarningValidator: CommandValidating {
    func validate(_ command: String) async -> [ValidationIssue] {
        [ValidationIssue(severity: .warning, message: "careful")]
    }
}

@Suite struct ConfidenceReplayTests {
    static let lowHits = [
        ScoredRecipe(recipe: Recipe(request: "unrelated words", command: "zzz", risk: .safe), score: 1),
    ]

    static func folder() -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "wf-confidence-replay-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    static func features() -> HarnessFeatures {
        var features = HarnessFeatures.baseline
        features.confidenceEscalation = true
        return features
    }

    static func agent(remote: RemoteGenerator, primary: ReplayPrimary) -> Agent {
        Agent(
            retriever: ReplayRetriever(hits: lowHits), primary: primary, remote: remote,
            validator: ReplayWarningValidator(), classifier: ReplayClassifier(),
            escalation: .onFailure, features: features()
        )
    }

    static func remote(host: String, directory: URL, mode: RemoteRecording.Mode) -> RemoteGenerator {
        var remote = RemoteGenerator(
            config: RemoteConfig(baseURL: "https://\(host)/v1", model: "pcc", provider: "fm"),
            session: ReplayURLProtocol.makeSession(), environment: [:]
        )
        remote.features = features()
        remote.recording = RemoteRecording(directory: directory, mode: mode)
        return remote
    }

    @Test func replayMakesNoNetworkAndRepeatsTheEscalation() async throws {
        let directory = Self.folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let host = ReplayURLProtocol.register { _, _ in
            ReplayReply(status: 200, body: #"{"id":"x","object":"chat.completion","choices":[{"index":0,"message":{"role":"assistant","content":"{\"command\":\"ls -lb\",\"explanation\":\"Remote.\"}"},"finish_reason":"stop"}]}"#)
        }

        let recorded = try await Self.agent(
            remote: Self.remote(host: host, directory: directory, mode: .record),
            primary: ReplayPrimary(command: "ls -la")
        ).propose("list files", context: replayContext)
        #expect(recorded.escalationTrigger == .confidence)
        #expect(recorded.proposal.command == "ls -lb")
        #expect(ReplayURLProtocol.requestCount(for: host) == 1)
        #expect(RemoteRecording(directory: directory, mode: .replay).contentHash() != nil)

        for _ in 0..<2 {
            let replayed = try await Self.agent(
                remote: Self.remote(host: host, directory: directory, mode: .replay),
                primary: ReplayPrimary(command: "ls -la")
            ).propose("list files", context: replayContext)
            #expect(replayed.escalationTrigger == .confidence)
            #expect(replayed.proposal.command == recorded.proposal.command)
            #expect(replayed.escalationError == nil)
        }
        // The stub stayed registered, so a network call would have succeeded
        // and been counted. Replay must not make one.
        #expect(ReplayURLProtocol.requestCount(for: host) == 1)
    }

    @Test func aChangedRequestIsAReplayMissWithoutNetwork() async throws {
        let directory = Self.folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let host = ReplayURLProtocol.register { _, _ in
            ReplayReply(status: 200, body: #"{"id":"x","object":"chat.completion","choices":[{"index":0,"message":{"role":"assistant","content":"{\"command\":\"ls -lb\",\"explanation\":\"Remote.\"}"},"finish_reason":"stop"}]}"#)
        }
        _ = try await Self.agent(
            remote: Self.remote(host: host, directory: directory, mode: .record),
            primary: ReplayPrimary(command: "ls -la")
        ).propose("list files", context: replayContext)
        #expect(ReplayURLProtocol.requestCount(for: host) == 1)

        let missed = try await Self.agent(
            remote: Self.remote(host: host, directory: directory, mode: .replay),
            primary: ReplayPrimary(command: "ls -la")
        ).propose("a different request", context: replayContext)
        #expect(!missed.escalated)
        #expect(missed.escalationTrigger == .confidence)
        #expect(missed.escalationError?.contains("recorded remote answer") == true)
        #expect(ReplayURLProtocol.requestCount(for: host) == 1)
    }
}