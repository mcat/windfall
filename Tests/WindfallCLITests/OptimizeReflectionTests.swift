import Foundation
import Synchronization
import Testing
@testable import WindfallCLI

@Suite struct OptimizeReflectionTests {
    private static func bodyData(_ request: URLRequest) -> Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }

    @Test func liveClientBuildsAnOpenAICompatibleRequestAndParsesTheEdit() async throws {
        let seen = Mutex<(path: String?, authorization: String?, body: Data?)>((nil, nil, nil))
        let host = ReplayURLProtocol.register { request, _ in
            seen.withLock { state in
                state = (
                    request.url?.path,
                    request.value(forHTTPHeaderField: "Authorization"),
                    Self.bodyData(request)
                )
            }
            return ReplayReply(
                status: 200,
                body: #"{"choices":[{"message":{"content":"{\"component\":\"prompt\",\"text\":\"edited text\"}"}}]}"#
            )
        }
        let client = LiveReflectionClient(
            endpoint: URL(string: "https://\(host)/v1/chat/completions")!,
            model: "test-model",
            apiKey: "secret",
            session: ReplayURLProtocol.makeSession()
        )
        let request = OptimizerReflectionRequest(
            component: "prompt",
            currentText: "CURRENT_TEXT_MARKER",
            generation: 2,
            objective: nil,
            failureCauses: ["gap": 2]
        )
        let edit = try await client.propose(request)
        #expect(edit == OptimizerReflectionEdit(component: "prompt", text: "edited text"))
        #expect(ReplayURLProtocol.requestCount(for: host) == 1)

        let captured = seen.withLock { $0 }
        #expect(captured.path == "/v1/chat/completions")
        #expect(captured.authorization == "Bearer secret")
        let body = try #require(captured.body)
        let object = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(object["model"] as? String == "test-model")
        #expect(object["response_format"] != nil)
        let messages = try #require(object["messages"] as? [[String: Any]])
        #expect(messages.count == 2)
        #expect(messages[0]["role"] as? String == "system")
        #expect(messages[1]["role"] as? String == "user")
        let userContent = try #require(messages[1]["content"] as? String)
        #expect(userContent.contains("CURRENT_TEXT_MARKER"))
        #expect(userContent.contains("failureCauses"))
        #expect(!userContent.contains("reference command"))
    }

    @Test func environmentConfigurationIsExplicitAndOptional() throws {
        #expect(try LiveReflectionClient.fromEnvironment([:]) == nil)
        let client = try #require(try LiveReflectionClient.fromEnvironment([
            "WINDFALL_GEPA_BASE_URL": "https://example.test/v1/",
            "WINDFALL_GEPA_MODEL": "model-x",
            "WINDFALL_GEPA_API_KEY": "key-from-env",
        ]))
        #expect(client.endpoint.absoluteString == "https://example.test/v1/chat/completions")
        #expect(client.model == "model-x")
        #expect(client.apiKey == "key-from-env")

        let alreadyComplete = try #require(try LiveReflectionClient.fromEnvironment([
            "WINDFALL_GEPA_BASE_URL": "https://example.test/v1/chat/completions",
            "WINDFALL_GEPA_MODEL": "model-x",
        ]))
        #expect(alreadyComplete.endpoint.absoluteString == "https://example.test/v1/chat/completions")
        #expect(alreadyComplete.apiKey.isEmpty)
    }

    @Test func decodesAJSONEditInsideMarkdownFences() throws {
        let edit = try LiveReflectionClient.decodeEdit(
            "```json\n{\"component\":\"retryTemplate\",\"text\":\"new text\"}\n```"
        )
        #expect(edit.component == "retryTemplate")
        #expect(edit.text == "new text")
    }
}