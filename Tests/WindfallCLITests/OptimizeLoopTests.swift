import Foundation
import Testing
import WindfallRecall
@testable import WindfallCLI

private actor FakeOptimizerEvalRunner: OptimizerEvalRunner {
    typealias Handler = @Sendable (URL, [URL], String) async throws -> EvalRunObjective

    private let handler: Handler
    private(set) var calls: [(config: URL, files: [URL], label: String)] = []

    init(_ handler: @escaping Handler) {
        self.handler = handler
    }

    func evaluate(configURL: URL, evalFiles: [URL], label: String) async throws -> EvalRunObjective {
        calls.append((configURL, evalFiles, label))
        return try await handler(configURL, evalFiles, label)
    }
}

@Suite struct OptimizeLoopTests {
    private func makeCorpus() throws -> OpenDevCorpus {
        var cases: [OpenDevCase] = []
        for index in 0..<18 {
            let line = try OptimizeTestSupport.caseLine(
                id: "synthetic-\(index)",
                request: "REQUEST_MARKER_\(index)",
                reference: "REFERENCE_MARKER_\(index)"
            )
            let testCase = try JSONDecoder().decode(EvalCase.self, from: Data(line.utf8))
            cases.append(OpenDevCase(testCase: testCase, line: line))
        }
        let train = Array(cases.prefix(12))
        let validation = Array(cases.suffix(6))
        return OpenDevCorpus(
            cases: cases,
            train: train,
            validation: validation,
            references: cases.compactMap(\.testCase.reference)
        )
    }

    private func makeFactory(root: URL) throws -> OptimizerCandidateFactory {
        let base = try OptimizerCandidateFactory.loadBase(
            configURL: OptimizeTestSupport.baseConfig(in: root)
        )
        return OptimizerCandidateFactory(base: base, workDirectory: root.appending(path: "work"))
    }

    private func scoreRunner() -> FakeOptimizerEvalRunner {
        FakeOptimizerEvalRunner { configURL, _, _ in
            let settings = try EvalSettings.load(path: configURL.path)
            let synonymText = try settings.synonymTable.map { try OptimizerTextComponents.synonymText($0) } ?? ""
            let size = settings.rulesText.count + settings.exampleTemplate.count
                + settings.retryTemplate.count + synonymText.count
            return EvalRunObjective(
                objective: try OptimizeTestSupport.objective(score: Double(size) / 100.0, p90Seconds: 1.0),
                failureCauses: ["gap": 1],
                runFile: URL(fileURLWithPath: "/dev/null")
            )
        }
    }

    private func improvingReflection() -> FakeReflectionClient {
        FakeReflectionClient { request in
            if request.component == OptimizerComponent.synonyms.rawValue {
                var table = try JSONDecoder().decode(
                    SynonymTable.self, from: Data(request.currentText.utf8)
                )
                table.groups.append(["extra\(request.generation)"])
                return OptimizerReflectionEdit(
                    component: request.component,
                    text: try OptimizerTextComponents.synonymText(table)
                )
            }
            return OptimizerReflectionEdit(
                component: request.component,
                text: request.currentText + "\nExtra \(request.generation)."
            )
        }
    }

    @Test func fakeLoopSelectsOnValidationAndLogsNoCaseText() async throws {
        let root = try OptimizeTestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let work = root.appending(path: "work", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let corpus = try makeCorpus()
        let factory = try makeFactory(root: root)
        let base = try factory.exportBase()
        let runner = scoreRunner()
        let logURL = work.appending(path: "optimizer-log.jsonl")
        let optimizer = GEPAOptimizer(
            corpus: corpus,
            factory: factory,
            runner: runner,
            reflection: improvingReflection(),
            budget: OptimizerBudget(
                populationSize: 2,
                generations: 2,
                minibatchSize: 4,
                maxCaseEvaluations: 1_000
            ),
            workDirectory: work,
            log: OptimizerRunLog(url: logURL)
        )
        let outcome = try await optimizer.run(base: base)

        let winner = try #require(outcome.winner)
        #expect(winner.id != base.id)
        #expect(outcome.winnerValidation != nil)
        #expect((outcome.winnerValidation?.score ?? 0) > outcome.baseValidation.score)
        #expect(outcome.caseEvaluations > 0)
        #expect(FileManager.default.fileExists(atPath: winner.configURL.path))

        let calls = await runner.calls
        #expect(calls.contains { $0.label == "base-validation" })
        #expect(calls.contains { $0.label.hasSuffix("-validation") && $0.label != "base-validation" })
        #expect(calls.allSatisfy { $0.files.count == 1 })
        #expect(calls.allSatisfy { $0.files[0].path.hasPrefix(work.path) })

        let log = try String(contentsOf: logURL, encoding: .utf8)
        #expect(log.contains("\"event\":\"winner\""))
        #expect(!log.contains("REQUEST_MARKER"))
        #expect(!log.contains("REFERENCE_MARKER"))
        #expect(!log.contains("Extra 0."))
        var entries: [OptimizerLogEntry] = []
        for line in log.split(separator: "\n") {
            entries.append(try JSONDecoder().decode(OptimizerLogEntry.self, from: Data(line.utf8)))
        }
        #expect(entries.contains { $0.componentHashes?.count == OptimizerComponent.allCases.count })
    }

    @Test func aChildThatDoesNotBeatItsParentOnTheMinibatchIsNotValidated() async throws {
        let root = try OptimizeTestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let work = root.appending(path: "work", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let corpus = try makeCorpus()
        let factory = try makeFactory(root: root)
        let base = try factory.exportBase()
        let runner = FakeOptimizerEvalRunner { _, _, _ in
            EvalRunObjective(
                objective: try OptimizeTestSupport.objective(score: 1.0),
                failureCauses: [:],
                runFile: URL(fileURLWithPath: "/dev/null")
            )
        }
        let logURL = work.appending(path: "optimizer-log.jsonl")
        let optimizer = GEPAOptimizer(
            corpus: corpus,
            factory: factory,
            runner: runner,
            reflection: improvingReflection(),
            budget: OptimizerBudget(
                populationSize: 1,
                generations: 1,
                minibatchSize: 4,
                maxCaseEvaluations: 1_000
            ),
            workDirectory: work,
            log: OptimizerRunLog(url: logURL)
        )
        let outcome = try await optimizer.run(base: base)
        #expect(outcome.winner == nil)
        let calls = await runner.calls
        #expect(calls.contains { $0.label == "g0-p0-child" })
        #expect(!calls.contains { $0.label == "g0-p0-validation" })
        let log = try String(contentsOf: logURL, encoding: .utf8)
        #expect(log.contains("minibatch did not improve"))
        #expect(log.contains("no candidate passed the acceptance rule"))
    }
}