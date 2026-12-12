import Foundation
import WindfallKit

/// Proposes commands through an OpenAI-style Chat Completions endpoint, such as `fm serve`.
///
/// Sends `POST {baseURL}/chat/completions` with a system prompt asking for strict
/// JSON and a `response_format` json_schema. If the server rejects
/// `response_format` with a 4xx, it retries once without it.
///
/// `features` reaches the prompt builder, so the prompt switches apply here as
/// on device. With `redactSecrets` on, the system and user messages go
/// through `SecretRedaction` before they are sent; the command that comes
/// back is never changed.
///
/// The API key and the configured headers go only over https or to this Mac
/// (`RemoteConfig.sendsCredentials(to:)`). To another host over plain http
/// the request goes without them, and `warnings` says so once per run. Any
/// other scheme is refused, and a redirect comes back as an HTTP error
/// instead of being followed (`RemoteHTTP`).
public struct RemoteGenerator: CommandGenerating {
    public let config: RemoteConfig
    public var name: String { "\(config.providerLabel)/\(config.model)" }

    let session: URLSession
    let environment: [String: String]
    let timeout: TimeInterval
    /// Mutable so a per-backend profile can replace the remote command
    /// prompt's rule text (roadmap item 20). The default is unchanged.
    var builder: PromptBuilder
    /// Harness changes under evaluation (roadmap item 11: prompt placement and secret redaction).
    public var features = HarnessFeatures.baseline
    /// Where the plain-http warning goes. Tests pass their own.
    public var warnings = OneTimeWarnings.standardError
    /// Records replies for a later eval replay, or answers from a recording.
    /// Nil in normal use, where every call goes to the endpoint.
    public var recording: RemoteRecording?
    /// Sampling for the Chat Completions request. The default is greedy, which
    /// sends `temperature` 0 and no `top_p` or `seed`, exactly as before a
    /// per-backend profile could change it (roadmap item 20).
    public var sampling: SamplingSettings = .standard

    /// - Parameters:
    ///   - session: injectable for tests (URLProtocol stubs).
    ///   - environment: where `apiKeyEnv` is looked up.
    public init(
        config: RemoteConfig,
        session: URLSession = .shared,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        timeout: TimeInterval = 30
    ) {
        self.config = config
        self.session = session
        self.environment = environment
        self.timeout = timeout
        // Remote models have large windows; the estimate only guards against huge stdin.
        self.builder = PromptBuilder(counter: EstimatedTokenCounter(), budget: 12_000, maxListing: 30, maxExamples: 6)
    }

    static let jsonRule = """
        Reply with only a JSON object, no prose and no code fence:
        {"command": "<the zsh command>", "explanation": "<one short sentence>"}
        """

    /// Replaces the rule text of the remote command prompt (a per-backend
    /// profile, roadmap item 20). Explain prompts are unchanged.
    public mutating func useCommandRules(_ text: String) {
        builder.commandRole = text
    }

    /// The prompt builder with this generator's switches.
    var promptBuilder: PromptBuilder {
        var current = builder
        current.features = features
        return current
    }

    /// Text as it may leave the Mac: redacted when `redactSecrets` is on.
    func outgoing(_ text: String) -> String {
        features.redactSecrets ? SecretRedaction.redact(text) : text
    }

    public func propose(_ request: GenerationRequest) async throws -> Proposal {
        let assembled = try await promptBuilder.commandPrompt(for: request)
        let messages = [
            ChatWire.Message(role: "system", content: outgoing(assembled.instructions) + "\n\n" + Self.jsonRule),
            ChatWire.Message(role: "user", content: outgoing(assembled.prompt)),
        ]
        let content: String
        do {
            content = try await complete(messages, structured: true)
        } catch WindfallModelError.remoteHTTP(let status, let body)
            where (400..<500).contains(status) && Self.mentionsResponseFormat(body) {
            content = try await complete(messages, structured: false)
        }
        let answer = try LenientJSON.commandAnswer(from: content)
        let command = OutputCleanup.command(answer.command)
        guard !command.isEmpty else { throw WindfallModelError.malformedResponse("empty command") }
        return Proposal(
            command: command,
            explanation: answer.explanation.trimmingCharacters(in: .whitespacesAndNewlines),
            source: .remote(provider: config.providerLabel, model: config.model),
            examplesUsed: assembled.examplesUsed
        )
    }

    public func explain(_ text: String, context: ShellContext) async throws -> String {
        let assembled = try await promptBuilder.explainPrompt(for: text, context: context)
        let content = try await complete([
            ChatWire.Message(role: "system", content: outgoing(assembled.instructions)),
            ChatWire.Message(role: "user", content: outgoing(assembled.prompt)),
        ], structured: false)
        return OutputCleanup.lines(content, max: 6)
    }

    // MARK: - HTTP

    func makeRequest(_ messages: [ChatWire.Message], structured: Bool) throws -> URLRequest {
        guard let url = config.chatCompletionsURL else { throw WindfallModelError.remoteNotConfigured }
        if let problem = RemoteConfig.schemeProblem(url) { throw WindfallModelError.remoteScheme(problem) }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !config.addCredentials(to: &request, environment: environment), let warning = RemoteConfig.plainHTTPWarning(for: url) {
            warnings.show(warning)
        }
        let sampling = self.sampling
        let body = ChatWire.Request(
            model: config.model,
            messages: messages,
            temperature: sampling.greedy ? 0 : sampling.temperature,
            maxTokens: 400,
            topP: sampling.greedy ? nil : sampling.topP,
            seed: sampling.greedy ? nil : sampling.seed,
            responseFormat: structured ? ChatWire.ResponseFormat() : nil
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        request.httpBody = try encoder.encode(body)
        return request
    }

    private func complete(_ messages: [ChatWire.Message], structured: Bool) async throws -> String {
        let request = try makeRequest(messages, structured: structured)
        let key = request.httpBody.map(RemoteRecording.key(forRequestBody:))
        if let recording, recording.mode == .replay {
            guard let key, let content = recording.load(key) else {
                throw WindfallModelError.remoteReplayMiss(key ?? "unknown")
            }
            return content
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await RemoteHTTP.data(for: request, session: session)
        } catch {
            throw WindfallModelError.remoteUnreachable(error.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw WindfallModelError.remoteHTTP(status: status, body: String(decoding: data, as: UTF8.self))
        }
        guard let decoded = try? JSONDecoder().decode(ChatWire.Response.self, from: data),
              let content = decoded.choices.first?.message.content else {
            throw WindfallModelError.malformedResponse("unexpected Chat Completions response")
        }
        if let recording, let key {
            recording.store(key: key, content: content)
        }
        return content
    }

    static func mentionsResponseFormat(_ body: String) -> Bool {
        let lower = body.lowercased()
        return lower.contains("response_format") || lower.contains("json_schema")
    }
}
