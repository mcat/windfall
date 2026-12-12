import Foundation
import Testing
import WindfallKit
@testable import WindfallModel

/// The item 11 switches on the remote path: what leaves the Mac is redacted,
/// and the prompt switches reach the remote's own prompt builder.
@Suite struct RemoteFeatureTests {
    typealias S = FakeSecret

    static func messages(_ body: Data) throws -> [String] {
        let obj = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        return try #require(obj["messages"] as? [[String: String]]).compactMap { $0["content"] }
    }

    /// A remote that answers every call with `command`.
    static func remote(answering command: String, features: HarnessFeatures, apiKey: String? = nil) -> (RemoteGenerator, String) {
        let content = try! JSONEncoder().encode(["command": command, "explanation": "Does it."])
        let reply = try! JSONEncoder().encode(["choices": [["message": ["content": String(decoding: content, as: UTF8.self)]]]])
        let host = StubURLProtocol.register { _, _ in StubReply(status: 200, body: String(decoding: reply, as: UTF8.self)) }
        let config = RemoteConfig(baseURL: "https://\(host)/v1", model: "pcc", apiKeyEnv: apiKey == nil ? nil : "WF_KEY")
        var remote = RemoteGenerator(config: config, session: StubURLProtocol.makeSession(), environment: apiKey.map { ["WF_KEY": $0] } ?? [:])
        remote.features = features
        return (remote, host)
    }

    static var redacting: HarnessFeatures {
        var f = HarnessFeatures.baseline
        f.redactSecrets = true
        return f
    }

    /// A request with a secret in every part the remote is sent.
    static var leakyRequest: GenerationRequest {
        let context = ShellContext(
            cwd: "~/app", shell: "/bin/zsh", osVersion: "macOS 27.2.1", dirListing: ["deploy.sh"],
            lastCommand: "curl -H 'Authorization: Bearer \(S.jwt)' https://api.example.com", lastExitStatus: 22,
            stdinExcerpt: "export OPENAI_API_KEY=\(S.openAIKey)\nerror: 401"
        )
        let examples = [
            Recipe(request: "push my branch", command: "git push https://alice:\(S.githubToken)@github.com/o/r.git", risk: .caution, origin: .personal),
            Recipe(request: "list files", command: "ls -la", risk: .safe),
        ]
        return GenerationRequest(
            request: "why does AWS key \(S.awsAccessKey) fail", context: context, examples: examples,
            feedback: [ValidationIssue(severity: .error, message: "bad")], previousCommand: "mysql -u root -pS3cretPass! shop"
        )
    }

    static let secrets = [S.jwt, S.openAIKey, S.githubToken, S.awsAccessKey, "S3cretPass!"]

    @Test func nothingSecretLeavesTheMac() async throws {
        let (remote, host) = Self.remote(answering: "ls", features: Self.redacting)
        _ = try await remote.propose(Self.leakyRequest)
        _ = try await remote.explain("", context: Self.leakyRequest.context)
        let sent = StubURLProtocol.requests(for: host)
        #expect(sent.count == 2)
        for (_, body) in sent {
            let text = try Self.messages(body).joined(separator: "\n")
            for secret in Self.secrets { #expect(!text.contains(secret), "\(secret) was sent") }
        }
        let propose = try Self.messages(sent[0].1).joined(separator: "\n")
        for kind in ["jwt", "openai-key", "github-token", "aws-access-key", "password"] {
            #expect(propose.contains("<redacted-\(kind)>"), "\(kind)")
        }
    }

    @Test func withTheSwitchOffTheSecretsAreSentAsBefore() async throws {
        let (remote, host) = Self.remote(answering: "ls", features: .baseline)
        _ = try await remote.propose(Self.leakyRequest)
        let text = try Self.messages(try #require(StubURLProtocol.requests(for: host).first).1).joined(separator: "\n")
        for secret in Self.secrets { #expect(text.contains(secret)) }
    }

    /// The command that comes back is the user's to run: never redacted.
    @Test func theReturnedCommandIsNeverChanged() async throws {
        let command = "git push https://alice:\(S.githubToken)@github.com/o/r.git"
        let (remote, _) = Self.remote(answering: command, features: Self.redacting)
        let proposal = try await remote.propose(Self.leakyRequest)
        #expect(proposal.command == command)
        #expect(proposal.examplesUsed == Self.leakyRequest.examples)
    }

    /// The API key goes in the header as configured; only message text is redacted.
    @Test func theAuthorizationHeaderIsNotRedacted() async throws {
        let (remote, host) = Self.remote(answering: "ls", features: Self.redacting, apiKey: S.openAIKey)
        _ = try await remote.propose(GenerationRequest(request: "list files", context: PromptScenarios.minimal))
        let request = try #require(StubURLProtocol.requests(for: host).first).0
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(S.openAIKey)")
    }

    @Test func promptSwitchesReachTheRemoteBuilder() async throws {
        var features = HarnessFeatures.baseline
        features.untrustedInPrompt = true
        features.exampleRuleV2 = true
        let (remote, host) = Self.remote(answering: "ls", features: features)
        _ = try await remote.propose(Self.leakyRequest)
        let messages = try Self.messages(try #require(StubURLProtocol.requests(for: host).first).1)
        #expect(messages.count == 2)
        #expect(messages[0].contains(PromptText.exampleRuleV2))
        #expect(messages[0].contains("request: list files\ncommand: ls -la"))
        #expect(!messages[0].contains("cwd:") && !messages[0].contains("push my branch"))
        #expect(messages[0].hasSuffix(RemoteGenerator.jsonRule))
        #expect(messages[1].hasPrefix(PromptText.shellDataNote + "\n<shell-data>\ncwd: ~/app\n"))
        #expect(messages[1].contains("Examples from the user's history:\nrequest: push my branch"))
    }
}
