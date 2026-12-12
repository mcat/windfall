import Testing
import WindfallKit
@testable import WindfallApp

/// How the new result fields and sources reach the user.
@Suite struct AgentResultFormattingTests {
    @Test func footerNamesRewritesMadeInCode() {
        var out = result("du -d 1 .")
        out.fixes = [AppliedFix(rule: "du --max-depth", before: "--max-depth=1", after: "-d 1")]
        #expect(ProposalFormatter.footer(out) == "on-device, 0.0 s, rewrote --max-depth=1 as -d 1")
    }

    @Test func footerWithoutRewritesIsUnchanged() {
        #expect(ProposalFormatter.footer(result("ls")) == "on-device, 0.0 s")
    }

    @Test func recipeSourcesAreNamed() {
        #expect(ProposalFormatter.sourceName(.recipe(reason: Agent.exactMatchReason)) == "recipe (exact match)")
        #expect(ProposalFormatter.sourceName(.recipe(reason: Agent.fallbackReason)) == "recipe (fallback)")
    }
}
