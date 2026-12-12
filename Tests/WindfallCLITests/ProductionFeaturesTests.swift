import Foundation
import Testing
@testable import WindfallApp
import WindfallKit
@testable import WindfallCLI

/// The switches windfall runs with, from the roadmap items 11 to 15
/// experiment (Evals/experiments/bundle-11-15-results.md), the items 16 to
/// 18 experiment (Evals/experiments/items-16-18-results.md) and the Phase 3
/// single-switch experiment (Evals/experiments/phase3-single-switches-results.md),
/// and where they reach.
@Suite struct ProductionFeaturesTests {
    /// The items 11 to 15 bundle failed its decision rule, so none of its
    /// switches that change the model's input or the agent's answers is on.
    /// Secret redaction is the owner's privacy choice. The man-page flag table
    /// (item 16) passed its own decision rule, but its review found correct
    /// commands it rejected, and the fix came after the held-out data was read,
    /// so it is off again; items 17 and 18 did not pass. Phase 3 kept the
    /// strict tldr tier and the off-topic rule, which the owner accepted on
    /// 2026-12-05; the item 13 pair and the mechanical fixes failed their rule.
    @Test func productionIsTheBaselinePlusRedactionAndPhase3() {
        #expect(HarnessFeatures.production.enabled == ["redactSecrets", "strictTldrLibrary", "offTopicEcho"])
        var withoutKept = HarnessFeatures.production
        withoutKept.redactSecrets = false
        withoutKept.strictTldrLibrary = false
        withoutKept.offTopicEcho = false
        #expect(withoutKept == .baseline)
    }

    /// Normal use's own validator follows `Composition.features`: with the flag
    /// table off, an option the man page does not list is no error, and a
    /// correct command for a tool whose page is incomplete is left alone.
    @Test func compositionLintsWithTheProductionSwitches() async throws {
        let home = try TemporaryHome()
        let parts = Composition(options: GlobalOptions(noHistory: true), useHistory: false, warn: { _ in }, environment: home.environment)
        let agent = parts.agent(escalation: .never)
        #expect(agent.features.flagTable == HarnessFeatures.production.flagTable)
        #expect(!agent.features.flagTable)
        for command in ["ls --bogus-option-for-test", "afplay -v 0.3 song.mp3", "open --new -a Terminal", "ls -la"] {
            let issues = await agent.validator.validate(command)
            #expect(!issues.contains { $0.message.hasSuffix("according to its man page") }, "\(command)")
        }
    }

    /// Redaction reaches the two places it acts on: history and remote calls.
    @Test func compositionRedactsHistoryAndRemote() throws {
        let home = try TemporaryHome()
        let parts = Composition(options: GlobalOptions(noHistory: true), useHistory: false, warn: { _ in }, environment: home.environment)
        #expect(Composition.features.redactSecrets)
        #expect(parts.primaryGenerator.builder.features.redactSecrets)
    }

    /// Normal use gets every production switch: the agent loop, retrieval and the prompt.
    @Test func compositionUsesProduction() throws {
        let home = try TemporaryHome()
        let parts = Composition(options: GlobalOptions(noHistory: true), useHistory: false, warn: { _ in }, environment: home.environment)
        #expect(Composition.features == .production)
        #expect(parts.agent(escalation: .never).features == .production)
        #expect(parts.retriever.parameters.splitSynonymGroups == HarnessFeatures.production.splitSynonymGroups)
        #expect(parts.retriever.parameters.fileFolderRanking == HarnessFeatures.production.fileFolderRanking)
        #expect(parts.primaryGenerator.builder.features == .production)
    }

    /// Phase 3's kept switches reach normal use: the strict tldr tier loads
    /// its library-side records into the secondary index, and the off-topic
    /// rule reaches the command prompt.
    @Test func phase3SwitchesReachNormalUse() throws {
        let home = try TemporaryHome()
        let parts = Composition(options: GlobalOptions(noHistory: true), useHistory: false, warn: { _ in }, environment: home.environment)
        #expect(parts.retriever.parameters.strictTldr)
        #expect(!parts.retriever.parameters.includeTldr)
        #expect(!parts.store.tldr.isEmpty)
        #expect(parts.primaryGenerator.builder.features.offTopicEcho)
    }

    /// The eval takes its switches from the config only, so the shortcut stays
    /// out of measurement and a config with no features still measures the baseline.
    @Test func evalIgnoresProduction() throws {
        #expect(EvalConfig().features == .baseline)
        let settings = EvalSettings.standard
        #expect(!settings.bm25.splitSynonymGroups && !settings.bm25.fileFolderRanking)
        let factory = EvalTestSupport.factory(settings, responder: ScriptedResponder(["ls"]))
        #expect(factory.agent(perturbation: .pinned(settings.config.fixture), caseID: "t").features == .baseline)
        #expect(factory.generator().builder.features == .baseline)
    }
}
