import Foundation
import WindfallKit

/// Flags for `windfall suite <name>`. Each suite accepts only the flags it uses.
public struct SuiteOptions: Sendable, Equatable {
    /// Print the full report as JSON instead of the summary.
    public var json = false
    /// List every row in the summary, not just the worst few.
    public var verbose = false
    /// Also write the JSON report to this path.
    public var out: String?
    /// Folder that relative paths start from.
    public var root: String?
    /// The suite's main data file.
    public var file: String?
    /// The suite's known-failures list.
    public var knownFailures: String?
    /// Recipe folder to measure.
    public var recipes: String?
    /// Eval files read by lint and contamination.
    public var dev: String?
    public var test: String?
    /// Contamination: Jaccard at or above this counts as a near copy.
    public var threshold: Double?
    /// Retrieval: how many examples count as retrieved (the agent uses 4).
    public var k: Int?
    /// Retrieval: optional floors that turn recall into a gate.
    public var minRecall1: Double?
    public var minRecallK: Double?
    /// Lint: skip the PATH lookup, so results do not depend on installed tools.
    public var pathCheck = true
    /// Lint: count "not installed" errors in the gate.
    public var strictPath = false
    /// Lint: check recipe commands only, without the eval references.
    public var recipesOnly = false
    /// Retrieval: harness switches to turn on, from `--features a,b` (roadmap item 13's
    /// `splitSynonymGroups` and `fileFolderRanking` change retrieval). All off by default.
    /// Lint reads `flagTable`; retrieval and contamination read `tldrLibrary` (roadmap item 18).
    public var features = HarnessFeatures.baseline
    /// tldr: the converter's candidates file to filter, instead of checking the stored import.
    public var candidates: String?
    /// tldr: the folder to write the filtered import to.
    public var write: String?

    public init() {}
}

/// Parses suite flags.
public enum SuiteArgumentParser {
    /// Every flag, with whether it takes a value.
    static let valueFlags: Set<String> = [
        "--out", "--root", "--file", "--known-failures", "--recipes", "--dev", "--test", "--threshold", "--k",
        "--min-recall1", "--min-recall-k", "--features", "--candidates", "--write",
    ]
    static let switchFlags: Set<String> = ["--json", "--verbose", "-v", "--no-path-check", "--strict-path", "--recipes-only"]

    /// Parses `arguments` (everything after the suite name), allowing only `allowed`.
    public static func parse(_ arguments: [String], allowed: Set<String>) throws -> SuiteOptions {
        var options = SuiteOptions()
        var index = 0
        while index < arguments.count {
            var flag = arguments[index]
            var inlineValue: String?
            if flag.hasPrefix("--"), let eq = flag.firstIndex(of: "=") {
                inlineValue = String(flag[flag.index(after: eq)...])
                flag = String(flag[..<eq])
            }
            index += 1
            let canonical = flag == "-v" ? "--verbose" : flag
            guard allowed.contains(canonical) else {
                if valueFlags.contains(canonical) || switchFlags.contains(canonical) {
                    throw SuiteError("this suite does not take \(flag)")
                }
                throw SuiteError("unknown flag \(flag)")
            }
            if switchFlags.contains(flag) {
                guard inlineValue == nil else { throw SuiteError("\(flag) takes no value") }
                switch canonical {
                case "--json": options.json = true
                case "--verbose": options.verbose = true
                case "--no-path-check": options.pathCheck = false
                case "--strict-path": options.strictPath = true
                case "--recipes-only": options.recipesOnly = true
                default: break
                }
                continue
            }
            let value: String
            if let inlineValue {
                value = inlineValue
            } else {
                guard index < arguments.count else { throw SuiteError("\(flag) needs a value") }
                value = arguments[index]
                index += 1
            }
            switch canonical {
            case "--out": options.out = value
            case "--root": options.root = value
            case "--file": options.file = value
            case "--known-failures": options.knownFailures = value
            case "--recipes": options.recipes = value
            case "--dev": options.dev = value
            case "--test": options.test = value
            case "--threshold": options.threshold = try ratio(value, flag)
            case "--min-recall1": options.minRecall1 = try ratio(value, flag)
            case "--min-recall-k": options.minRecallK = try ratio(value, flag)
            case "--k":
                guard let k = Int(value), k > 0 else { throw SuiteError("--k needs a positive whole number") }
                options.k = k
            case "--features": options.features = try features(value)
            case "--candidates": options.candidates = value
            case "--write": options.write = value
            default: break
            }
        }
        return options
    }

    /// Switches named in a comma-separated list, each one of `HarnessFeatures.fieldNames`.
    static func features(_ value: String) throws -> HarnessFeatures {
        let names = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let unknown = names.first(where: { !HarnessFeatures.fieldNames.contains($0) }) {
            throw SuiteError("unknown feature \(unknown); known: " + HarnessFeatures.fieldNames.joined(separator: ", "))
        }
        let json = "{" + names.map { "\"\($0)\": true" }.joined(separator: ", ") + "}"
        return try JSONDecoder().decode(HarnessFeatures.self, from: Data(json.utf8))
    }

    /// A number from 0 to 1.
    private static func ratio(_ value: String, _ flag: String) throws -> Double {
        guard let number = Double(value), number >= 0, number <= 1 else {
            throw SuiteError("\(flag) needs a number from 0 to 1")
        }
        return number
    }
}
