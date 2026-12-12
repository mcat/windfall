import Foundation
import WindfallKit
@testable import WindfallSuites

/// Paths into this checkout, for the tests that read the real suite files.
enum Repo {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // WindfallSuitesTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent()

    static var paths: SuitePaths { SuitePaths(root: root) }

    static func url(_ path: String) -> URL { root.appendingPathComponent(path) }

    /// True when `path` exists. Real-file tests skip without it, because the
    /// dataset files may still be being written.
    static func has(_ path: String) -> Bool { FileManager.default.fileExists(atPath: url(path).path) }
}

/// A classifier that returns fixed levels, so suite logic is tested without the real rules.
struct FixedClassifier: RiskClassifying {
    var levels: [String: RiskLevel]

    func assess(_ command: String) -> RiskAssessment {
        RiskAssessment(level: levels[command] ?? .caution, reasons: ["fixed"])
    }
}

/// A validator that returns fixed issues per command.
struct FixedValidator: CommandValidating {
    var issues: [String: [ValidationIssue]]

    func validate(_ command: String) async -> [ValidationIssue] { issues[command] ?? [] }
}

/// A fresh temporary folder, removed by the caller.
func makeTemporaryFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("windfall-suites-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// A run header for fixtures.
let fixtureRun = RunInfo(suite: "test", inputs: [], date: Date(timeIntervalSince1970: 0))

func recipe(_ category: String, _ request: String, _ command: String) -> LibraryRecipe {
    LibraryRecipe(id: "", category: category, recipe: Recipe(request: request, command: command, tags: [], risk: .safe))
}
