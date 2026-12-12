import Foundation
import Testing
@testable import WindfallModel

@Suite struct ModelConfigTests {
    @Test func emptyObjectGivesDefaults() throws {
        let c = try ModelConfig.decode(Data("{}".utf8))
        #expect(c.remote == nil)
        #expect(c.escalate == .onFailure)
        #expect(ModelConfig() == c)
    }

    @Test func nullRemote() throws {
        let c = try ModelConfig.decode(Data(#"{"remote": null, "escalate": "never"}"#.utf8))
        #expect(c.remote == nil)
        #expect(c.escalate == .never)
    }

    @Test func fullRemote() throws {
        let json = """
            {"remote": {"baseURL": "http://127.0.0.1:1976/v1", "model": "pcc",
                        "apiKeyEnv": "FM_KEY", "headers": {"X-Test": "1"}},
             "escalate": "always"}
            """
        let c = try ModelConfig.decode(Data(json.utf8))
        let r = try #require(c.remote)
        #expect(r.baseURL == "http://127.0.0.1:1976/v1")
        #expect(r.model == "pcc")
        #expect(r.apiKeyEnv == "FM_KEY")
        #expect(r.headers == ["X-Test": "1"])
        #expect(c.escalate == .always)
        #expect(r.chatCompletionsURL?.absoluteString == "http://127.0.0.1:1976/v1/chat/completions")
        #expect(r.providerLabel == "fm")
    }

    @Test func remoteDefaults() throws {
        let c = try ModelConfig.decode(Data(#"{"remote": {"baseURL": "https://api.example.com/v1/"}}"#.utf8))
        let r = try #require(c.remote)
        #expect(r.model == "pcc")
        #expect(r.apiKeyEnv == nil)
        #expect(r.headers.isEmpty)
        #expect(r.chatCompletionsURL?.absoluteString == "https://api.example.com/v1/chat/completions")
        #expect(r.providerLabel == "api.example.com")
    }

    @Test func badEscalateValueThrows() {
        #expect(throws: (any Error).self) { try ModelConfig.decode(Data(#"{"escalate": "sometimes"}"#.utf8)) }
    }

    @Test func loadMissingFileGivesDefaults() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "windfall-missing-\(UUID().uuidString).json")
        #expect(try ModelConfig.load(from: url) == ModelConfig())
    }

    @Test func loadRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "windfall-config-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let config = ModelConfig(remote: RemoteConfig(baseURL: "http://127.0.0.1:1976/v1"), escalate: .never)
        try JSONEncoder().encode(config).write(to: url)
        #expect(try ModelConfig.load(from: url) == config)
    }

    @Test func defaultPath() {
        #expect(ModelConfig.defaultURL.path.hasSuffix("/.windfall/config.json"))
    }
}
