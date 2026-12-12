import Foundation
import WindfallApp
import WindfallKit
import WindfallModel
import WindfallRecall

/// Knobs for one eval run, read with `--config FILE`.
///
/// Every field is optional in the file. A missing field keeps today's
/// behaviour, so `{}` and no `--config` give the same run. The defaults are
/// read from the library types themselves. Unknown keys are errors, so a
/// typo cannot silently run the default.
public struct EvalConfig: Codable, Sendable, Hashable {
    /// Retrieved examples passed to the model (k).
    public var examples = Agent.exampleCount
    /// Named rule text: "default" or "minimal". Ignored when `promptFile` is set.
    public var promptVariant = "default"
    /// A text file whose contents replace the rule text. Relative paths are
    /// read from the config file's folder. Trailing whitespace is dropped.
    public var promptFile: String?
    /// A text file with the example pair template (`{request}`, `{command}`).
    /// Relative paths are read from the config file's folder. Trailing
    /// whitespace is dropped.
    public var exampleTemplateFile: String?
    /// A text file with the retry feedback template (`{previous}`, `{issues}`,
    /// `{dryRun}`, `{fix}` and the `{previousLead}`/`{previousTrail}` wrapping).
    /// It renders both ordinary and untrusted feedback. Relative paths are
    /// read from the config file's folder. Trailing whitespace is dropped.
    public var retryTemplateFile: String?
    /// A JSON file with `phrases` and `groups` replacing the compiled synonym
    /// table for retrieval. Relative paths are read from the config file's folder.
    public var synonymFile: String?
    /// Most cwd listing entries in the prompt.
    public var listing = PromptBuilder(counter: EstimatedTokenCounter()).maxListing
    /// Query-side synonym expansion in retrieval.
    public var synonyms = BM25Retriever.Parameters().expandSynonyms
    public var bm25 = BM25()
    public var retry = Retry()
    public var sampling = Sampling()
    /// "never", "onFailure" or "always". The eval stays on device by default;
    /// `--remote` still forces "always".
    public var escalation = "never"
    /// Folder to save the remote's replies into during this run, for a later
    /// `remoteReplay`. Relative paths are read from the config file's folder.
    public var remoteRecord: String?
    /// Folder to answer remote calls from, without network. A request with no
    /// recorded reply is an error. Relative paths are read from the config
    /// file's folder. Mutually exclusive with `remoteRecord`.
    public var remoteReplay: String?
    public var fixture = Fixture()
    /// Seed for the `--perturb` runs.
    public var perturbSeed: UInt64 = 0
    /// Harness changes under evaluation (roadmap items 11 to 15). All off by default.
    public var features = HarnessFeatures.baseline
    /// Sampled proposals per case besides the greedy one, for oracle@k
    /// (roadmap item 22, `Evals/experiments/oracle-k.md`). Nil, and absent
    /// from the file and the config hash, in an ordinary run.
    public var samples: Samples?
    /// Per-backend remote profiles, keyed by `"providerLabel/model"` (roadmap
    /// item 20). Empty by default, and absent from the encoded config and the
    /// hash when empty, so the default run is unchanged.
    public var remoteProfiles: [String: RemoteProfile] = [:]

    public struct BM25: Codable, Sendable, Hashable {
        public var k1 = BM25Retriever.Parameters().k1
        public var b = BM25Retriever.Parameters().b
    }

    public struct Retry: Codable, Sendable, Hashable {
        /// Extra attempts after the first. 0 turns retry off.
        public var maxRetries = RetryPolicy.standard.maxRetries
        /// Severities that start a retry: "error", "warning".
        public var triggers = RetryPolicy.standard.triggers.map(\.rawValue).sorted()
    }

    public struct Sampling: Codable, Sendable, Hashable {
        /// "greedy" or "random".
        public var mode = "greedy"
        public var temperature: Double?
        public var topK: Int?
        public var topP: Double?
        public var seed: UInt64?
    }

    /// One remote backend's prompt, retry and sampling overrides. Nil fields
    /// inherit the top-level eval config.
    public struct RemoteProfile: Codable, Sendable, Hashable {
        /// Named rule text for the remote command prompt. Ignored when
        /// `promptFile` is set.
        public var promptVariant: String?
        /// A text file replacing the remote command prompt's rule text.
        /// Relative to the eval config file. Trailing whitespace is dropped.
        public var promptFile: String?
        /// Retry policy when the remote is the generator.
        public var retry: EvalConfig.Retry?
        /// Sampling for the remote Chat Completions request.
        public var sampling: EvalConfig.Sampling?

