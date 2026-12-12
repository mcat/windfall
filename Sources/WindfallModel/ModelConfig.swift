import Foundation
import WindfallKit

/// When windfall hands a request to the remote model instead of the on-device one.
public enum EscalationPolicy: String, Codable, Sendable, CaseIterable {
    /// Only ever use the on-device model.
    case never
    /// Use the remote model when the on-device attempt fails or is rejected.
    case onFailure
    /// Always use the remote model.
    case always
}

/// Connection settings for an OpenAI-style Chat Completions endpoint.
public struct RemoteConfig: Codable, Sendable, Hashable {
    /// Base URL including the API prefix. `/chat/completions` is appended to it.
    public var baseURL: String
    /// Model name sent in the request body, e.g. "pcc" or "system".
    public var model: String
    /// Name of an environment variable whose value is sent as `Authorization: Bearer <value>`,
    /// over https or to this Mac only (`sendsCredentials(to:)`).
    public var apiKeyEnv: String?
    /// Extra request headers sent as is, over https or to this Mac only (`sendsCredentials(to:)`).
    public var headers: [String: String]
    /// Short provider label shown to the user. Derived from the host when nil.
    public var provider: String?

    public init(baseURL: String, model: String = "pcc", apiKeyEnv: String? = nil, headers: [String: String] = [:], provider: String? = nil) {
        self.baseURL = baseURL
        self.model = model
        self.apiKeyEnv = apiKeyEnv
        self.headers = headers
        self.provider = provider
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        baseURL = try c.decode(String.self, forKey: .baseURL)
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? "pcc"
        apiKeyEnv = try c.decodeIfPresent(String.self, forKey: .apiKeyEnv)
        headers = try c.decodeIfPresent([String: String].self, forKey: .headers) ?? [:]
        provider = try c.decodeIfPresent(String.self, forKey: .provider)
    }

    /// The full Chat Completions URL, or nil when `baseURL` is not a valid URL.
    public var chatCompletionsURL: URL? {
        var base = baseURL
        while base.hasSuffix("/") { base.removeLast() }
        if base.hasSuffix("/chat/completions") { return URL(string: base) }
        return URL(string: base + "/chat/completions")
    }

    /// The label used in `"<provider>/<model>"`. A local server is assumed to be `fm serve`.
    public var providerLabel: String {
        if let provider, !provider.isEmpty { return provider }
        guard let host = URL(string: baseURL)?.host() else { return "remote" }
        if ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host) { return "fm" }
        return host
    }
}

/// Model settings, read from `~/.windfall/config.json`.
///
/// Example:
///
///     {
///       "remote": { "baseURL": "http://127.0.0.1:1976/v1", "model": "pcc",
///                   "apiKeyEnv": null, "headers": {} },
///       "escalate": "onFailure"
///     }
///
/// The intended remote setup is Apple's `fm` CLI, which holds the Private Cloud
/// Compute entitlement: run `fm serve --port 1976`, then set `baseURL` to
/// `http://127.0.0.1:1976/v1` and `model` to `pcc` (or `system`). The server
/// serves its API under `/v1`, so `baseURL` includes it and windfall appends
/// `/chat/completions`.
public struct ModelConfig: Codable, Sendable, Hashable {
    /// The Chat Completions endpoint, or nil to stay on device.
    public var remote: RemoteConfig?
    /// When to use `remote`. Ignored when `remote` is nil.
    public var escalate: EscalationPolicy
    /// The user's opt-in for roadmap item 19's read-only dry-run feedback
    /// (`HarnessFeatures.dryRunFeedback`). Off by default, like the feature
    /// switch; both must be on before a command runs before approval.
    public var dryRunFeedback: Bool

    public init(remote: RemoteConfig? = nil, escalate: EscalationPolicy = .onFailure, dryRunFeedback: Bool = false) {
        self.remote = remote
        self.escalate = escalate
        self.dryRunFeedback = dryRunFeedback
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        remote = try c.decodeIfPresent(RemoteConfig.self, forKey: .remote)
        escalate = try c.decodeIfPresent(EscalationPolicy.self, forKey: .escalate) ?? .onFailure
        dryRunFeedback = try c.decodeIfPresent(Bool.self, forKey: .dryRunFeedback) ?? false
    }

    /// The default location, `~/.windfall/config.json`. See ``WindfallDirectory``.
    public static var defaultURL: URL {
        defaultURL(environment: ProcessInfo.processInfo.environment)
    }

    /// `config.json` in the windfall home `environment` names.
    public static func defaultURL(environment: [String: String]) -> URL {
        WindfallDirectory.url(environment: environment).appending(path: "config.json", directoryHint: .notDirectory)
    }

    /// Reads the config at `url`. A missing file gives the defaults; a malformed one throws.
    public static func load(from url: URL = defaultURL) throws -> ModelConfig {
        guard FileManager.default.fileExists(atPath: url.path) else { return ModelConfig() }
        let data = try Data(contentsOf: url)
        return try decode(data)
    }

    /// Decodes a config from JSON bytes.
    public static func decode(_ data: Data) throws -> ModelConfig {
        try JSONDecoder().decode(ModelConfig.self, from: data)
    }
}
