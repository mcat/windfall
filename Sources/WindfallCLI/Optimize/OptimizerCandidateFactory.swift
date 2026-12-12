import Foundation
import WindfallKit
import WindfallModel
import WindfallRecall

/// The base config as decoded and as raw JSON, so candidate configs keep every
/// base knob while replacing the four text components and making features explicit.
public struct OptimizerBaseConfig {
    public var config: EvalConfig
    public var object: [String: Any]
    public var directory: URL
}

public struct OptimizerCandidateFactory {
    public var base: OptimizerBaseConfig
    public var workDirectory: URL

    public init(base: OptimizerBaseConfig, workDirectory: URL) {
        self.base = base
        self.workDirectory = workDirectory
    }

    public static func loadBase(configURL: URL) throws -> OptimizerBaseConfig {
        let data: Data
        do {
            data = try Data(contentsOf: configURL)
        } catch {
            throw OptimizerError.message("cannot read base config \(configURL.path): \(error.localizedDescription)")
        }
        let config: EvalConfig
        do {
            config = try EvalConfig.decode(data)
        } catch {
            throw OptimizerError.message("invalid base config: \(error.localizedDescription)")
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw OptimizerError.message("the base config must be a JSON object")
        }
        guard config.escalation == "never" else {
            throw OptimizerError.message("the optimizer base config must set escalation to \"never\"")
        }
        guard config.samples == nil else {
            throw OptimizerError.message("the optimizer base config must not set samples")
        }
        guard config.remoteRecord == nil, config.remoteReplay == nil else {
            throw OptimizerError.message("the optimizer base config must not set remoteRecord or remoteReplay")
        }
        guard config.remoteProfiles.isEmpty else {
            throw OptimizerError.message("the optimizer base config must not set remoteProfiles")
        }
        return OptimizerBaseConfig(
            config: config,
            object: object,
            directory: configURL.deletingLastPathComponent()
        )
    }

    /// Exports the base config's effective text components as the first candidate.
    public func exportBase() throws -> OptimizerCandidate {
        let settings: EvalSettings
        do {
            settings = try EvalSettings(base.config, baseDirectory: base.directory)
        } catch {
            throw OptimizerError.message("cannot resolve base config: \(error.localizedDescription)")
        }
        let components = OptimizerTextComponents(
            prompt: settings.rulesText,
            exampleTemplate: settings.exampleTemplate,
            retryTemplate: settings.retryTemplate,
            synonyms: settings.synonymTable ?? .standard
        )
        return try makeCandidate(components: components, generation: 0, parentID: nil)
    }

    /// Writes a child candidate with one component replaced.
    public func makeChild(
        parent: OptimizerCandidate,
        component: OptimizerComponent,
        text: String,
        generation: Int
    ) throws -> OptimizerCandidate {
        var components = parent.components
        try components.set(text, for: component)
        return try makeCandidate(components: components, generation: generation, parentID: parent.id)
    }

    public func makeCandidate(
        components: OptimizerTextComponents,
        generation: Int,
        parentID: String?
    ) throws -> OptimizerCandidate {
        let id = try Self.contentID(components)
        let directory = workDirectory
            .appending(path: "candidates", directoryHint: .isDirectory)
            .appending(path: id, directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try components.prompt.write(to: directory.appending(path: OptimizerComponent.prompt.fileName), atomically: true, encoding: .utf8)
            try components.exampleTemplate.write(
                to: directory.appending(path: OptimizerComponent.exampleTemplate.fileName), atomically: true, encoding: .utf8
            )
            try components.retryTemplate.write(
                to: directory.appending(path: OptimizerComponent.retryTemplate.fileName), atomically: true, encoding: .utf8
            )
            try OptimizerTextComponents.synonymText(components.synonyms).write(
                to: directory.appending(path: OptimizerComponent.synonyms.fileName), atomically: true, encoding: .utf8
            )
            let configURL = directory.appending(path: "config.json")
            try candidateConfigData().write(to: configURL, options: .atomic)
            // A candidate that cannot be loaded is a bug in the export, not a
            // candidate to evaluate.
            _ = try EvalSettings.load(path: configURL.path)
            return OptimizerCandidate(
                id: id, generation: generation, parentID: parentID,
                directory: directory, configURL: configURL, components: components
            )
        } catch let error as OptimizerError {
            throw error
        } catch {
            throw OptimizerError.message("cannot write candidate \(id): \(error.localizedDescription)")
        }
    }

    /// SHA-256 of the four component values, shortened for a directory name.
    public static func contentID(_ components: OptimizerTextComponents) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data: Data
        do {
            data = try encoder.encode(components)
        } catch {
            throw OptimizerError.message("cannot encode candidate components: \(error.localizedDescription)")
        }
        return String(EvalHash.sha256(data).prefix(16))
    }

    /// The base JSON with the four file keys, no sampling/remote side effects,
    /// and every HarnessFeatures field written out.
    public func candidateConfigData() throws -> Data {
        var object = base.object
        object["promptFile"] = OptimizerComponent.prompt.fileName
        object["exampleTemplateFile"] = OptimizerComponent.exampleTemplate.fileName
        object["retryTemplateFile"] = OptimizerComponent.retryTemplate.fileName
        object["synonymFile"] = OptimizerComponent.synonyms.fileName
        object["escalation"] = "never"
        object.removeValue(forKey: "samples")
        object.removeValue(forKey: "remoteRecord")
        object.removeValue(forKey: "remoteReplay")

        var features: [String: Any]
        do {
            let data = try JSONEncoder().encode(base.config.features)
            features = (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        } catch {
            throw OptimizerError.message("cannot encode base features: \(error.localizedDescription)")
        }
        for name in HarnessFeatures.fieldNames where features[name] == nil {
            features[name] = false
        }
        // The optimizer never measures the exact-match shortcut.
        features["exactMatchShortcut"] = false
        object["features"] = features

        do {
            var data = try JSONSerialization.data(
                withJSONObject: object,
                options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            )
            data.append(UInt8(ascii: "\n"))
            return data
        } catch {
            throw OptimizerError.message("cannot encode candidate config: \(error.localizedDescription)")
        }
    }
}