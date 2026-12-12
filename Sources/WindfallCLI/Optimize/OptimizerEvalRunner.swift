import Foundation

/// The objective and failure-cause counts read from one eval run file.
struct EvalRunObjective: Sendable {
    var objective: EvalObjective
    var failureCauses: [String: Int]
    var runFile: URL
}

/// Reads only the optimizer-relevant part of a run file, and refuses a run that
/// did not finish execution grading.
enum EvalRunObjectiveReader {
    private struct Envelope: Decodable {
        var objective: EvalObjective?
        var grading: Grading?
        var gradingPending: GradingPending?
        var results: [ResultTag]?
    }

    private struct Grading: Decodable {
        var grader: String
    }

    private struct GradingPending: Decodable {}

    private struct ResultTag: Decodable {
        var cause: String?
    }

    static func load(url: URL, requireGrader: String = "both") throws -> EvalRunObjective {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw OptimizerError.message("cannot read run file \(url.lastPathComponent): \(error.localizedDescription)")
        }
        let envelope: Envelope
        do {
            envelope = try JSONDecoder().decode(Envelope.self, from: data)
        } catch {
            throw OptimizerError.message("\(url.lastPathComponent) is not an eval run file: \(error.localizedDescription)")
        }
        guard let objective = envelope.objective else {
            throw OptimizerError.message("\(url.lastPathComponent) has no objective")
        }
        guard envelope.gradingPending == nil else {
            throw OptimizerError.message("\(url.lastPathComponent) still has execution grading pending")
        }
        guard envelope.grading?.grader == requireGrader else {
            throw OptimizerError.message(
                "\(url.lastPathComponent) was not graded with --grader \(requireGrader); refusing a regex-only score"
            )
        }
        var causes: [String: Int] = [:]
        for result in envelope.results ?? [] {
            if let cause = result.cause { causes[cause, default: 0] += 1 }
        }
        return EvalRunObjective(objective: objective, failureCauses: causes, runFile: url)
    }
}

/// Runs one candidate eval. The live implementation shells out; tests use a fake.
protocol OptimizerEvalRunner: Sendable {
    func evaluate(configURL: URL, evalFiles: [URL], label: String) async throws -> EvalRunObjective
}

/// Invokes `.build/release/windfall eval --config ... --grader both --perturb 1`.
struct SubprocessEvalRunner: OptimizerEvalRunner {
    var binaryURL: URL
    var workingDirectory: URL
    var logDirectory: URL

    init(binaryPath: String, workingDirectory: URL, logDirectory: URL) {
        self.binaryURL = URL(fileURLWithPath: binaryPath, relativeTo: workingDirectory).absoluteURL
        self.workingDirectory = workingDirectory
        self.logDirectory = logDirectory
    }

    static func arguments(configURL: URL, evalFiles: [URL], label: String) -> [String] {
        var arguments = [
            "eval",
            "--config", configURL.path,
            "--grader", "both",
            "--perturb", "1",
            "--label", label,
        ]
        for file in evalFiles { arguments += ["--file", file.path] }
        return arguments
    }

    func evaluate(configURL: URL, evalFiles: [URL], label: String) async throws -> EvalRunObjective {
        guard let first = evalFiles.first else { throw OptimizerError.message("no eval file for \(label)") }
        let runsDirectory = first.deletingLastPathComponent().appending(path: "runs", directoryHint: .isDirectory)
        let before = Set((try? FileManager.default.contentsOfDirectory(at: runsDirectory, includingPropertiesForKeys: nil)) ?? [])

        try FileManager.default.createDirectory(at: logDirectory, withIntermediateDirectories: true)
        let stdoutURL = logDirectory.appending(path: "\(label).stdout.log")
        let stderrURL = logDirectory.appending(path: "\(label).stderr.log")
        FileManager.default.createFile(atPath: stdoutURL.path, contents: nil)
        FileManager.default.createFile(atPath: stderrURL.path, contents: nil)
        let stdout = try FileHandle(forWritingTo: stdoutURL)
        let stderr = try FileHandle(forWritingTo: stderrURL)
        defer {
            try? stdout.close()
            try? stderr.close()
        }

        let process = Process()
        process.executableURL = binaryURL
        process.arguments = Self.arguments(configURL: configURL, evalFiles: evalFiles, label: label)
        process.currentDirectoryURL = workingDirectory
        process.standardOutput = stdout
        process.standardError = stderr
        do {
            try process.run()
        } catch {
            throw OptimizerError.message("cannot start \(binaryURL.path): \(error.localizedDescription)")
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw OptimizerError.message(
                "eval \(label) exited \(process.terminationStatus); see \(stderrURL.path)"
            )
        }

        let after = Set((try? FileManager.default.contentsOfDirectory(at: runsDirectory, includingPropertiesForKeys: nil)) ?? [])
        let newRuns = after.subtracting(before).filter { $0.pathExtension == "json" }
        guard newRuns.count == 1, let runFile = newRuns.first else {
            throw OptimizerError.message(
                "eval \(label) wrote \(newRuns.count) run files in \(runsDirectory.path), expected one"
            )
        }
        return try EvalRunObjectiveReader.load(url: runFile)
    }
}