import Foundation
import Testing
import WindfallApp
import WindfallKit
@testable import WindfallModel
@testable import WindfallCLI

@Suite struct RemoteProfileTests {
    static func tempFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "wf-profile-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func emptyProfilesAreAbsentFromTheEncodedConfig() throws {
        let config = EvalConfig()
        #expect(config.remoteProfiles.isEmpty)
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(config)) as? [String: Any])
        #expect(object["remoteProfiles"] == nil)
        #expect(try EvalSettings(config).sha256 == EvalSettings.standard.sha256)
    }

    @Test func decodesAndValidatesProfiles() throws {
        let json = #"""
        {"remoteProfiles": {
          "fm/pcc": {
            "promptVariant": "minimal",
            "retry": {"maxRetries": 2, "triggers": ["error", "warning"]},
            "sampling": {"mode": "random", "temperature": 0.5, "topP": 0.9, "seed": 7}
          }
        }}
        """#
        let config = try EvalConfig.decode(Data(json.utf8))
        let profile = try #require(config.remoteProfiles["fm/pcc"])
        #expect(profile.promptVariant == "minimal")
        #expect(profile.retry?.maxRetries == 2)
        #expect(profile.sampling?.seed == 7)

        let settings = try EvalSettings(config)
        let resolved = try #require(settings.remoteProfiles["fm/pcc"])
        #expect(resolved.rulesText == EvalConfig.variants["minimal"])
        #expect(resolved.retryPolicy == RetryPolicy(maxRetries: 2, triggers: [.error, .warning]))
        #expect(resolved.sampling == SamplingSettings(greedy: false, temperature: 0.5, topK: nil, topP: 0.9, seed: 7))

        let remote = RemoteConfig(baseURL: "https://example.test/v1", model: "pcc", provider: "fm")
        #expect(settings.remoteProfile(for: remote) != nil)
        #expect(settings.remoteRetryPolicy(for: remote) == resolved.retryPolicy)
        #expect(settings.remoteProfile(for: RemoteConfig(baseURL: "https://example.test/v1", model: "other", provider: "fm")) == nil)
    }

    @Test func unknownProfileKeysAndBadValuesAreErrors() {
        #expect(throws: ArgumentError.self) {
            try EvalConfig.decode(Data(#"{"remoteProfiles": {"fm/pcc": {"promtpVariant": "minimal"}}}"#.utf8))
        }
        #expect(throws: ArgumentError.self) {
            try EvalSettings(EvalConfig.decode(Data(#"{"remoteProfiles": {"fm/pcc": {"promptVariant": "nope"}}}"#.utf8)))
        }
        #expect(throws: ArgumentError.self) {
            try EvalSettings(EvalConfig.decode(Data(#"{"remoteProfiles": {"fm/pcc": {"sampling": {"mode": "random", "topK": 5}}}}"#.utf8)))
        }
        #expect(throws: ArgumentError.self) {
            try EvalSettings(EvalConfig.decode(Data(#"{"remoteProfiles": {"fm/pcc": {"retry": {"maxRetries": 9}}}}"#.utf8)))
        }
        #expect(throws: ArgumentError.self) {
            try EvalSettings(EvalConfig.decode(Data(#"{"remoteProfiles": {"fm/pcc": {"retry": {"triggers": ["fatal"]}}}}"#.utf8)))
        }
        #expect(throws: ArgumentError.self) {
            try EvalSettings(EvalConfig.decode(Data(#"{"remoteProfiles": {"fm/pcc": {"sampling": {"mode": "beam"}}}}"#.utf8)))
        }
    }

    @Test func profilePromptFileIsRelativeHashedAndAppliedOnlyToRemote() throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let rules = folder.appending(path: "remote-rules.txt")
        try "Remote rules A.\n".write(to: rules, atomically: true, encoding: .utf8)
        let configURL = folder.appending(path: "config.json")
        try #"{"remoteProfiles": {"fm/pcc": {"promptFile": "remote-rules.txt"}}}"#.write(
            to: configURL, atomically: true, encoding: .utf8
        )

        let first = try EvalSettings.load(path: configURL.path)
        let remoteConfig = RemoteConfig(baseURL: "https://example.test/v1", model: "pcc", provider: "fm")
        var remote = RemoteGenerator(config: remoteConfig)
        let defaultRole = remote.promptBuilder.commandRole
        #expect(first.applyRemoteProfile(to: &remote) != nil)
        #expect(remote.promptBuilder.commandRole == "Remote rules A.")
        #expect(remote.promptBuilder.commandRole != defaultRole)
        #expect(remote.sampling == .standard)

        try "Remote rules B.".write(to: rules, atomically: true, encoding: .utf8)
        let second = try EvalSettings.load(path: configURL.path)
        #expect(first.sha256 != second.sha256)
        #expect(first.sha256 != EvalSettings.standard.sha256)
    }

    @Test func profileSamplingReachesOnlyTheRemoteGenerator() throws {
        let settings = try EvalTestSupport.settings { config in
            config.sampling = .init(mode: "random", temperature: 0.2, seed: 1)
            config.remoteProfiles["fm/pcc"] = .init(
                retry: .init(maxRetries: 2, triggers: ["warning"]),
                sampling: .init(mode: "random", temperature: 0.8, topP: 0.9, seed: 9)
            )
        }
        var remote = RemoteGenerator(config: RemoteConfig(baseURL: "https://example.test/v1", model: "pcc", provider: "fm"))
        settings.applyRemoteProfile(to: &remote)
        #expect(remote.sampling == SamplingSettings(greedy: false, temperature: 0.8, topK: nil, topP: 0.9, seed: 9))

        var factory = EvalTestSupport.factory(settings, responder: ScriptedResponder(["ls"]), remote: FixedRemote(command: "ls"))
        factory.remoteRetry = settings.remoteRetryPolicy(for: remote.config)
        let agent = factory.agent(perturbation: .pinned(settings.config.fixture), caseID: "t")
        #expect(agent.remoteRetry == RetryPolicy(maxRetries: 2, triggers: [.warning]))
        #expect(agent.retry == settings.retryPolicy)
    }

    @Test func profileKeysAreInTheConfigHash() throws {
        let base = EvalSettings.standard.sha256
        let changed = try EvalTestSupport.settings { config in
            config.remoteProfiles["fm/pcc"] = .init(promptVariant: "minimal")
        }
        #expect(changed.sha256 != base)
        let other = try EvalTestSupport.settings { config in
            config.remoteProfiles["fm/pcc"] = .init(promptVariant: "default")
        }
        #expect(other.sha256 != changed.sha256)
    }

    @Test func experimentConfigsMatchThePreRegistration() throws {
        let root = ShellScriptTests.repoRoot.appending(path: "Evals/experiments/configs/confidence-escalation")
        let off = try EvalSettings.load(path: root.appending(path: "off.json").path)
        let on = try EvalSettings.load(path: root.appending(path: "on.json").path)
        #expect(off.config.features.enabled == ["redactSecrets", "strictTldrLibrary", "offTopicEcho"])
        #expect(on.config.features.enabled == ["redactSecrets", "strictTldrLibrary", "offTopicEcho", "confidenceEscalation"])
        #expect(off.config.escalation == "onFailure" && on.config.escalation == "onFailure")
        for name in ["off", "on"] {
            let url = root.appending(path: "\(name).json")
            let raw = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            let features = try #require(raw["features"] as? [String: Bool])
            // requestOutcome and probeStep were added after this experiment's
            // configs.
            let addedSince: Set<String> = ["requestOutcome", "probeStep"]
            #expect(Set(features.keys).union(addedSince) == Set(HarnessFeatures.fieldNames))
            #expect(Set(features.keys).isDisjoint(with: addedSince))
        }
        var offAsOn = off.config
        offAsOn.features.confidenceEscalation = true
        #expect(offAsOn == on.config)

        let record = try EvalSettings.load(path: root.appending(path: "record.json").path)
        #expect(record.remoteRecording?.mode == .record)
        #expect(record.config.features.confidenceEscalation)
        for name in ["off-replay", "on-replay"] {
            let url = root.appending(path: "\(name).json")
            let config = try EvalConfig.decode(try Data(contentsOf: url))
            #expect(config.remoteReplay == "../../runs/confidence-escalation-recording")
            #expect(config.remoteRecord == nil)
            #expect(config.features.confidenceEscalation == (name == "on-replay"))
        }
    }
}
