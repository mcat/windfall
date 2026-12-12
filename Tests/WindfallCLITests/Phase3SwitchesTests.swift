import Foundation
import Testing
import WindfallKit
@testable import WindfallCLI
@testable import WindfallModel
import WindfallRecall
import WindfallRisk

@Suite struct Phase3SwitchesTests {
    static let root = ShellScriptTests.repoRoot

    @Test func configsListEverySwitchAndMatchPreRegistration() throws {
        let production = try EvalSettings.load(
            path: Self.root.appending(path: "Evals/experiments/configs/items-8-9/production.json").path
        )
        let expectedEnabled: [(file: String, enabled: [String])] = [
            ("off", ["redactSecrets"]),
            ("item-13", ["redactSecrets", "splitSynonymGroups", "fileFolderRanking"]),
            ("mechanical-fixes", ["redactSecrets", "mechanicalFixes"]),
            ("strict-tldr", ["redactSecrets", "strictTldrLibrary"]),
            ("off-topic-echo", ["redactSecrets", "offTopicEcho"]),
        ]
        // The configs are frozen as measured. requestOutcome was added after
        // Phase 3, so it is absent from their files and decodes as false.
        let addedSincePhase3: Set<String> = ["requestOutcome"]
        for arm in expectedEnabled {
            let url = Self.root.appending(path: "Evals/experiments/configs/phase3-single-switches/\(arm.file).json")
            let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            #expect(Array(object.keys) == ["features"])
            let features = try #require(object["features"] as? [String: Bool])
// Frozen as measured: switches added after the run are left out
            // and decode as false.
            let addedSincePhase3: Set<String> = ["requestOutcome", "dryRunFeedback", "confidenceEscalation", "probeStep"]
            #expect(Set(features.keys).union(addedSincePhase3) == Set(HarnessFeatures.fieldNames))
            #expect(Set(features.keys).isDisjoint(with: addedSincePhase3))
            let settings = try EvalSettings.load(path: url.path)
            #expect(settings.config.features.enabled == arm.enabled)
            #expect(!settings.config.features.exactMatchShortcut)
            #expect(!settings.config.features.requestOutcome)
            if arm.file == "off" {
                #expect(settings.config == production.config)
            }
        }
    }

    @Test func offTopicEchoLeavesExplainAndOutputPromptsUnchangedAndFitsBudget() async throws {
        let context = ShellContext(
            cwd: "~/project", shell: "/bin/zsh", osVersion: "macOS", gitBranch: "main", gitDirty: false,
            dirListing: ["README.md", "src/"]
        )
        let offBuilder = PromptBuilder(counter: EstimatedTokenCounter())
        var onBuilder = PromptBuilder(counter: EstimatedTokenCounter())
        onBuilder.features.offTopicEcho = true

        let req = GenerationRequest(
            request: "display calendar",
            context: context,
            examples: [Recipe(request: "show calendar", command: "cal", risk: .safe)]
        )
        let offCmd = try await offBuilder.commandPrompt(for: req)
        let onCmd = try await onBuilder.commandPrompt(for: req)
        #expect(!offCmd.instructions.contains(PromptText.offTopicRule))
        #expect(onCmd.instructions.contains(PromptText.offTopicRule))
        #expect(onCmd.prompt == offCmd.prompt)

        let offExplain = try await offBuilder.explainPrompt(for: "cal", context: context)
        let onExplain = try await onBuilder.explainPrompt(for: "cal", context: context)
        #expect(onExplain == offExplain)

        let question = OutputQuestion(command: "cal", status: 0, output: "January 2026")
        let offOut = try await offBuilder.outputPrompt(for: question, context: context)
        let onOut = try await onBuilder.outputPrompt(for: question, context: context)
        #expect(onOut == offOut)

        // Check token budget across open dev cases (excluding measure slice).
        let openDev = try EvalCase.load(Self.root.appending(path: "Evals/dev.jsonl"))
            .filter { !($0.slices?.contains("measure") ?? false) }
        let contextCases = try EvalCase.load(Self.root.appending(path: "Evals/dev-context.jsonl"))
        let trapCases = try EvalCase.load(Self.root.appending(path: "Evals/dev-traps.jsonl"))
        let recipes = RecipeStore.loadDirectory(
            Self.root.appending(path: "Sources/WindfallRecall/Recipes", directoryHint: .isDirectory),
            warn: { _ in }
        )
        let retriever = BM25Retriever(recipes: recipes)
        for c in openDev + contextCases + trapCases where !c.isAnswer {
            let examples = retriever.top(4, for: c.request).map(\.recipe)
            let assembled = try await onBuilder.commandPrompt(
                for: GenerationRequest(request: c.request, context: context, examples: examples)
            )
            #expect(assembled.tokenCount <= onBuilder.budget)
        }
    }

    @Test func mechanicalFixesLeavesCuratedRecipesAndOpenDevReferencesUnchanged() throws {
        let rewriter = BSDRewriter()
        let recipes = RecipeStore.loadDirectory(
            Self.root.appending(path: "Sources/WindfallRecall/Recipes", directoryHint: .isDirectory),
            warn: { _ in }
        )
        #expect(recipes.count == 422)
        for recipe in recipes {
            let result = rewriter.repair(recipe.command)
            #expect(result.fixes.isEmpty, Comment(rawValue: "unexpected rewrite on curated recipe: \(recipe.command)"))
            #expect(result.command == recipe.command)
        }

        let openDev = try EvalCase.load(Self.root.appending(path: "Evals/dev.jsonl"))
            .filter { !($0.slices?.contains("measure") ?? false) }
        let contextCases = try EvalCase.load(Self.root.appending(path: "Evals/dev-context.jsonl"))
        let trapCases = try EvalCase.load(Self.root.appending(path: "Evals/dev-traps.jsonl"))
        let openCases = openDev + contextCases + trapCases
        #expect(openCases.count == 120)
        for c in openCases {
            guard let ref = c.reference, !ref.isEmpty else { continue }
            let result = rewriter.repair(ref)
            #expect(result.fixes.isEmpty, Comment(rawValue: "unexpected rewrite on \(c.id)"))
            #expect(result.command == ref)
        }
    }
}
