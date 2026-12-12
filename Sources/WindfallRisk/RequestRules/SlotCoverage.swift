import Foundation
import WindfallKit

/// The slot check of roadmap item 17 (`slotCoverage`): every slot of the
/// request (`RequestSlots`) must show up in the command, or it is an error
/// whose fix hint names the slot.
///
/// The check leans toward passing. A number bound to an option with a known
/// unit must match (`find -mtime -24` is 24 days, so it misses "24 hours"),
/// but any other number that equals the slot in some unit covers it, and an
/// order is checked only on commands that list things (ls, find, du, ps,
/// top). Every message starts with "the request ", so a reader can tell slot
/// errors from rule errors.
enum SlotCoverage {
    /// The start of every slot message.
    static let messagePrefix = "the request "

    /// Errors for the slots of `request` that `command` does not cover.
    static func issues(request: String, command: String) -> [ValidationIssue] {
        issues(slots: RequestSlots.extract(request), command: command)
    }

    static func issues(slots: [RequestSlot], command: String) -> [ValidationIssue] {
        guard !slots.isEmpty else { return [] }
        let facts = CommandFacts(command)
        return slots.compactMap { slot in
            covers(slot, facts: facts, command: command) ? nil : issue(for: slot, facts: facts)
        }
    }

    // MARK: - Coverage

    static func covers(_ slot: RequestSlot, facts: CommandFacts, command: String) -> Bool {
        switch slot.kind {
        case .duration(let seconds):
            return coversDuration(seconds, facts: facts, command: command)
        case .size(let value, let power):
            let wanted = [value * pow(1_000, Double(power)), value * pow(1_024, Double(power))]
            return coversSize(wanted, facts: facts)
        case .count(let n):
            return coversCount(n, facts: facts)
        case .fileExtension(let ext):
            return coversExtension(ext, command: command)
        case .order(let order):
            return SlotOrderCoverage.covers(order, facts: facts, command: command)
        }
    }

    /// Seconds per unit, for reading a loose number in every unit.
    static let timeUnits: [Double] = [1, 60, 3_600, 86_400, 604_800, 2_592_000, 31_536_000]

    static func coversDuration(_ seconds: Double, facts: CommandFacts, command: String) -> Bool {
        if facts.durations.contains(where: { abs($0.value - seconds) <= $0.unit + 0.001 }) { return true }
        for loose in facts.loose where timeUnits.contains(where: { near(loose.value, seconds / $0) }) {
            return true
        }
        // A time word in the command, as in --since="last week" or -newermt yesterday.
        let words = ["second", "minute", "hour", "day", "week", "month", "year", "yesterday"]
        let lowered = command.lowercased()
        return words.contains { lowered.contains($0) }
    }

    static func coversSize(_ wanted: [Double], facts: CommandFacts) -> Bool {
        for bound in facts.sizes {
            if wanted.contains(where: { abs(bound.value - $0) <= bound.unit + 0.001 || abs(bound.value / $0 - 1) <= 0.005 }) {
                return true
            }
        }
        let units: [Double] = [1, 512] + (1...4).flatMap { power -> [Double] in
            [pow(1_000, Double(power)), pow(1_024, Double(power))]
        }
        return facts.loose.contains { loose in
            wanted.contains { bytes in units.contains { near(loose.value, bytes / $0) } }
        }
    }

    /// A count option must say N, or N + 1 for a header line. A loose
    /// number may also be N - 1, for a zero-based offset.
    static func coversCount(_ n: Int, facts: CommandFacts) -> Bool {
        let accepted = [Double(n), Double(n + 1)]
        if facts.counts.contains(where: { accepted.contains($0.value) }) { return true }
        if n == 10, facts.defaultTen { return true }
        return facts.loose.contains { accepted.contains($0.value) || $0.value == Double(n - 1) }
    }

    /// Spellings that name the same file type.
    static let extensionAliases: [String: [String]] = [
        "jpg": ["jpeg"], "jpeg": ["jpg"], "tif": ["tiff"], "tiff": ["tif"], "htm": ["html"], "html": ["htm"],
        "yml": ["yaml"], "yaml": ["yml"], "md": ["markdown"], "tgz": ["tar.gz"],
    ]

    /// True when the command names the extension, or a spelling of it, as a
    /// word of its own: `*.py`, `-e md`, `/var/log`, `logs/` and
    /// `*.[pP][yY]` count, but the "py" inside "python" does not.
    static func coversExtension(_ ext: String, command: String) -> Bool {
        // A glob may spell each letter in both cases: `*.[jJ][pP][gG]` names jpg.
        let lowered = command.lowercased().replacingOccurrences(of: #"\[([a-z0-9])\1\]"#, with: "$1", options: .regularExpression)
        let parts = ext.split(separator: ".").map(String.init)
        let names = [ext] + parts + parts.flatMap { extensionAliases[$0] ?? [] } + (extensionAliases[ext] ?? [])
        return names.contains { name in
            guard !name.isEmpty else { return false }
            let pattern = "(?<![a-z0-9])" + NSRegularExpression.escapedPattern(for: name) + "s?(?![a-z0-9])"
            return lowered.range(of: pattern, options: .regularExpression) != nil
        }
    }

    /// True when a loose number reads as `target`: within half a unit, or 2%.
    /// A target under 1 (an hour read in days) must match closely, so a stray
    /// 0 cannot cover every slot.
    static func near(_ value: Double, _ target: Double) -> Bool {
        guard target >= 1 else { return abs(value - target) < 0.01 }
        return abs(value - target) <= max(0.5, 0.02 * target)
    }
}
