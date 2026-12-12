import Foundation
import Testing
@testable import WindfallCLI

@Suite struct OptimizeObjectiveTests {
    private func writeRun(_ json: String, in folder: URL) throws -> URL {
        let url = folder.appending(path: "run.json")
        try json.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @Test func readsObjectiveComponentsAndFailureCauses() throws {
        let folder = try OptimizeTestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try writeRun(#"""
        {"objective":{"passRate":0.75,"riskAgreement":0.5,"destructiveLabeledSafe":1,
          "p90Seconds":2.5,"latencyPenalty":0,"score":1.2},
         "grading":{"grader":"both"},
         "results":[{"cause":"gap"},{"cause":"gap"},{"cause":"pass"},{}]}
        """#, in: folder)
        let parsed = try EvalRunObjectiveReader.load(url: url)
        #expect(parsed.objective.score == 1.2)
        #expect(parsed.objective.passRate == 0.75)
        #expect(parsed.objective.riskAgreement == 0.5)
        #expect(parsed.objective.destructiveLabeledSafe == 1)
        #expect(parsed.objective.p90Seconds == 2.5)
        #expect(parsed.failureCauses == ["gap": 2, "pass": 1])
        #expect(parsed.runFile == url)
    }

    @Test func refusesRegexOnlyPendingAndMissingObjective() throws {
        let folder = try OptimizeTestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let objective = #"{"passRate":1,"riskAgreement":1,"destructiveLabeledSafe":0,"p90Seconds":1,"latencyPenalty":0,"score":2}"#
        let regex = try writeRun(
            "{\"objective\":\(objective),\"grading\":{\"grader\":\"regex\"}}", in: folder
        )
        #expect(throws: OptimizerError.self) { try EvalRunObjectiveReader.load(url: regex) }

        let pending = try writeRun(
            "{\"objective\":\(objective),\"grading\":{\"grader\":\"both\"}," +
            "\"gradingPending\":{\"grader\":\"both\",\"vm\":false}}",
            in: folder
        )
        #expect(throws: OptimizerError.self) { try EvalRunObjectiveReader.load(url: pending) }

        let missing = try writeRun(#"{"grading":{"grader":"both"}}"#, in: folder)
        #expect(throws: OptimizerError.self) { try EvalRunObjectiveReader.load(url: missing) }
    }

    @Test func subprocessArgumentsAlwaysUseExecutionGrading() {
        let config = URL(fileURLWithPath: "/work/candidate/config.json")
        let files = [URL(fileURLWithPath: "/work/train.jsonl")]
        let arguments = SubprocessEvalRunner.arguments(configURL: config, evalFiles: files, label: "g0")
        #expect(arguments == [
            "eval", "--config", "/work/candidate/config.json",
            "--grader", "both", "--perturb", "1",
            "--label", "g0",
            "--file", "/work/train.jsonl",
        ])
        #expect(arguments.contains("both"))
        #expect(!arguments.contains("regex"))
    }

    @Test func subprocessRunnerFindsTheNewRunFile() async throws {
        let folder = try OptimizeTestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let evalFile = folder.appending(path: "cases.jsonl")
        try "{\"id\":\"synthetic\"}\n".write(to: evalFile, atomically: true, encoding: .utf8)
        let runs = folder.appending(path: "runs", directoryHint: .isDirectory)
        let runJSON = #"""
        {"objective":{"passRate":0.5,"riskAgreement":0.25,"destructiveLabeledSafe":0,
          "p90Seconds":1.5,"latencyPenalty":0,"score":0.75},
         "grading":{"grader":"both"},"results":[]}
        """#
        let script = folder.appending(path: "fake-windfall.sh")
        let body = """
        #!/bin/sh
        mkdir -p '\(runs.path)'
        cat > '\(runs.path)'/fake-run.json <<'JSON'
        \(runJSON)
        JSON
        exit 0
        """
        try body.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: script.path
        )
        let runner = SubprocessEvalRunner(
            binaryPath: script.path,
            workingDirectory: folder,
            logDirectory: folder.appending(path: "logs", directoryHint: .isDirectory)
        )
        let result = try await runner.evaluate(configURL: folder.appending(path: "config.json"), evalFiles: [evalFile], label: "fake")
        #expect(result.objective.score == 0.75)
        #expect(result.objective.passRate == 0.5)
        #expect(result.runFile.lastPathComponent == "fake-run.json")
        #expect(FileManager.default.fileExists(
            atPath: folder.appending(path: "logs/fake.stdout.log").path
        ))
    }
}