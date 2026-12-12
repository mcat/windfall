import Foundation
import Testing
import WindfallKit
import WindfallModel
import WindfallRecall
@testable import WindfallCLI

@Suite struct OptimizeCandidateTests {
    @Test func exportsTheFourBaseTextComponents() throws {
        let folder = try OptimizeTestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        try "Custom rules.\n\n".write(to: folder.appending(path: "rules.txt"), atomically: true, encoding: .utf8)
        try "Q: {request}\nA: {command}\n".write(
            to: folder.appending(path: "example.txt"), atomically: true, encoding: .utf8
        )
        try "Previous:{previousLead}{previous}{previousTrail}\n{issues?}\n{issues}\n{dryRun}\nAgain."
            .write(to: folder.appending(path: "retry.txt"), atomically: true, encoding: .utf8)
        try #"{"phrases":[["vanish","delete"]],"groups":[["delete","erase"]]}"#
            .write(to: folder.appending(path: "synonyms.json"), atomically: true, encoding: .utf8)
        let baseURL = try OptimizeTestSupport.baseConfig(in: folder, json: #"""
        {"promptFile":"rules.txt","exampleTemplateFile":"example.txt",
         "retryTemplateFile":"retry.txt","synonymFile":"synonyms.json",
         "examples":2,"listing":7,
         "features":{"rankOneFallback":true,"exactMatchShortcut":true}}
        """#)

        let base = try OptimizerCandidateFactory.loadBase(configURL: baseURL)
        let factory = OptimizerCandidateFactory(base: base, workDirectory: folder)
        let candidate = try factory.exportBase()

        #expect(candidate.components.prompt == "Custom rules.")
        #expect(candidate.components.exampleTemplate == "Q: {request}\nA: {command}")
        #expect(candidate.components.retryTemplate.hasSuffix("Again."))
        #expect(candidate.components.synonyms.phrases == [["vanish", "delete"]])
        #expect(candidate.components.synonyms.groups == [["delete", "erase"]])
        for component in OptimizerComponent.allCases {
            #expect(FileManager.default.fileExists(
                atPath: candidate.directory.appending(path: component.fileName).path
            ))
        }

        let settings = try EvalSettings.load(path: candidate.configURL.path)
        #expect(settings.config.examples == 2)
        #expect(settings.config.listing == 7)
        #expect(settings.rulesText == "Custom rules.")
        #expect(settings.exampleTemplate == "Q: {request}\nA: {command}")
        #expect(settings.synonymTable?.groups == [["delete", "erase"]])
        #expect(settings.config.features.rankOneFallback)
        #expect(!settings.config.features.exactMatchShortcut)
    }

    @Test func candidateConfigWritesEveryFeatureAndTheFourFiles() throws {
        let folder = try OptimizeTestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let baseURL = try OptimizeTestSupport.baseConfig(in: folder, json: #"{"features":{"broadRetry":true}}"#)
        let base = try OptimizerCandidateFactory.loadBase(configURL: baseURL)
        let factory = OptimizerCandidateFactory(base: base, workDirectory: folder)
        let candidate = try factory.exportBase()

        let data = try Data(contentsOf: candidate.configURL)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["promptFile"] as? String == OptimizerComponent.prompt.fileName)
        #expect(object["exampleTemplateFile"] as? String == OptimizerComponent.exampleTemplate.fileName)
        #expect(object["retryTemplateFile"] as? String == OptimizerComponent.retryTemplate.fileName)
        #expect(object["synonymFile"] as? String == OptimizerComponent.synonyms.fileName)
        #expect(object["samples"] == nil)
        #expect(object["remoteRecord"] == nil)
        #expect(object["remoteReplay"] == nil)
        #expect(object["escalation"] as? String == "never")

        let features = try #require(object["features"] as? [String: Any])
        #expect(Set(features.keys) == Set(HarnessFeatures.fieldNames))
        #expect(features.count == HarnessFeatures.fieldNames.count)
        #expect(features["broadRetry"] as? Bool == true)
        #expect(features["exactMatchShortcut"] as? Bool == false)
        #expect(features["redactSecrets"] as? Bool == false)
    }

    @Test func defaultBaseExportsTheCompiledText() throws {
        let folder = try OptimizeTestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let baseURL = try OptimizeTestSupport.baseConfig(in: folder)
        let base = try OptimizerCandidateFactory.loadBase(configURL: baseURL)
        let candidate = try OptimizerCandidateFactory(base: base, workDirectory: folder).exportBase()

        #expect(candidate.components.prompt == PromptBuilder.defaultCommandRole)
        #expect(candidate.components.exampleTemplate == PromptBuilder.defaultExampleTemplate)
        #expect(candidate.components.retryTemplate == PromptBuilder.defaultRetryTemplate)
        #expect(candidate.components.synonyms == SynonymTable.standard)
        let settings = try EvalSettings.load(path: candidate.configURL.path)
        #expect(settings.synonymTable == SynonymTable.standard)
    }

    @Test func baseConfigRejectsRemoteSamplingAndRecording() throws {
        let folder = try OptimizeTestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        for json in [
            #"{"escalation":"always"}"#,
            #"{"samples":{"count":2}}"#,
            #"{"remoteRecord":"rec"}"#,
            #"{"remoteReplay":"rec"}"#,
            #"{"remoteProfiles":{"fm/pcc":{"promptVariant":"minimal"}}}"#,
        ] {
            let url = try OptimizeTestSupport.baseConfig(in: folder, json: json)
            #expect(throws: OptimizerError.self) {
                try OptimizerCandidateFactory.loadBase(configURL: url)
            }
        }
    }
}