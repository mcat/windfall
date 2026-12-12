import Foundation
import Testing
import WindfallRecall
@testable import WindfallCLI

@Suite struct OptimizeGuardTests {
    private func components(
        prompt: String = "first line\nsecond line",
        example: String = "request: {request}\ncommand: {command}",
        retry: String = "previous {previous}\nissues {issues}",
        synonyms: SynonymTable = SynonymTable(phrases: [], groups: [["delete", "remove"]])
    ) -> OptimizerTextComponents {
        OptimizerTextComponents(
            prompt: prompt, exampleTemplate: example, retryTemplate: retry, synonyms: synonyms
        )
    }

    private func candidate(_ components: OptimizerTextComponents, id: String = "child") -> OptimizerCandidate {
        OptimizerCandidate(
            id: id,
            generation: 1,
            parentID: "parent",
            directory: URL(fileURLWithPath: "/tmp/candidate"),
            configURL: URL(fileURLWithPath: "/tmp/candidate/config.json"),
            components: components
        )
    }

    @Test func lineDiffCountsAdditionsAndReplacements() {
        #expect(OptimizerGuards.changedLines(from: "a\nb\nc", to: "a\nb\nc\nd") == 1)
        #expect(OptimizerGuards.changedLines(from: "a\nb\nc", to: "a\nB\nc") == 2)
        #expect(OptimizerGuards.changedLines(from: "a\nb", to: "a\nb") == 0)
        #expect(OptimizerGuards.changedLines(from: "", to: "a\nb") == 2)
        let old = (1...5).map { "line \($0)" }.joined(separator: "\n")
        let new = (1...14).map { "line \($0)" }.joined(separator: "\n")
        #expect(OptimizerGuards.changedLines(from: old, to: new) == 9)
    }

    @Test func ngramOverlapUsesEightWordsAndNormalizesCaseAndPunctuation() {
        let reference = "alpha bravo charlie delta echo foxtrot golf hotel india juliet"
        #expect(OptimizerGuards.hasReferenceOverlap(
            texts: ["prefix alpha bravo charlie delta echo foxtrot golf hotel suffix"],
            references: [reference]
        ))
        #expect(OptimizerGuards.hasReferenceOverlap(
            texts: ["ALPHA, bravo! charlie delta echo foxtrot golf hotel"],
            references: [reference]
        ))
        #expect(!OptimizerGuards.hasReferenceOverlap(
            texts: ["alpha bravo charlie delta echo foxtrot golf zulu"],
            references: [reference]
        ))
        #expect(!OptimizerGuards.hasReferenceOverlap(
            texts: ["alpha bravo charlie delta echo foxtrot golf"],
            references: [reference]
        ))
        #expect(OptimizerGuards.wordNGrams("one two three", n: 8).isEmpty)
    }

    @Test func guardsRejectAnOverlappingChild() {
        let parent = candidate(components(), id: "parent")
        var childComponents = components()
        childComponents.prompt += "\nalpha bravo charlie delta echo foxtrot golf hotel"
        let child = candidate(childComponents)
        let reasons = OptimizerGuards.rejectionReasons(
            parent: parent,
            child: child,
            references: ["alpha bravo charlie delta echo foxtrot golf hotel india juliet"]
        )
        #expect(reasons.contains { $0.contains("shingle") })
    }

    @Test func guardsRejectMoreThanEightChangedLines() {
        let parent = candidate(components(), id: "parent")
        var childComponents = components()
        childComponents.prompt += "\n" + (1...9).map { "extra \($0)" }.joined(separator: "\n")
        let child = candidate(childComponents)
        let reasons = OptimizerGuards.rejectionReasons(parent: parent, child: child, references: [])
        #expect(reasons.contains { $0.contains("cap") })
    }

    @Test func guardsRejectTwoComponentEditsAndEmptyComponents() {
        let parent = candidate(components(), id: "parent")
        var two = components()
        two.prompt += "\none"
        two.retryTemplate += "\ntwo"
        let twoReasons = OptimizerGuards.rejectionReasons(
            parent: parent, child: candidate(two), references: []
        )
        #expect(twoReasons.contains { $0.contains("not one") })

        var empty = components()
        empty.prompt = "   \n"
        let emptyReasons = OptimizerGuards.rejectionReasons(
            parent: parent, child: candidate(empty), references: []
        )
        #expect(emptyReasons.contains { $0.contains("empty") })
    }

    @Test func guardsAcceptASmallSingleComponentEdit() {
        let parent = candidate(components(), id: "parent")
        var childComponents = components()
        childComponents.prompt += "\nthird line"
        let reasons = OptimizerGuards.rejectionReasons(
            parent: parent, child: candidate(childComponents), references: ["unrelated reference words"]
        )
        #expect(reasons.isEmpty)
    }
}