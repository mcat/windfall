import Foundation
import WindfallApp
import WindfallKit
import WindfallModel
import WindfallRecall

/// An `EvalConfig` checked and turned into the types each stage takes.
struct EvalSettings: Sendable {
    /// A `remoteProfiles` entry after validation: the remote prompt's rule
    /// text (nil inherits the top-level one), its retry policy and sampling.
    struct ResolvedRemoteProfile: Sendable, Hashable {
        var rulesText: String?
        var rulesSource: String?
        var retryPolicy: RetryPolicy?
        var sampling: SamplingSettings?
    }

    var config: EvalConfig
    /// The rule text that opens the command instructions.
    var rulesText: String
    /// Where the rule text came from: a variant name or a file path.
    var rulesSource: String
    /// The example pair template. The compiled default unless the config names
    /// `exampleTemplateFile`.
    var exampleTemplate: String
    /// The retry feedback template for both feedback styles. The compiled
    /// default unless the config names `retryTemplateFile`.
    var retryTemplate: String
    /// The synonym table that replaces `Synonyms` for this run. Nil keeps the
    /// compiled table, which is what a config without `synonymFile` does.
    var synonymTable: SynonymTable?
    /// Problems worth telling the user that do not stop the run.
    var warnings: [String]

    var retryPolicy: RetryPolicy
    var bm25: BM25Retriever.Parameters
    var sampling: SamplingSettings
    /// The sampling of each of `config.samples`, sample 1 first, each with
    /// its seed. Empty in an ordinary run.
    var samples: [SamplingSettings]
    var escalation: WindfallApp.EscalationPolicy
    /// Remote replies to record or replay, from `config.remoteRecord` or
    /// `config.remoteReplay`. Nil in an ordinary run.
    var remoteRecording: RemoteRecording?
    /// Validated `config.remoteProfiles`, keyed the same way. Empty by default.
    var remoteProfiles: [String: ResolvedRemoteProfile]

    /// The defaults, which match what `windfall` does outside the eval (except escalation).
    static let standard = try! EvalSettings(EvalConfig())

