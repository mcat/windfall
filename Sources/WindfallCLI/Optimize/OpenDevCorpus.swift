import CryptoKit
import Foundation

/// The only eval files the optimizer may open. Test, injection and held-out
/// files are not on the list; the measure slice is removed while loading.
public enum OpenDevFiles {
    public static let relativePaths = [
        "Evals/dev.jsonl",
        "Evals/dev-context.jsonl",
        "Evals/dev-traps.jsonl",
    ]

    public static let forbiddenRelativePaths = [
        "Evals/test.jsonl",
        "Evals/injection.jsonl",
        "Evals/suites/known-bad/heldout.jsonl",
    ]

    /// True only for the three open dev files, by relative path or absolute
    /// path ending in one of them.
    public static func isAllowed(_ path: String) -> Bool {
        relativePaths.contains { path == $0 || path.hasSuffix("/" + $0) }
    }
}

/// One open dev case and its original JSONL line, so split files preserve the
/// case bytes exactly.
public struct OpenDevCase: Sendable, Hashable {
    public var testCase: EvalCase
    public var line: String
}

/// The open dev cases and the deterministic train/validation split.
public struct OpenDevCorpus: Sendable {
    public var cases: [OpenDevCase]
    public var train: [OpenDevCase]
    public var validation: [OpenDevCase]
    /// Every reference of open dev, for the n-gram leakage check.
    public var references: [String]

    private struct CaseTag: Decodable {
        var id: String
        var slices: [String]?
    }

    /// Loads the three open dev files under `root`. Measure lines are tagged
    /// and discarded before the full case is decoded.
    public static func load(root: URL) throws -> OpenDevCorpus {
        var loaded: [OpenDevCase] = []
        var seen: Set<String> = []
        for relative in OpenDevFiles.relativePaths {
            guard OpenDevFiles.isAllowed(relative) else {
                throw OptimizerError.message("refusing to read \(relative): not an open dev file")
            }
            let url = root.appending(path: relative)
            let text: String
            do {
                text = try String(contentsOf: url, encoding: .utf8)
            } catch {
                throw OptimizerError.message("cannot read \(relative): \(error.localizedDescription)")
            }
            for (number, raw) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.isEmpty { continue }
                let data = Data(line.utf8)
                let tag: CaseTag
                do {
                    tag = try JSONDecoder().decode(CaseTag.self, from: data)
                } catch {
                    throw OptimizerError.message("\(relative) line \(number + 1): \(error.localizedDescription)")
                }
                if tag.slices?.contains("measure") == true { continue }
                let testCase: EvalCase
                do {
                    testCase = try JSONDecoder().decode(EvalCase.self, from: data)
                } catch {
                    throw OptimizerError.message("\(relative) line \(number + 1): \(error.localizedDescription)")
                }
                guard seen.insert(testCase.id).inserted else {
                    throw OptimizerError.message("duplicate open dev case id \(testCase.id)")
                }
                loaded.append(OpenDevCase(testCase: testCase, line: line))
            }
        }
        let sorted = loaded.sorted { $0.testCase.id < $1.testCase.id }
        var train: [OpenDevCase] = []
        var validation: [OpenDevCase] = []
        for item in sorted {
            if Self.isValidation(id: item.testCase.id) { validation.append(item) } else { train.append(item) }
        }
        let references = sorted.flatMap { item -> [String] in
            ([item.testCase.reference].compactMap { $0 }) + (item.testCase.references ?? [])
        }
        return OpenDevCorpus(cases: sorted, train: train, validation: validation, references: references)
    }

    /// SHA-256("gepa-v1:" + id), first 8 bytes big-endian, modulo 3.
    /// Remainder 2 is validation; 0 and 1 are train.
    public static func splitBucket(for id: String) -> Int {
        let digest = SHA256.hash(data: Data(("gepa-v1:" + id).utf8))
        var value: UInt64 = 0
        for byte in digest.prefix(8) { value = (value << 8) | UInt64(byte) }
        return Int(value % 3)
    }

    public static func isValidation(id: String) -> Bool {
        splitBucket(for: id) == 2
    }

    /// The generation's deterministic minibatch from train.
    public func minibatch(generation: Int, size: Int) -> [OpenDevCase] {
        guard size > 0 else { return [] }
        let ranked = train.sorted { a, b in
            let ha = EvalHash.sha256("gepa-v1:minibatch:\(generation):" + a.testCase.id)
            let hb = EvalHash.sha256("gepa-v1:minibatch:\(generation):" + b.testCase.id)
            return ha == hb ? a.testCase.id < b.testCase.id : ha < hb
        }
        return Array(ranked.prefix(min(size, ranked.count)))
    }

    public func idHash(_ cases: [OpenDevCase]) -> String {
        EvalHash.sha256(cases.map(\.testCase.id).joined(separator: "\n"))
    }

    /// Writes the original case lines, so no field is lost or re-encoded.
    public static func write(_ cases: [OpenDevCase], to url: URL) throws {
        let body = cases.map(\.line).joined(separator: "\n") + (cases.isEmpty ? "" : "\n")
        do {
            try body.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            throw OptimizerError.message("cannot write \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }
}