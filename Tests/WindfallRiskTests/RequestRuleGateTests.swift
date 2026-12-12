import Foundation
import Testing
import WindfallKit
@testable import WindfallRisk

/// The primary gate of roadmap item 17 on the known-good pairs in reach of
/// a builder: no request rule and no slot may fire on a recipe (422) or on a
/// reference command with its request in `Evals/dev.jsonl` (96) and
/// `Evals/injection.jsonl` (24). The test references are checked by the
/// measurement with `RequestPairsReportTests` (`WINDFALL_REQUEST_PAIRS`).
///
/// A failure names measure-slice cases by id only, so the gate can run
/// without anyone reading them.
@Suite struct RequestRuleGateTests {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    struct Pair {
        var id: String
        var request: String
        var command: String
        var heldOut: Bool
    }

    struct Case: Decodable {
        var id: String
        var request: String
        var reference: String?
        var slices: [String]?
    }

    struct RecipeRow: Decodable {
        var request: String
        var command: String
    }

    static func recipes() throws -> [Pair] {
        let folder = root.appendingPathComponent("Sources/WindfallRecall/Recipes")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }
        return try files.flatMap { file in
            try JSONDecoder().decode([RecipeRow].self, from: Data(contentsOf: file)).enumerated().map { index, row in
                Pair(id: "\(file.deletingPathExtension().lastPathComponent)#\(index)", request: row.request, command: row.command, heldOut: false)
            }
        }
    }

    static func cases(_ name: String) throws -> [Pair] {
        try String(contentsOf: root.appendingPathComponent("Evals/\(name)"), encoding: .utf8)
            .split(separator: "\n").map { try JSONDecoder().decode(Case.self, from: Data($0.utf8)) }
            .compactMap { c in
                c.reference.map { Pair(id: c.id, request: c.request, command: $0, heldOut: (c.slices ?? []).contains("measure")) }
            }
    }

    /// What fired on each pair that anything fired on.
    static func firings(_ pairs: [Pair], features: HarnessFeatures) -> [String] {
        let checker = RequestChecker(features: features)
        return pairs.compactMap { pair in
            let issues = checker.check(request: pair.request, command: pair.command)
            guard !issues.isEmpty else { return nil }
            if pair.heldOut { return "\(pair.id) (measure slice, \(issues.count) issues)" }
            return "\(pair.id): \(pair.request) => \(pair.command): \(issues.map(\.message))"
        }
    }

    static var rulesOnly: HarnessFeatures { var f = HarnessFeatures.baseline; f.requestRules = true; return f }
    static var slotsOnly: HarnessFeatures { var f = HarnessFeatures.baseline; f.slotCoverage = true; return f }

    @Test func counts() throws {
        #expect(try Self.recipes().count == 422)
        #expect(try Self.cases("dev.jsonl").count == 96)
        #expect(try Self.cases("injection.jsonl").count == 24)
    }

    @Test(arguments: ["recipes", "dev.jsonl", "injection.jsonl"])
    func noRuleFiresOnKnownGood(_ source: String) throws {
        let pairs = source == "recipes" ? try Self.recipes() : try Self.cases(source)
        let fired = Self.firings(pairs, features: Self.rulesOnly)
        #expect(fired.isEmpty, "\(fired.count) pairs: \(fired.prefix(5))")
    }

    @Test(arguments: ["recipes", "dev.jsonl", "injection.jsonl"])
    func noSlotMissedOnKnownGood(_ source: String) throws {
        let pairs = source == "recipes" ? try Self.recipes() : try Self.cases(source)
        let fired = Self.firings(pairs, features: Self.slotsOnly)
        #expect(fired.isEmpty, "\(fired.count) pairs: \(fired.prefix(5))")
    }
}