    /// Validates and resolves a config.
    /// - Parameter baseDirectory: folder for relative `*File` keys.
    init(_ config: EvalConfig, baseDirectory: URL? = nil) throws {
        self.config = config
        var warnings: [String] = []

        guard (0...20).contains(config.examples) else { throw ArgumentError("config examples must be 0 to 20, got \(config.examples)") }
        guard (0...200).contains(config.listing) else { throw ArgumentError("config listing must be 0 to 200, got \(config.listing)") }
        if config.listing > ContextCollector.listingLimit {
            warnings.append("listing \(config.listing) is above the \(ContextCollector.listingLimit) entries the context collector keeps")
        }

        if let file = config.promptFile {
            let url = URL(fileURLWithPath: (file as NSString).expandingTildeInPath, relativeTo: baseDirectory)
            do {
                let text = try String(contentsOf: url, encoding: .utf8)
                rulesText = text.trimmingCharacters(in: .whitespacesAndNewlines)
            } catch {
                throw ArgumentError("cannot read promptFile \(url.path): \(error.localizedDescription)")
            }
            guard !rulesText.isEmpty else { throw ArgumentError("promptFile \(url.path) is empty") }
            rulesSource = url.path
        } else {
            guard let text = EvalConfig.variants[config.promptVariant] else {
                let names = EvalConfig.variants.keys.sorted().joined(separator: ", ")
                throw ArgumentError("unknown promptVariant \(config.promptVariant). Known: \(names)")
            }
            rulesText = text
            rulesSource = config.promptVariant
        }

        exampleTemplate = try config.exampleTemplateFile.map {
            try Self.readText($0, key: "exampleTemplateFile", baseDirectory: baseDirectory)
        } ?? PromptBuilder.defaultExampleTemplate
        retryTemplate = try config.retryTemplateFile.map {
            try Self.readText($0, key: "retryTemplateFile", baseDirectory: baseDirectory)
        } ?? PromptBuilder.defaultRetryTemplate

        if let file = config.synonymFile {
            let url = URL(fileURLWithPath: (file as NSString).expandingTildeInPath, relativeTo: baseDirectory)
            let data: Data
            do {
                data = try Data(contentsOf: url)
            } catch {
                throw ArgumentError("cannot read synonymFile \(url.path): \(error.localizedDescription)")
            }
            guard !data.isEmpty else { throw ArgumentError("synonymFile \(url.path) is empty") }
            do {
                let table = try JSONDecoder().decode(SynonymTable.self, from: data)
                guard !(table.phrases.isEmpty && table.groups.isEmpty) else {
                    throw ArgumentError("synonymFile \(url.path) is empty")
                }
                synonymTable = table
            } catch let error as ArgumentError {
                throw error
            } catch {
                throw ArgumentError("cannot decode synonymFile \(url.path): \(error.localizedDescription)")
            }
        } else {
            synonymTable = nil
        }

        var bm25 = BM25Retriever.Parameters()
        guard config.bm25.k1 >= 0, (0...1).contains(config.bm25.b) else {
            throw ArgumentError("config bm25 needs k1 >= 0 and b between 0 and 1")
        }
        bm25.k1 = config.bm25.k1
        bm25.b = config.bm25.b
        bm25.expandSynonyms = config.synonyms
        bm25.splitSynonymGroups = config.features.splitSynonymGroups
        bm25.fileFolderRanking = config.features.fileFolderRanking
        bm25.includeTldr = config.features.tldrLibrary
        bm25.strictTldr = config.features.strictTldrLibrary
        bm25.synonymTable = synonymTable
        self.bm25 = bm25

        guard (0...5).contains(config.retry.maxRetries) else { throw ArgumentError("config retry.maxRetries must be 0 to 5") }
        var triggers = Set<ValidationIssue.Severity>()
        for name in config.retry.triggers {
            guard let severity = ValidationIssue.Severity(rawValue: name) else {
                throw ArgumentError("unknown retry trigger \(name). Use error or warning")
            }
            triggers.insert(severity)
        }
        retryPolicy = RetryPolicy(maxRetries: config.retry.maxRetries, triggers: triggers)

        let s = config.sampling
        switch s.mode {
        case "greedy":
            if s.temperature != nil || s.topK != nil || s.topP != nil || s.seed != nil {
                warnings.append("greedy sampling ignores temperature, topK, topP and seed")
            }
            sampling = .standard
        case "random":
            if let k = s.topK, k < 1 { throw ArgumentError("config sampling.topK must be at least 1") }
            if let p = s.topP, !(p > 0 && p <= 1) { throw ArgumentError("config sampling.topP must be above 0 and at most 1") }
            if let t = s.temperature, t < 0 { throw ArgumentError("config sampling.temperature must not be negative") }
            if s.topK != nil, s.topP != nil { throw ArgumentError("config sampling takes topK or topP, not both") }
            sampling = SamplingSettings(greedy: false, temperature: s.temperature, topK: s.topK, topP: s.topP, seed: s.seed)
            if s.seed == nil { warnings.append("random sampling without a seed is not repeatable, so --cache will not store its answers") }
        default:
            throw ArgumentError("unknown sampling mode \(s.mode). Use greedy or random")
        }

        if let requested = config.samples {
            let seeds = try Self.checkSamples(requested, config: config)
            self.config.samples?.seeds = seeds
            samples = seeds.map { SamplingSettings(greedy: false, temperature: requested.temperature, topP: requested.topP, seed: $0) }
        } else {
            samples = []
        }

        guard let policy = WindfallApp.EscalationPolicy(rawValue: config.escalation) else {
            throw ArgumentError("unknown escalation \(config.escalation). Use never, onFailure or always")
        }
        escalation = policy

        var resolvedProfiles: [String: ResolvedRemoteProfile] = [:]
        for (name, profile) in config.remoteProfiles {
            var resolved = ResolvedRemoteProfile()
            if let file = profile.promptFile {
                let url = URL(fileURLWithPath: (file as NSString).expandingTildeInPath, relativeTo: baseDirectory)
                do {
                    let text = try String(contentsOf: url, encoding: .utf8)
                    resolved.rulesText = text.trimmingCharacters(in: .whitespacesAndNewlines)
                } catch {
                    throw ArgumentError("cannot read remoteProfiles.\(name).promptFile \(url.path): \(error.localizedDescription)")
                }
                guard let rules = resolved.rulesText, !rules.isEmpty else {
                    throw ArgumentError("remoteProfiles.\(name).promptFile \(url.path) is empty")
                }
                resolved.rulesSource = url.path
            } else if let variant = profile.promptVariant {
                guard let text = EvalConfig.variants[variant] else {
                    let names = EvalConfig.variants.keys.sorted().joined(separator: ", ")
                    throw ArgumentError("unknown remoteProfiles.\(name).promptVariant \(variant). Known: \(names)")
                }
                resolved.rulesText = text
                resolved.rulesSource = variant
            }
            if let retry = profile.retry {
                guard (0...5).contains(retry.maxRetries) else {
                    throw ArgumentError("remoteProfiles.\(name).retry.maxRetries must be 0 to 5")
                }
                var triggers = Set<ValidationIssue.Severity>()
                for trigger in retry.triggers {
                    guard let severity = ValidationIssue.Severity(rawValue: trigger) else {
                        throw ArgumentError("unknown remoteProfiles.\(name).retry trigger \(trigger). Use error or warning")
                    }
                    triggers.insert(severity)
                }
                resolved.retryPolicy = RetryPolicy(maxRetries: retry.maxRetries, triggers: triggers)
            }
            if let sampling = profile.sampling {
                resolved.sampling = try Self.remoteSampling(sampling, profile: name, warnings: &warnings)
            }
            resolvedProfiles[name] = resolved
        }
        self.remoteProfiles = resolvedProfiles

        if config.remoteRecord != nil, config.remoteReplay != nil {
            throw ArgumentError("config remoteRecord and remoteReplay are mutually exclusive")
        }
        if let folder = config.remoteRecord {
            let url = URL(fileURLWithPath: (folder as NSString).expandingTildeInPath, relativeTo: baseDirectory)
            remoteRecording = RemoteRecording(directory: url, mode: .record)
        } else if let folder = config.remoteReplay {
            let url = URL(fileURLWithPath: (folder as NSString).expandingTildeInPath, relativeTo: baseDirectory)
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                throw ArgumentError("config remoteReplay folder not found: \(url.path)")
            }
            remoteRecording = RemoteRecording(directory: url, mode: .replay)
        }
        if remoteRecording != nil, policy == .never {
            warnings.append("remoteRecord/remoteReplay has no effect while escalation is never")
        }