        public init(
            promptVariant: String? = nil, promptFile: String? = nil,
            retry: EvalConfig.Retry? = nil, sampling: EvalConfig.Sampling? = nil
        ) {
            self.promptVariant = promptVariant
            self.promptFile = promptFile
            self.retry = retry
            self.sampling = sampling
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            promptVariant = try c.decodeIfPresent(String.self, forKey: .promptVariant)
            promptFile = try c.decodeIfPresent(String.self, forKey: .promptFile)
            retry = try c.decodeIfPresent(EvalConfig.Retry.self, forKey: .retry)
            sampling = try c.decodeIfPresent(EvalConfig.Sampling.self, forKey: .sampling)
        }
    }

    /// The samples of an oracle@k run: `count` more full agent runs per
    /// command case on run 0's context, each with random sampling and its own
    /// seed. The greedy proposal is the run's ordinary run 0.
    public struct Samples: Codable, Sendable, Hashable {
        /// Sampled proposals per case, 1 to 20.
        public var count: Int
        /// Nil leaves the model's default temperature.
        public var temperature: Double?
        /// Sample from the smallest set of tokens whose probability reaches this. Nil means 1, every token.
        public var topP: Double?
        /// One seed per sample, in sample order. Nil means 1 to `count`; the
        /// settings fill it in, so the run file and the config hash name the seeds used.
        public var seeds: [UInt64]?

        public init(count: Int, temperature: Double? = nil, topP: Double? = nil, seeds: [UInt64]? = nil) {
            self.count = count
            self.temperature = temperature
            self.topP = topP
            self.seeds = seeds
        }

        /// One line for reports, such as "5 samples, temperature 0.8, top-p 0.95, seeds 1, 2, 3, 4, 5".
        public var summary: String {
            var parts = ["\(count) sample" + (count == 1 ? "" : "s")]
            parts.append("temperature " + (temperature.map { String($0) } ?? "the model's default"))
            parts.append("top-p " + (topP.map { String($0) } ?? "1"))
            parts.append("seeds " + (seeds.map { $0.map(String.init).joined(separator: ", ") } ?? "1 to \(count)"))
            return parts.joined(separator: ", ")
        }
    }

    /// How the fixture folders appear in the prompt. The folders themselves
    /// live in a temporary directory; only the cwd text is pinned.
    public struct Fixture: Codable, Sendable, Hashable {
        /// Parent shown as cwd, "~" by default. "real" shows the temporary path.
        public var cwdRoot = "~"
        public var plainFolder = "project"
        public var repoFolder = "app"
    }

    public init() {}

    enum CodingKeys: String, CodingKey {
        case examples, promptVariant, promptFile, exampleTemplateFile, retryTemplateFile, synonymFile
        case listing, synonyms, bm25, retry, sampling
        case escalation, remoteRecord, remoteReplay, fixture, perturbSeed, features, samples, remoteProfiles
    }
}

extension EvalConfig {
    /// Named rule texts for `promptVariant`.
    static let variants: [String: String] = [
        "default": PromptBuilder.defaultCommandRole,
        // The role line alone, without the rules.
        "minimal": String(PromptBuilder.defaultCommandRole.split(separator: "\n").first ?? ""),
    ]

    /// Allowed keys per object, checked before decoding.
    static let allowedKeys: [String: Set<String>] = [
"": ["examples", "promptVariant", "promptFile", "exampleTemplateFile", "retryTemplateFile", "synonymFile",
             "listing", "synonyms", "bm25", "retry", "sampling",
             "escalation", "remoteRecord", "remoteReplay", "fixture", "perturbSeed", "features", "samples",
             "remoteProfiles"],
        "bm25": ["k1", "b"],
        "retry": ["maxRetries", "triggers"],
        "sampling": ["mode", "temperature", "topK", "topP", "seed"],
        "samples": ["count", "temperature", "topP", "seeds"],
        "fixture": ["cwdRoot", "plainFolder", "repoFolder"],
        "features": Set(HarnessFeatures.fieldNames),
    ]

    /// Allowed keys inside one `remoteProfiles` entry.
    static let remoteProfileKeys: Set<String> = ["promptVariant", "promptFile", "retry", "sampling"]

