import CryptoKit
import Foundation
import Testing
import WindfallKit
@testable import WindfallModel

/// The switch-off path of roadmap items 11 and 15: with `untrustedInPrompt`,
/// `exampleRuleV2` and `dropListingForPaths` off, every prompt must be the
/// one the harness sent before the switches existed, byte for byte. The
/// switches owned by other stages, and `redactSecrets` (which only touches
/// history and remote calls), must not change an on-device prompt either.
@Suite struct BaselinePromptGoldenTests {
    /// Feature sets whose prompt switches are all off.
    static let offSets: [HarnessFeatures] = {
        var others = HarnessFeatures.baseline
        others.exactMatchShortcut = true
        others.rankOneFallback = true
        others.splitSynonymGroups = true
        others.fileFolderRanking = true
        others.broadRetry = true
        others.mechanicalFixes = true
        var redacting = others
        redacting.redactSecrets = true
        return [.baseline, others, redacting]
    }()

    // MARK: - The eval's own prompts

    struct EvalGolden: Decodable {
        struct Case: Decodable { var request: String; var examples: [[String]] }
        struct Issue: Decodable { var severity: String; var message: String; var fixHint: String? }
        struct Attempt: Decodable {
            var `case`: String
            var run: Int
            var attempt: Int
            var cwd: String
            var gitBranch: String?
            var gitDirty: Bool?
            var listing: [String]
            var examples: [Int]
            var previousCommand: String?
            var feedback: [Issue]?
            var listingInPrompt: Int
            var examplesInPrompt: Int
            var instructionsSHA256: String
            var promptSHA256: String
        }
        var cases: [String: Case]
        var attempts: [Attempt]
    }

    static let evalGolden: EvalGolden = try! JSONDecoder().decode(EvalGolden.self, from: Data(GoldenEvalPrompts.json.utf8))

    static func sha256(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The request the eval built for one traced attempt.
    static func request(for attempt: EvalGolden.Attempt) -> GenerationRequest {
        let c = evalGolden.cases[attempt.case]!
        let context = ShellContext(
            cwd: attempt.cwd, shell: "/bin/zsh", osVersion: "macOS 27.2.1",
            gitBranch: attempt.gitBranch, gitDirty: attempt.gitDirty, dirListing: attempt.listing
        )
        let examples = attempt.examples.map { Recipe(request: c.examples[$0][0], command: c.examples[$0][1], risk: .safe) }
        let feedback = (attempt.feedback ?? []).map {
            ValidationIssue(severity: $0.severity == "error" ? .error : .warning, message: $0.message, fixHint: $0.fixHint)
        }
        return GenerationRequest(request: c.request, context: context, examples: examples, feedback: feedback, previousCommand: attempt.previousCommand)
    }

    @Test func goldenCoversTheWholeBaselineRun() {
        let golden = Self.evalGolden
        #expect(golden.cases.count == 96)
        #expect(golden.attempts.count == 294)
        #expect(Set(golden.attempts.map(\.run)) == [0, 1, 2])
        #expect(golden.attempts.contains { $0.previousCommand != nil })
        #expect(golden.attempts.contains { $0.gitBranch != nil })
    }

    @Test(arguments: offSets)
    func evalPromptsMatchTheBaselineTrace(features: HarnessFeatures) async throws {
        var builder = PromptBuilder(counter: EstimatedTokenCounter(), budget: 2800)
        builder.features = features
        var mismatches: [String] = []
        for attempt in Self.evalGolden.attempts {
            let p = try await builder.commandPrompt(for: Self.request(for: attempt))
            let id = "\(attempt.case) run \(attempt.run) attempt \(attempt.attempt)"
            if Self.sha256(p.instructions) != attempt.instructionsSHA256 { mismatches.append(id + " instructions") }
            if Self.sha256(p.prompt) != attempt.promptSHA256 { mismatches.append(id + " prompt") }
            if p.listingCount != attempt.listingInPrompt || p.examplesUsed.count != attempt.examplesInPrompt {
                mismatches.append(id + " counts")
            }
        }
        #expect(mismatches.isEmpty, "\(mismatches.count) differ, first: \(mismatches.prefix(5))")
    }

    // MARK: - Scenarios the eval does not reach

    struct ScenarioGolden: Decodable {
        var prompts: [String: PromptScenarios.Rendered]
        var remote: [String: String]
    }

    static let scenarioGolden: ScenarioGolden = try! JSONDecoder().decode(ScenarioGolden.self, from: Data(GoldenScenarioPrompts.json.utf8))

    @Test(arguments: offSets)
    func scenarioPromptsMatchTheGolden(features: HarnessFeatures) async throws {
        let rendered = try await PromptScenarios.render(features: features)
        let golden = Self.scenarioGolden.prompts
        #expect(rendered.keys.sorted() == golden.keys.sorted())
        for (name, expected) in golden.sorted(by: { $0.key < $1.key }) {
            #expect(rendered[name] == expected, "scenario \(name) changed")
        }
    }

    @Test(arguments: offSets)
    func remoteBodiesMatchTheGolden(features: HarnessFeatures) async throws {
        let bodies = try await PromptScenarios.remoteBodies(features: features)
        #expect(bodies == Self.scenarioGolden.remote)
    }

    /// Marking examples personal or bundled changes nothing while `untrustedInPrompt` is off.
    @Test(arguments: offSets)
    func recipeOriginIsIgnoredWhenOff(features: HarnessFeatures) async throws {
        var marked = PromptScenarios.examples
        marked[0].origin = .personal
        marked[1].origin = .bundled
        marked[3].origin = .personal
        let rendered = try await PromptScenarios.render(features: features, examples: marked)
        for (name, expected) in Self.scenarioGolden.prompts where name.hasPrefix("command.") {
            #expect(rendered[name] == expected, "scenario \(name) changed")
        }
        #expect(try await PromptScenarios.remoteBodies(features: features, examples: marked) == Self.scenarioGolden.remote)
    }
}