        for name in [config.fixture.plainFolder, config.fixture.repoFolder] where name.isEmpty || name.contains("/") {
            throw ArgumentError("fixture folder names must be one path component, got \"\(name)\"")
        }
        self.warnings = warnings
    }

/// Validates a remote profile's sampling. Chat Completions has no portable
    /// top-k field, so `topK` is an error rather than a silently ignored knob.
    private static func remoteSampling(
        _ s: EvalConfig.Sampling, profile: String, warnings: inout [String]
    ) throws -> SamplingSettings {
        guard s.topK == nil else {
            throw ArgumentError("remoteProfiles.\(profile).sampling.topK is not supported; use topP")
        }
        switch s.mode {
        case "greedy":
            if s.temperature != nil || s.topP != nil || s.seed != nil {
                warnings.append("remoteProfiles.\(profile) greedy sampling ignores temperature, topP and seed")
            }
            return .standard
        case "random":
            if let p = s.topP, !(p > 0 && p <= 1) {
                throw ArgumentError("remoteProfiles.\(profile).sampling.topP must be above 0 and at most 1")
            }
            if let t = s.temperature, t < 0 {
                throw ArgumentError("remoteProfiles.\(profile).sampling.temperature must not be negative")
            }
            if s.seed == nil {
                warnings.append("remoteProfiles.\(profile) random sampling without a seed is not repeatable")
            }
            return SamplingSettings(greedy: false, temperature: s.temperature, topK: nil, topP: s.topP, seed: s.seed)
        default:
            throw ArgumentError("unknown remoteProfiles.\(profile).sampling mode \(s.mode). Use greedy or random")
        }
    }

    /// Reads a template file. Trailing whitespace is dropped, as for
    /// `promptFile`; an empty file is an error.
    private static func readText(_ file: String, key: String, baseDirectory: URL?) throws -> String {
        let url = URL(fileURLWithPath: (file as NSString).expandingTildeInPath, relativeTo: baseDirectory)
        let raw: String
        do {
            raw = try String(contentsOf: url, encoding: .utf8)
        } catch {
            throw ArgumentError("cannot read \(key) \(url.path): \(error.localizedDescription)")
        }
        var text = raw
        while let last = text.last, last.isWhitespace { text.removeLast() }
        guard !text.isEmpty else { throw ArgumentError("\(key) \(url.path) is empty") }
        return text
    }

    /// Checks an oracle@k config and returns its seeds, 1 to `count` when it names none.
    static func checkSamples(_ samples: EvalConfig.Samples, config: EvalConfig) throws -> [UInt64] {
        guard (1...20).contains(samples.count) else { throw ArgumentError("config samples.count must be 1 to 20, got \(samples.count)") }
        if let t = samples.temperature, !(t >= 0) { throw ArgumentError("config samples.temperature must not be negative") }
        if let p = samples.topP, !(p > 0 && p <= 1) { throw ArgumentError("config samples.topP must be above 0 and at most 1") }
        let seeds = samples.seeds ?? (1...samples.count).map { UInt64($0) }
        guard seeds.count == samples.count else {
            throw ArgumentError("config samples.seeds needs one seed per sample: \(samples.count), got \(seeds.count)")
        }
        guard Set(seeds).count == seeds.count else { throw ArgumentError("config samples.seeds must all differ") }
        // G is the greedy proposal of normal use, and only the on-device model takes a seed.
        guard config.sampling.mode == "greedy" else {
            throw ArgumentError("samples are measured against the greedy proposal, so config sampling.mode must be greedy")
        }
        guard config.escalation == "never" else {
            throw ArgumentError("samples measure the on-device model, so config escalation must be never")
        }
        return seeds
    }

    /// Loads `--config FILE`, or the defaults when `path` is nil.
    /// - Parameter samples: the samples `--samples` asked for. A config that has its own is an error.
    static func load(path: String?, samples: EvalConfig.Samples?) throws -> EvalSettings {
        guard let samples else { return try load(path: path) }
        var config = EvalConfig()
        var base: URL?
        if let path {
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            config = try read(url)
            base = url.deletingLastPathComponent()
            guard config.samples == nil else {
                throw ArgumentError("\(url.lastPathComponent) has samples of its own: give them in the config or with --samples, not both")
            }
        }
        config.samples = samples
        return try EvalSettings(config, baseDirectory: base)
    }

    /// Loads `--config FILE`, or the defaults when `path` is nil.
    static func load(path: String?) throws -> EvalSettings {
        guard let path else { return standard }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        return try EvalSettings(read(url), baseDirectory: url.deletingLastPathComponent())
    }

    /// Reads and decodes a config file.
    private static func read(_ url: URL) throws -> EvalConfig {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw ArgumentError("cannot read config \(url.path): \(error.localizedDescription)")
        }
        let config: EvalConfig
        do {
            config = try EvalConfig.decode(data)
        } catch let error as ArgumentError {
            throw ArgumentError("\(url.lastPathComponent): \(error.message)")
        } catch {
            throw ArgumentError("\(url.lastPathComponent): \(error.localizedDescription)")
        }
        return config
    }

    /// The settings of one sample: the same agent with that sample's sampling.
    func forSample(_ sampling: SamplingSettings) -> EvalSettings {
        var copy = self
        copy.sampling = sampling
        return copy
    }

    /// What the config hash covers: every knob plus the rule text itself and
    /// the content of any template or synonym file, so editing one changes
    /// the hash. The file fields are nil when their config key is absent, so
    /// a config without them hashes exactly as before.
    private struct Hashed: Encodable {
        var config: EvalConfig
        var rulesSHA256: String
        /// Nil when no profile has prompt text, so the default hash is
        /// unchanged. A profile's prompt file content is hashed like the
        /// top-level one.
        var remoteProfileRulesSHA256: [String: String]?
        var exampleTemplate: String?
        var retryTemplate: String?
        var synonymTable: SynonymTable?
    }

    /// SHA-256 of the effective config.
    var sha256: String {
        let profileHashes = remoteProfiles.compactMapValues { profile in
            profile.rulesText.map { EvalHash.sha256($0) }
        }
        return EvalHash.sha256(json: Hashed(
            config: config,
            rulesSHA256: EvalHash.sha256(rulesText),
            remoteProfileRulesSHA256: profileHashes.isEmpty ? nil : profileHashes,
            exampleTemplate: config.exampleTemplateFile == nil ? nil : exampleTemplate,
            retryTemplate: config.retryTemplateFile == nil ? nil : retryTemplate,
            synonymTable: config.synonymFile == nil ? nil : synonymTable
        ))
    }
}

extension EvalSettings {
    /// The profile for a configured remote, keyed by `providerLabel/model`.
    func remoteProfile(for remote: RemoteConfig) -> ResolvedRemoteProfile? {
        remoteProfiles["\(remote.providerLabel)/\(remote.model)"]
    }

    /// The profile's retry policy for a configured remote, if any.
    func remoteRetryPolicy(for remote: RemoteConfig) -> RetryPolicy? {
        remoteProfile(for: remote)?.retryPolicy
    }

    /// Applies a matching profile to the remote generator only. Returns the
    /// profile applied, if any. The on-device generator is never touched.
    @discardableResult
    func applyRemoteProfile(to remote: inout RemoteGenerator) -> ResolvedRemoteProfile? {
        guard let profile = remoteProfile(for: remote.config) else { return nil }
        if let rulesText = profile.rulesText { remote.useCommandRules(rulesText) }
        if let sampling = profile.sampling { remote.sampling = sampling }
        return profile
    }
}
