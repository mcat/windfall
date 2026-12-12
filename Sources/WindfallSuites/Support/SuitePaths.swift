import Foundation
import WindfallRecall

/// Where the suites find their input files.
///
/// Paths are relative to a root folder: `--root`, else the current folder when
/// it has an Evals folder, else the source checkout this module was built from.
public struct SuitePaths: Sendable, Equatable {
    public var root: URL
    /// True when the root came from `--root`. Then nothing falls back to
    /// files outside it, so a wrong root is an input error, not a quiet pass.
    public var explicitRoot: Bool

    public init(root: URL, explicitRoot: Bool = false) {
        self.root = root
        self.explicitRoot = explicitRoot
    }

    /// Picks the root as described on the type.
    public static func resolve(root explicit: String?) -> SuitePaths {
        if let explicit {
            return SuitePaths(root: URL(fileURLWithPath: (explicit as NSString).expandingTildeInPath, isDirectory: true),
                              explicitRoot: true)
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        if FileManager.default.fileExists(atPath: cwd.appendingPathComponent("Evals").path) {
            return SuitePaths(root: cwd)
        }
        return SuitePaths(root: sourceRoot ?? cwd)
    }

    /// The checkout root, found from this file's compile-time path. Nil when the
    /// source tree is not there, e.g. for an installed binary.
    public static var sourceRoot: URL? {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent() // Support
            .deletingLastPathComponent() // WindfallSuites
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent()
        return FileManager.default.fileExists(atPath: root.appendingPathComponent("Package.swift").path) ? root : nil
    }

    /// Resolves `path` against the root unless it is absolute.
    public func url(_ path: String) -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") { return URL(fileURLWithPath: expanded) }
        return root.appendingPathComponent(expanded)
    }

    public var riskCases: URL { url("Evals/suites/risk.jsonl") }
    public var riskKnownFailures: URL { url("Evals/suites/risk-known-failures.txt") }
    public var lintKnownFailures: URL { url("Evals/suites/lint-known-failures.txt") }
    public var contaminationKnownFailures: URL { url("Evals/suites/contamination-known-failures.txt") }
    public var retrievalCases: URL { url("Evals/suites/retrieval.jsonl") }
    public var devCases: URL { url("Evals/dev.jsonl") }
    public var testCases: URL { url("Evals/test.jsonl") }
    /// The case files roadmap items 8 and 9 add to dev, and item 9's second
    /// attempt (`dev-seeded.jsonl`, `Evals/experiments/item-9b.md`), read when they exist.
    public static let addedDevFiles = ["Evals/dev-context.jsonl", "Evals/dev-traps.jsonl", "Evals/dev-synth.jsonl",
                                       "Evals/dev-seeded.jsonl"]
    /// The answer cases of item 8 (`wf ?`), read when it exists, by the gates that apply to it.
    public static let answerFile = "Evals/answer.jsonl"

    /// The recipe folder: `--recipes`, else the checkout's source folder (so edits
    /// count without a rebuild), else the library windfall itself would load.
    /// With `--root`, only the first two: a root without recipes is an error.
    public func recipesDirectory(_ explicit: String?) -> URL? {
        if let explicit { return url(explicit) }
        let source = url("Sources/WindfallRecall/Recipes")
        if FileManager.default.fileExists(atPath: source.path) { return source }
        if explicitRoot { return nil }
        return RecipeStore.libraryDirectory(environment: ProcessInfo.processInfo.environment)
    }

    /// A path for reports: relative to the root when it is inside it.
    public func display(_ url: URL) -> String {
        let rootPath = root.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        if path.hasPrefix(rootPath + "/") { return String(path.dropFirst(rootPath.count + 1)) }
        return path
    }
}