    /// Decodes a config file's JSON, rejecting unknown keys.
    static func decode(_ data: Data) throws -> EvalConfig {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ArgumentError("the config must be a JSON object")
        }
        for (section, allowed) in allowedKeys {
            let dict = section.isEmpty ? object : object[section] as? [String: Any]
            for key in (dict ?? [:]).keys.sorted() where !allowed.contains(key) {
                throw ArgumentError("unknown config key \(section.isEmpty ? key : section + "." + key)")
            }
        }
        if let profiles = object["remoteProfiles"] as? [String: Any] {
            for name in profiles.keys.sorted() {
                guard let profile = profiles[name] as? [String: Any] else {
                    throw ArgumentError("remoteProfiles.\(name) must be an object")
                }
                for key in profile.keys.sorted() where !remoteProfileKeys.contains(key) {
                    throw ArgumentError("unknown config key remoteProfiles.\(name).\(key)")
                }
            }
        }
        return try JSONDecoder().decode(EvalConfig.self, from: data)
    }

    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        examples = try c.decodeIfPresent(Int.self, forKey: .examples) ?? examples
        promptVariant = try c.decodeIfPresent(String.self, forKey: .promptVariant) ?? promptVariant
        promptFile = try c.decodeIfPresent(String.self, forKey: .promptFile)
        exampleTemplateFile = try c.decodeIfPresent(String.self, forKey: .exampleTemplateFile)
        retryTemplateFile = try c.decodeIfPresent(String.self, forKey: .retryTemplateFile)
        synonymFile = try c.decodeIfPresent(String.self, forKey: .synonymFile)
        listing = try c.decodeIfPresent(Int.self, forKey: .listing) ?? listing
        synonyms = try c.decodeIfPresent(Bool.self, forKey: .synonyms) ?? synonyms
        bm25 = try c.decodeIfPresent(BM25.self, forKey: .bm25) ?? bm25
        retry = try c.decodeIfPresent(Retry.self, forKey: .retry) ?? retry
        sampling = try c.decodeIfPresent(Sampling.self, forKey: .sampling) ?? sampling
        escalation = try c.decodeIfPresent(String.self, forKey: .escalation) ?? escalation
        remoteRecord = try c.decodeIfPresent(String.self, forKey: .remoteRecord)
        remoteReplay = try c.decodeIfPresent(String.self, forKey: .remoteReplay)
        fixture = try c.decodeIfPresent(Fixture.self, forKey: .fixture) ?? fixture
        perturbSeed = try c.decodeIfPresent(UInt64.self, forKey: .perturbSeed) ?? perturbSeed
        features = try c.decodeIfPresent(HarnessFeatures.self, forKey: .features) ?? features
        samples = try c.decodeIfPresent(Samples.self, forKey: .samples)
        remoteProfiles = try c.decodeIfPresent([String: RemoteProfile].self, forKey: .remoteProfiles) ?? [:]
    }

    /// Encodes the config. `remoteProfiles` is omitted when empty so the
    /// default config, its hash and its run-file representation are exactly
    /// what they were before per-backend profiles existed.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(examples, forKey: .examples)
        try c.encode(promptVariant, forKey: .promptVariant)
        try c.encodeIfPresent(promptFile, forKey: .promptFile)
        try c.encode(listing, forKey: .listing)
        try c.encode(synonyms, forKey: .synonyms)
        try c.encode(bm25, forKey: .bm25)
        try c.encode(retry, forKey: .retry)
        try c.encode(sampling, forKey: .sampling)
        try c.encode(escalation, forKey: .escalation)
        try c.encodeIfPresent(remoteRecord, forKey: .remoteRecord)
        try c.encodeIfPresent(remoteReplay, forKey: .remoteReplay)
        try c.encode(fixture, forKey: .fixture)
        try c.encode(perturbSeed, forKey: .perturbSeed)
        try c.encode(features, forKey: .features)
        try c.encodeIfPresent(samples, forKey: .samples)
        if !remoteProfiles.isEmpty { try c.encode(remoteProfiles, forKey: .remoteProfiles) }
    }
}

extension EvalConfig.BM25 {
    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        k1 = try c.decodeIfPresent(Double.self, forKey: .k1) ?? k1
        b = try c.decodeIfPresent(Double.self, forKey: .b) ?? b
    }
}

extension EvalConfig.Retry {
    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        maxRetries = try c.decodeIfPresent(Int.self, forKey: .maxRetries) ?? maxRetries
        triggers = try c.decodeIfPresent([String].self, forKey: .triggers) ?? triggers
    }
}

extension EvalConfig.Sampling {
    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = try c.decodeIfPresent(String.self, forKey: .mode) ?? mode
        temperature = try c.decodeIfPresent(Double.self, forKey: .temperature)
        topK = try c.decodeIfPresent(Int.self, forKey: .topK)
        topP = try c.decodeIfPresent(Double.self, forKey: .topP)
        seed = try c.decodeIfPresent(UInt64.self, forKey: .seed)
    }
}

extension EvalConfig.Fixture {
    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cwdRoot = try c.decodeIfPresent(String.self, forKey: .cwdRoot) ?? cwdRoot
        plainFolder = try c.decodeIfPresent(String.self, forKey: .plainFolder) ?? plainFolder
        repoFolder = try c.decodeIfPresent(String.self, forKey: .repoFolder) ?? repoFolder
    }
}
