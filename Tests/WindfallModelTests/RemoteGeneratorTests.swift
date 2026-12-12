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

private let ctx = ShellContext(cwd: "/tmp/p", shell: "zsh", osVersion: "27.0", dirListing: ["a.txt"])

@Suite struct RemoteGeneratorTests {
    @Test func requestBodyShapeAndHeaders() async throws {
        let host = StubURLProtocol.register { _, _ in
            StubReply(status: 200, body: completion(#"{"command":"lsof -nP -iTCP:3000 -sTCP:LISTEN","explanation":"Shows the listener."}"#))
        }
        let config = RemoteConfig(baseURL: "https://\(host)/v1", model: "pcc", apiKeyEnv: "WF_TEST_KEY", headers: ["X-Extra": "yes"], provider: "fm")
        let gen = RemoteGenerator(config: config, session: StubURLProtocol.makeSession(), environment: ["WF_TEST_KEY": "sekret"])
        #expect(gen.name == "fm/pcc")

        let example = Recipe(request: "what uses port 8080", command: "lsof -nP -iTCP:8080 -sTCP:LISTEN", risk: .safe)
        let proposal = try await gen.propose(GenerationRequest(request: "what is on port 3000", context: ctx, examples: [example]))
        #expect(proposal.command == "lsof -nP -iTCP:3000 -sTCP:LISTEN")
        #expect(proposal.explanation == "Shows the listener.")
        #expect(proposal.source == .remote(provider: "fm", model: "pcc"))
        #expect(proposal.examplesUsed == [example])

        let sent = StubURLProtocol.requests(for: host)
        #expect(sent.count == 1)
        let (request, body) = try #require(sent.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path() == "/v1/chat/completions")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sekret")
        #expect(request.value(forHTTPHeaderField: "X-Extra") == "yes")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.timeoutInterval == 30)

        let obj = try json(body)
        #expect(obj["model"] as? String == "pcc")
        #expect(obj["temperature"] as? Double == 0)
        // fm serve streams unless told not to; a missing field broke every reply.
        #expect(obj["stream"] as? Bool == false)
        let messages = try #require(obj["messages"] as? [[String: String]])
        #expect(messages.map { $0["role"] } == ["system", "user"])
        #expect(messages[0]["content"]?.contains("Reply with only a JSON object") == true)
        #expect(messages[0]["content"]?.contains("command: lsof -nP -iTCP:8080 -sTCP:LISTEN") == true)
        #expect(messages[1]["content"] == "request: what is on port 3000")

        let format = try #require(obj["response_format"] as? [String: Any])
        #expect(format["type"] as? String == "json_schema")
        let spec = try #require(format["json_schema"] as? [String: Any])
        #expect(spec["strict"] as? Bool == true)
        let schema = try #require(spec["schema"] as? [String: Any])
        #expect(schema["required"] as? [String] == ["command", "explanation"])
        #expect((schema["properties"] as? [String: Any])?.keys.sorted() == ["command", "explanation"])
    }

    @Test func retriesWithoutResponseFormatWhenRejected() async throws {
        let host = StubURLProtocol.register { _, body in
            let hasFormat = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["response_format"] != nil
            if hasFormat {
                return StubReply(status: 400, body: #"{"error":{"message":"Unsupported parameter: response_format"}}"#)
            }
            return StubReply(status: 200, body: completion("```json\n{\"command\": \"pwd\", \"explanation\": \"Prints the folder.\"}\n```"))
        }
        let gen = RemoteGenerator(config: RemoteConfig(baseURL: "https://\(host)/v1"), session: StubURLProtocol.makeSession(), environment: [:])
        let p = try await gen.propose(GenerationRequest(request: "where am i", context: ctx))
        #expect(p.command == "pwd")

        let sent = StubURLProtocol.requests(for: host)
        #expect(sent.count == 2)
        #expect(try json(sent[1].1)["response_format"] == nil)
        #expect(sent[0].0.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func otherHTTPErrorsDoNotRetry() async throws {
        let host = StubURLProtocol.register { _, _ in StubReply(status: 500, body: "boom") }
        let gen = RemoteGenerator(config: RemoteConfig(baseURL: "https://\(host)/v1"), session: StubURLProtocol.makeSession(), environment: [:])
        await #expect(throws: WindfallModelError.remoteHTTP(status: 500, body: "boom")) {
            try await gen.propose(GenerationRequest(request: "x", context: ctx))
        }
        #expect(StubURLProtocol.requests(for: host).count == 1)
    }

    @Test func malformedContentThrows() async throws {
        let host = StubURLProtocol.register { _, _ in StubReply(status: 200, body: completion("I cannot help with that.")) }
        let gen = RemoteGenerator(config: RemoteConfig(baseURL: "https://\(host)/v1"), session: StubURLProtocol.makeSession(), environment: [:])
        await #expect(throws: WindfallModelError.self) {
            try await gen.propose(GenerationRequest(request: "x", context: ctx))
        }
    }

    @Test func explainSendsNoResponseFormatAndCapsLines() async throws {
        let reply = (1...10).map { "Line \($0)." }.joined(separator: "\n")
        let host = StubURLProtocol.register { _, _ in StubReply(status: 200, body: completion(reply)) }
        let gen = RemoteGenerator(config: RemoteConfig(baseURL: "https://\(host)/v1"), session: StubURLProtocol.makeSession(), environment: [:])
        let text = try await gen.explain("ls -la", context: ctx)
        #expect(text.split(separator: "\n").count == 6)
        let body = try json(try #require(StubURLProtocol.requests(for: host).first).1)
        #expect(body["response_format"] == nil)
    }

    @Test func unreachableHost() async throws {
        let gen = RemoteGenerator(config: RemoteConfig(baseURL: "https://unregistered.test/v1"), session: StubURLProtocol.makeSession(), environment: [:])
        await #expect(throws: WindfallModelError.self) {
            try await gen.propose(GenerationRequest(request: "x", context: ctx))
        }
    }
}
