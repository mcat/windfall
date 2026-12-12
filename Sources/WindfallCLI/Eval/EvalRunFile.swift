import Foundation

/// One run of `--perturb K`: its perturbation and its results.
struct EvalRunRecord: Codable, Sendable {
    var run: Int
    var perturbation: EvalPerturbation
    var summary: EvalSummary
    var results: [EvalResult]
}

/// The JSON file every eval run writes to `<eval file folder>/runs/`.
///
/// `summary` and `results` are run 0 (the pinned prompt), the same shape the
/// older `--json` output had, so older files load too: everything else is
/// optional. `runs` holds every run when K is above 1.
struct EvalRunFile: Codable, Sendable {
    static let currentFormat = "windfall-eval-run/1"

    var format: String?
    var createdAt: String?
    var fingerprint: EvalFingerprint?
    var config: EvalConfig?
    /// Variant name or prompt file the rule text came from.
    var rulesSource: String?
    var warnings: [String]?
    var summary: EvalSummary
    var results: [EvalResult]
    var runs: [EvalRunRecord]?
    var stability: StabilityReport?
    var latency: LatencyReport?
    /// The trace file's name, in the same folder.
    var trace: String?
    /// How the exec grader ran (`--grader exec|both`, `--regrade`). Nil for a regex-only run.
    var grading: GradingRecord?
    /// An oracle@k run's samples (`--samples K`), sample 1 first: every
    /// command case once more on run 0's context, with random sampling. The
    /// greedy proposals are `results`. Nil, and absent, in an ordinary run.
    var samples: [EvalSampleRecord]?
    /// The oracle@k measures over `results` and `samples`. Nil, and absent, without samples.
    var oracle: OracleReport?
    /// The optimizer's scalar objective (research 5.2) over run 0's results
    /// and the run's p90 latency, with its components. Nil in older files.
    var objective: EvalObjective?
    /// The execution grading still to come. A run with `--grader exec|both`
    /// writes its file with this set and the pattern verdicts before it
    /// grades, so a run stopped or crashed while grading keeps every
    /// proposal, and writes the file again without it when grading ends.
    /// `--regrade` with its flags finishes a file that still has it. Nil, and
    /// absent, otherwise.
    var gradingPending: PendingGrading?

    /// Results of every run, run 0 first. One run for older files. The
    /// samples of an oracle@k run are not runs: see `samples`.
    var allRuns: [[EvalResult]] { runs.map { $0.map(\.results) } ?? [results] }

    /// The file with only the results tagged with `slice`, in every run, for
    /// `--compare --slice`. Summaries are left as they were; the comparison
    /// reads only the results.
    func keeping(slice: String) -> EvalRunFile {
        let inSlice: (EvalResult) -> Bool = { $0.slices?.contains(slice) ?? false }
        var copy = self
        copy.results = results.filter(inSlice)
        copy.runs = runs?.map { record in
            var kept = record
            kept.results = record.results.filter(inSlice)
            return kept
        }
        return copy
    }

    static func load(_ url: URL) throws -> EvalRunFile {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw ArgumentError("cannot read \(url.path): \(error.localizedDescription)")
        }
        do {
            return try JSONDecoder().decode(EvalRunFile.self, from: data)
        } catch {
            throw ArgumentError("\(url.lastPathComponent) is not an eval run file: \(error.localizedDescription)")
        }
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self) + Data("\n".utf8)
    }

    /// A new file name such as `20261120-153012-37b7dcf-dirty-k0.json` that does not exist yet.
    static func newURL(in directory: URL, sha: String?, dirty: Bool?, label: String?, now: Date = Date()) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        var parts = [formatter.string(from: now), sha.map { String($0.prefix(7)) } ?? "nogit"]
        if dirty == true { parts.append("dirty") }
        if let label, !label.isEmpty { parts.append(label.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "-" }.map(String.init).joined()) }
        let base = parts.joined(separator: "-")
        var url = directory.appending(path: base + ".json")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = directory.appending(path: "\(base)-\(n).json")
            n += 1
        }
        return url
    }

    /// The trace path that goes with a run file.
    static func traceURL(for runURL: URL) -> URL {
        runURL.deletingPathExtension().appendingPathExtension("trace.jsonl")
    }
}

/// The execution grading a run file still waits for (`EvalRunFile.gradingPending`).
struct PendingGrading: Codable, Sendable, Hashable {
    var grader: GraderChoice
    /// Whether the run asked for the VM tier (`--vm`).
    var vm: Bool

    /// The flags that finish it, such as "--grader both --vm".
    var flags: String { "--grader \(grader.rawValue)" + (vm ? " --vm" : "") }

    /// The command that finishes the grading of the run file at `path`.
    func regradeCommand(_ path: String) -> String { "windfall eval --regrade \(path) \(flags)" }
}

/// Writes attempt records as JSON lines.
enum TraceWriter {
    static func data(_ records: [AttemptRecord]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var out = Data()
        for record in records {
            out += try encoder.encode(record)
            out += Data("\n".utf8)
        }
        return out
    }
}
