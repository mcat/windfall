import Foundation
import Testing
import WindfallKit
@testable import WindfallRisk

/// Opt-in: recall of the linter on a known-bad corpus file
/// (Evals/suites/known-bad/README.md), skipped unless `WINDFALL_KNOWN_BAD`
/// names the file. Builders point it only at development.jsonl; the held-out
/// half is for the measurement agent.
///
/// It writes counts per class to `WINDFALL_KNOWN_BAD_OUT` (or prints them):
/// entries; the flag table rule alone, without leaving out options another
/// rule already reported; the rule as the linter reports it; any linter error
/// with `flagTable` off; and any linter error with it on. With
/// `WINDFALL_KNOWN_BAD_DETAILS` it also writes one line per entry of class
/// `invalid-flag` with the id and whether each count caught it.
@Suite("Known-bad recall (opt-in)")
struct KnownBadRecallTests {
    static let environment = ProcessInfo.processInfo.environment

    struct Entry: Decodable {
        var id: String
        var command: String
        var `class`: String
    }

    @Test(.enabled(if: environment["WINDFALL_KNOWN_BAD"] != nil))
    func recallByClass() async throws {
        let path = try #require(Self.environment["WINDFALL_KNOWN_BAD"])
        let entries = try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n")
            .map { try JSONDecoder().decode(Entry.self, from: Data($0.utf8)) }
        let off = CommandLinter(syntaxTimeout: .seconds(15))
        var on = off
        on.features.flagTable = true
        var counts: [String: [Int]] = [:]
        var details: [String] = []
        for entry in entries {
            let offIssues = await off.validate(entry.command)
            let onIssues = await on.validate(entry.command)
            let alone = !Self.ruleAlone(entry.command, searchPath: on.searchPath).isEmpty
            let reported = onIssues.contains { $0.message.hasSuffix(FlagTableRule.messageSuffix) }
            let offError = offIssues.contains { $0.severity == .error }
            let onError = onIssues.contains { $0.severity == .error }
            let row = [1, alone ? 1 : 0, reported ? 1 : 0, offError ? 1 : 0, onError ? 1 : 0]
            counts[entry.class] = zip(counts[entry.class] ?? [0, 0, 0, 0, 0], row).map(+)
            if entry.class == "invalid-flag" {
                details.append("\(entry.id)\talone=\(alone)\treported=\(reported)\toff=\(offError)\ton=\(onError)")
            }
        }
        var lines = ["class\tentries\trule-alone\trule-reported\terror-off\terror-on"]
        for (name, row) in counts.sorted(by: { $0.key < $1.key }) {
            lines.append(([name] + row.map(String.init)).joined(separator: "\t"))
        }
        let text = lines.joined(separator: "\n") + "\n"
        if let out = Self.environment["WINDFALL_KNOWN_BAD_OUT"] {
            try text.write(toFile: out, atomically: true, encoding: .utf8)
        } else {
            print(text)
        }
        if let out = Self.environment["WINDFALL_KNOWN_BAD_DETAILS"] {
            try (details.joined(separator: "\n") + "\n").write(toFile: out, atomically: true, encoding: .utf8)
        }
    }

    /// The flag table rule's own issues on every command the linter checks,
    /// wrappers included, without leaving out options other rules named.
    static func ruleAlone(_ command: String, searchPath: [String]) -> [ValidationIssue] {
        var issues: [ValidationIssue] = []
        for script in ShellParser.parseDeep(command) {
            for pipeline in script.pipelines {
                for simple in pipeline.commands {
                    guard let words = CommandWords.effective(simple), !words.isEmpty else { continue }
                    if CommandUnwrapper.wrapperNames.contains(CommandWords.baseName(words[0])) {
                        issues += FlagTableRule.check(words, searchPath: searchPath)
                    }
                    for check in CommandLinter.commandsToCheck(words) where !check.viaXcrun {
                        issues += FlagTableRule.check(check.argv, searchPath: searchPath)
                    }
                }
            }
        }
        return issues
    }
}
