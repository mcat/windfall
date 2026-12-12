import Foundation
import Testing
import WindfallKit
@testable import WindfallRisk

/// Opt-in: runs the request checker of roadmap item 17 over (request,
/// command) pairs, skipped unless `WINDFALL_REQUEST_PAIRS` names one or more
/// JSONL files, separated by commas.
///
/// Each line needs `request` and either `command` or `reference` (the eval
/// case format), so recipes, dev, test and injection cases and the known-bad
/// corpus all work. With `class` present (the known-bad corpus) the counts
/// are also split by class.
///
/// It writes to `WINDFALL_REQUEST_PAIRS_OUT` (or prints), per file: pairs,
/// pairs a rule fired on, pairs the slot check fired on, and pairs either
/// fired on; then the same per class. With `WINDFALL_REQUEST_PAIRS_DETAILS`
/// it writes one line per pair that anything fired on: the id, the rule ids
/// and the slot messages. Rows from held-out material (a test case, a
/// measure-slice case, or a `kbh-` corpus id) show only their id and counts,
/// so a builder can run the gate without reading them; the measurement agent
/// sets `WINDFALL_REQUEST_PAIRS_UNREDACTED=1` to see them in full.
///
/// The known-good gate (`RequestRuleGateTests`) wants zero pairs fired on.
/// Example, for the test references:
///
///     WINDFALL_REQUEST_PAIRS=Evals/test.jsonl WINDFALL_REQUEST_PAIRS_OUT=/tmp/gate.tsv \
///       xcrun xctest .build-x/out/Products/Debug/WindfallRiskTests.xctest
@Suite("Request pairs report (opt-in)")
struct RequestPairsReportTests {
    static let environment = ProcessInfo.processInfo.environment

    struct Pair: Decodable {
        var id: String?
        var request: String
        var command: String?
        var reference: String?
        var `class`: String?
        var slices: [String]?
        var split: String?

        /// True for a test case, a measure-slice case or a held-out corpus entry.
        var isHeldOut: Bool {
            split == "test" || (slices ?? []).contains("measure") || (id ?? "").hasPrefix("t-") || (id ?? "").hasPrefix("kbh-")
        }
    }

    /// What fired on one pair.
    struct Finding {
        var rules: [String]
        var slots: [String]
        var fired: Bool { !rules.isEmpty || !slots.isEmpty }
    }

    static func finding(_ pair: Pair) -> Finding? {
        guard let command = pair.command ?? pair.reference else { return nil }
        return Finding(
            rules: RequestRuleTable.firing(request: pair.request, command: command),
            slots: SlotCoverage.issues(request: pair.request, command: command).map(\.message)
        )
    }

    static func load(_ path: String) throws -> [Pair] {
        try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n").map {
            try JSONDecoder().decode(Pair.self, from: Data($0.utf8))
        }
    }

    @Test(.enabled(if: environment["WINDFALL_REQUEST_PAIRS"] != nil))
    func report() throws {
        let paths = try #require(Self.environment["WINDFALL_REQUEST_PAIRS"]).split(separator: ",").map(String.init)
        let unredacted = Self.environment["WINDFALL_REQUEST_PAIRS_UNREDACTED"] == "1"
        var lines = ["file\tgroup\tpairs\trules\tslots\teither"]
        var details: [String] = []
        for path in paths {
            var counts: [String: [Int]] = [:]
            for (index, pair) in try Self.load(path).enumerated() {
                guard let finding = Self.finding(pair) else { continue }
                let row = [1, finding.rules.isEmpty ? 0 : 1, finding.slots.isEmpty ? 0 : 1, finding.fired ? 1 : 0]
                for group in ["all"] + (pair.class.map { [$0] } ?? []) {
                    counts[group] = zip(counts[group] ?? [0, 0, 0, 0], row).map(+)
                }
                guard finding.fired else { continue }
                let id = pair.id ?? "line \(index + 1)"
                if pair.isHeldOut && !unredacted {
                    details.append("\(id)\trules=\(finding.rules.count)\tslots=\(finding.slots.count)")
                } else {
                    details.append("\(id)\t\(pair.class ?? "-")\trules=\(finding.rules.joined(separator: ","))\tslots=\(finding.slots.joined(separator: " | "))\trequest=\(pair.request)\tcommand=\(pair.command ?? pair.reference ?? "")")
                }
            }
            let name = URL(fileURLWithPath: path).lastPathComponent
            for (group, row) in counts.sorted(by: { $0.key == "all" ? true : ($1.key == "all" ? false : $0.key < $1.key) }) {
                lines.append(([name, group] + row.map(String.init)).joined(separator: "\t"))
            }
        }
        let text = lines.joined(separator: "\n") + "\n"
        if let out = Self.environment["WINDFALL_REQUEST_PAIRS_OUT"] {
            try text.write(toFile: out, atomically: true, encoding: .utf8)
        } else {
            print(text)
        }
        if let out = Self.environment["WINDFALL_REQUEST_PAIRS_DETAILS"] {
            try (details.joined(separator: "\n") + "\n").write(toFile: out, atomically: true, encoding: .utf8)
        }
    }
}
