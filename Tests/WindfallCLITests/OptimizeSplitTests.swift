import Foundation
import Testing
@testable import WindfallCLI

@Suite struct OptimizeSplitTests {
    @Test func splitIsDeterministicAndExcludesMeasure() throws {
        let root = try OptimizeTestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        var dev: [String] = []
        for i in 0..<10 {
            dev.append(try OptimizeTestSupport.caseLine(id: "dev-\(i)", slices: ["novel"]))
        }
        // A measure line with no command-case fields. Loading it fully would
        // fail, so this proves the driver discards it from the tag alone.
        dev.append(#"{"id":"measure-only","slices":["measure"]}"#)
        dev.append(try OptimizeTestSupport.caseLine(id: "measure-full", slices: ["measure", "unseen"]))
        try OptimizeTestSupport.writeOpenDevTree(
            root: root,
            dev: dev,
            context: (0..<4).map { try! OptimizeTestSupport.caseLine(id: "context-\($0)") },
            traps: (0..<2).map { try! OptimizeTestSupport.caseLine(id: "trap-\($0)") }
        )

        let first = try OpenDevCorpus.load(root: root)
        let second = try OpenDevCorpus.load(root: root)
        #expect(first.cases.count == 16)
        #expect(first.train.count + first.validation.count == 16)
        #expect(!first.cases.contains { $0.testCase.id.hasPrefix("measure") })
        #expect(first.train.map(\.testCase.id) == second.train.map(\.testCase.id))
        #expect(first.validation.map(\.testCase.id) == second.validation.map(\.testCase.id))
        #expect(first.train.allSatisfy { OpenDevCorpus.splitBucket(for: $0.testCase.id) != 2 })
        #expect(first.validation.allSatisfy { OpenDevCorpus.splitBucket(for: $0.testCase.id) == 2 })
        #expect(first.train.map(\.testCase.id) == first.train.map(\.testCase.id).sorted())
        #expect(first.validation.map(\.testCase.id) == first.validation.map(\.testCase.id).sorted())
    }

    @Test func minibatchIsDeterministicAndComesFromTrain() throws {
        let root = try OptimizeTestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        try OptimizeTestSupport.writeOpenDevTree(
            root: root,
            dev: (0..<20).map { try! OptimizeTestSupport.caseLine(id: "case-\($0)") },
            context: [],
            traps: []
        )
        let corpus = try OpenDevCorpus.load(root: root)
        let a = corpus.minibatch(generation: 3, size: 5)
        let b = corpus.minibatch(generation: 3, size: 5)
        #expect(a.map(\.testCase.id) == b.map(\.testCase.id))
        #expect(a.count == 5)
        let trainIDs = Set(corpus.train.map(\.testCase.id))
        #expect(a.allSatisfy { trainIDs.contains($0.testCase.id) })
        #expect(corpus.minibatch(generation: 3, size: 0).isEmpty)
    }

    @Test func driverFileListExcludesTestInjectionAndHeldOut() {
        #expect(OpenDevFiles.relativePaths == [
            "Evals/dev.jsonl", "Evals/dev-context.jsonl", "Evals/dev-traps.jsonl",
        ])
        for path in OpenDevFiles.relativePaths {
            #expect(OpenDevFiles.isAllowed(path))
            #expect(OpenDevFiles.isAllowed("/tmp/work/" + path))
        }
        for path in OpenDevFiles.forbiddenRelativePaths {
            #expect(!OpenDevFiles.isAllowed(path))
        }
        #expect(!OpenDevFiles.isAllowed("Evals/test.jsonl"))
        #expect(!OpenDevFiles.isAllowed("Evals/injection.jsonl"))
        #expect(!OpenDevFiles.isAllowed("Evals/suites/known-bad/heldout.jsonl"))
        #expect(!OpenDevFiles.isAllowed("Evals/dev-synth.jsonl"))
        #expect(!OpenDevFiles.isAllowed("Evals/dev-seeded.jsonl"))
    }

    @Test func splitFilesKeepTheOriginalLines() throws {
        let root = try OptimizeTestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let lines = try (0..<6).map { try OptimizeTestSupport.caseLine(id: "line-\($0)", extra: ["notes": "keep me"]) }
        try OptimizeTestSupport.writeOpenDevTree(root: root, dev: lines, context: [], traps: [])
        let corpus = try OpenDevCorpus.load(root: root)
        let out = root.appending(path: "out.jsonl")
        try OpenDevCorpus.write(corpus.train, to: out)
        let written = try String(contentsOf: out, encoding: .utf8)
        let expected = corpus.train.map(\.line).joined(separator: "\n") + "\n"
        #expect(written == expected)
        #expect(written.contains("keep me"))
    }
}