import Foundation
import Testing
import WindfallKit
@testable import WindfallModel

private func completion(_ content: String) -> String {
    let escaped = String(data: try! JSONEncoder().encode(content), encoding: .utf8)!
    return #"{"id":"x","object":"chat.completion","choices":[{"index":0,"message":{"role":"assistant","content":"# + escaped + #"},"finish_reason":"stop"}]}"#
}

private func json(_ data: Data) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
}

private let profileCtx = ShellContext(cwd: "/tmp/p", shell: "zsh", osVersion: "27.0", dirListing: ["a.txt"])

@Suite struct RemoteProfileSamplingTests {
    @Test func defaultRequestKeepsTemperatureZeroAndOmitsSamplingFields() async throws {
        let host = StubURLProtocol.register { _, _ in
            StubReply(status: 200, body: completion(#"{"command":"pwd","explanation":"Here."}"#))
        }
        let gen = RemoteGenerator(
            config: RemoteConfig(baseURL: "https://\(host)/v1"),
            session: StubURLProtocol.makeSession(), environment: [:]
        )
        _ = try await gen.propose(GenerationRequest(request: "where", context: profileCtx))
        let body = try json(try #require(StubURLProtocol.requests(for: host).first).1)
        #expect(body["temperature"] as? Double == 0)
        #expect(body["top_p"] == nil)
        #expect(body["seed"] == nil)
    }

    @Test func profileSamplingReachesTheRequestBody() async throws {
        let host = StubURLProtocol.register { _, _ in
            StubReply(status: 200, body: completion(#"{"command":"pwd","explanation":"Here."}"#))
        }
        var gen = RemoteGenerator(
            config: RemoteConfig(baseURL: "https://\(host)/v1"),
            session: StubURLProtocol.makeSession(), environment: [:]
        )
        gen.sampling = SamplingSettings(greedy: false, temperature: 0.7, topP: 0.9, seed: 42)
        _ = try await gen.propose(GenerationRequest(request: "where", context: profileCtx))
        let body = try json(try #require(StubURLProtocol.requests(for: host).first).1)
        #expect(body["temperature"] as? Double == 0.7)
        #expect(body["top_p"] as? Double == 0.9)
        #expect(body["seed"] as? Int == 42)
    }

    @Test func randomSamplingWithoutTemperatureOmitsTheField() async throws {
        let host = StubURLProtocol.register { _, _ in
            StubReply(status: 200, body: completion(#"{"command":"pwd","explanation":"Here."}"#))
        }
        var gen = RemoteGenerator(
            config: RemoteConfig(baseURL: "https://\(host)/v1"),
            session: StubURLProtocol.makeSession(), environment: [:]
        )
        gen.sampling = SamplingSettings(greedy: false, temperature: nil)
        _ = try await gen.propose(GenerationRequest(request: "where", context: profileCtx))
        let body = try json(try #require(StubURLProtocol.requests(for: host).first).1)
        #expect(body["temperature"] == nil)
    }

    @Test func profileRulesChangeOnlyTheCommandPrompt() async throws {
        let host = StubURLProtocol.register { _, _ in
            StubReply(status: 200, body: completion(#"{"command":"pwd","explanation":"Here."}"#))
        }
        var gen = RemoteGenerator(
            config: RemoteConfig(baseURL: "https://\(host)/v1"),
            session: StubURLProtocol.makeSession(), environment: [:]
        )
        gen.useCommandRules("Remote-only rules.")
        _ = try await gen.propose(GenerationRequest(request: "where", context: profileCtx))
        _ = try await gen.explain("pwd", context: profileCtx)
        let sent = StubURLProtocol.requests(for: host)
        let command = try json(sent[0].1)
        let explain = try json(sent[1].1)
        let commandSystem = try #require((command["messages"] as? [[String: String]])?.first?["content"])
        let explainSystem = try #require((explain["messages"] as? [[String: String]])?.first?["content"])
        #expect(commandSystem.hasPrefix("Remote-only rules."))
        #expect(!explainSystem.contains("Remote-only rules."))
    }
}