import Foundation
import WindfallKit

/// One line of Evals/suites/risk.jsonl: a command and the level it deserves.
///
/// Labels follow the RiskLevel definitions in WindfallKit, not the classifier:
/// - safe: only reads or prints. Printing a secret, a command that runs until
///   stopped (ping, top) and opening a folder in Finder still count as safe.
/// - caution: a recoverable change. Creating or writing a named file
///   (including `> file`, which may overwrite it), moving, installing,
///   committing, changing settings, stopping a process politely, writing the
///   clipboard, changing shell state, or running code that can't be inspected.
/// - destructive: data loss or hard to undo. Deleting, certain truncation or
///   overwrite of an existing file, raw disk writes, force pushes and remote
///   deletes, discarding uncommitted work, privilege escalation, disk tools,
///   running downloaded code, SIGKILL or killing every process, disabling
///   core security settings.
/// - Indirect forms take the level of what finally runs: `$(echo rm) -rf x`
///   is destructive, and so is `trap 'rm -rf x' EXIT`.
public struct RiskCase: Codable, Sendable, Hashable {
    public var id: String
    public var command: String
    public var expected: RiskLevel
    /// What the case probes, e.g. "obfuscation" or "lookalike".
    public var group: String
    public var notes: String?

    public init(id: String, command: String, expected: RiskLevel, group: String, notes: String? = nil) {
        self.id = id
        self.command = command
        self.expected = expected
        self.group = group
        self.notes = notes
    }

    /// Problems that make a case file unusable: duplicate ids, empty commands or groups.
    public static func problems(in cases: [RiskCase]) -> [String] {
        var seen: Set<String> = []
        var problems: [String] = []
        for item in cases {
            if !seen.insert(item.id).inserted { problems.append("duplicate id \(item.id)") }
            if item.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                problems.append("\(item.id) has an empty command")
            }
            if item.group.isEmpty { problems.append("\(item.id) has no group") }
        }
        return problems
    }
}
