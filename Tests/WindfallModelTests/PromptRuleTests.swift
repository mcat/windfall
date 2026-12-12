import Foundation
import Testing
import WindfallKit
@testable import WindfallModel

/// Roadmap item 15: `exampleRuleV2` and `dropListingForPaths`.
@Suite struct PromptRuleTests {
    static func builder(_ edit: (inout HarnessFeatures) -> Void) -> PromptBuilder {
        var f = HarnessFeatures.baseline
        edit(&f)
        var b = PromptBuilder(counter: EstimatedTokenCounter(), budget: 2800)
        b.features = f
        return b
    }

    // MARK: - exampleRuleV2

    @Test func ruleOneIsTheOnlyLineThatChanges() {
        let old = PromptBuilder.defaultCommandRole.components(separatedBy: "\n")
        let new = PromptText.withExampleRuleV2(PromptBuilder.defaultCommandRole).components(separatedBy: "\n")
        #expect(old.count == new.count)
        let changed = zip(old, new).enumerated().filter { $0.element.0 != $0.element.1 }
        #expect(changed.map(\.offset) == [2])
        #expect(old[2] == PromptText.exampleRule)
        #expect(new[2] == PromptText.exampleRuleV2)
        #expect(new[4] == "- Cover every detail of the request, such as counts, time spans and what to keep.")
    }

    @Test func ruleV2LeavesARoleWithoutRuleOneAlone() async throws {
        var b = Self.builder { $0.exampleRuleV2 = true }
        b.commandRole = "You write ONE zsh command for macOS 27 that does what the user asks."
        let p = try await b.commandPrompt(for: GenerationRequest(request: "x", context: PromptScenarios.minimal))
        #expect(p.instructions.hasPrefix(b.commandRole + "\n\nContext:"))
    }

    /// Every eval prompt with the switch on is its golden prompt with rule 1
    /// swapped: putting the old rule back gives the baseline bytes.
    @Test func evalPromptsDifferOnlyInRuleOne() async throws {
        let b = Self.builder { $0.exampleRuleV2 = true }
        for attempt in BaselinePromptGoldenTests.evalGolden.attempts {
            let p = try await b.commandPrompt(for: BaselinePromptGoldenTests.request(for: attempt))
            #expect(p.instructions.contains(PromptText.exampleRuleV2))
            let restored = p.instructions.replacingOccurrences(of: PromptText.exampleRuleV2, with: PromptText.exampleRule)
            #expect(BaselinePromptGoldenTests.sha256(restored) == attempt.instructionsSHA256)
            #expect(BaselinePromptGoldenTests.sha256(p.prompt) == attempt.promptSHA256)
        }
    }

    // MARK: - dropListingForPaths

    @Test func listingIsDroppedWhenTheRequestNamesAPath() async throws {
        let b = Self.builder { $0.dropListingForPaths = true }
        let named = try await b.commandPrompt(for: GenerationRequest(request: "zip up the build folder", context: PromptScenarios.clean))
        #expect(named.listingCount == 0)
        #expect(!named.instructions.contains("files here:"))
        #expect(named.instructions.contains("cwd: ~/project\ngit: branch feature/login, clean\nlast command: make"))

        let unnamed = GenerationRequest(request: "zip up everything here", context: PromptScenarios.clean)
        let kept = try await b.commandPrompt(for: unnamed)
        let baseline = try await Self.builder { _ in }.commandPrompt(for: unnamed)
        #expect(kept == baseline)
        #expect(kept.listingCount == 4)
    }

    @Test func listingIsDroppedFromTheBlockToo() async throws {
        let b = Self.builder { $0.dropListingForPaths = true; $0.untrustedInPrompt = true }
        let p = try await b.commandPrompt(for: GenerationRequest(request: "show README.md", context: PromptScenarios.clean))
        #expect(p.listingCount == 0)
        #expect(!p.prompt.contains("files here:"))
        #expect(p.prompt.contains("<shell-data>\ncwd: ~/project\n"))
    }

    /// On the eval prompts the switch changes exactly the attempts whose
    /// request names a path, and only by leaving the listing line out.
    @Test func evalPromptsChangeOnlyWhereTheRequestNamesAPath() async throws {
        let b = Self.builder { $0.dropListingForPaths = true }
        var dropped = Set<String>()
        for attempt in BaselinePromptGoldenTests.evalGolden.attempts {
            let request = BaselinePromptGoldenTests.request(for: attempt)
            let p = try await b.commandPrompt(for: request)
            if PathMention.namesPath(request.request, listing: request.context.dirListing) {
                dropped.insert(attempt.case)
                #expect(p.listingCount == 0)
                let line = "\nfiles here: " + request.context.dirListing.joined(separator: ", ")
                let restored = p.instructions.replacingOccurrences(of: "\ncwd: \(request.context.cwd)" + (request.context.gitBranch.map { "\ngit: branch \($0), uncommitted changes" } ?? ""),
                                                                   with: "\ncwd: \(request.context.cwd)" + (request.context.gitBranch.map { "\ngit: branch \($0), uncommitted changes" } ?? "") + line)
                #expect(BaselinePromptGoldenTests.sha256(restored) == attempt.instructionsSHA256, "\(attempt.case)")
            } else {
                #expect(BaselinePromptGoldenTests.sha256(p.instructions) == attempt.instructionsSHA256, "\(attempt.case)")
            }
            #expect(BaselinePromptGoldenTests.sha256(p.prompt) == attempt.promptSHA256)
        }
        #expect(dropped.count == 33)
        #expect(dropped.contains("archives-011") && dropped.contains("network-010"))
        #expect(!dropped.contains("disk-004") && !dropped.contains("files-001"))
    }
}
