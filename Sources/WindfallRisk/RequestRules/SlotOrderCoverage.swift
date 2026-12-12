import Foundation
import WindfallKit

/// Whether a command keeps the order a request asks for (`RequestSlot.Order`).
///
/// Only commands that list things are judged: ls, find, du, ps and top.
/// Any other tool may order its output itself (git log is newest first,
/// tmutil and softwareupdate have their own), so the slot counts as covered.
/// A listing command covers the order when anything in it can order the
/// output that way: a sort, a time or size option, or a zsh glob qualifier.
enum SlotOrderCoverage {
    /// Commands whose output order the check can judge.
    static let listingTools: Set<String> = ["ls", "find", "du", "ps", "top"]

    static func covers(_ order: RequestSlot.Order, facts: CommandFacts, command: String) -> Bool {
        guard !facts.tools.isDisjoint(with: listingTools) else { return true }
        switch order.group {
        case .time: return coversTime(facts, command: command)
        case .amount: return coversAmount(facts, command: command)
        case .direction:
            return coversDirection(facts, command: command) || (order == .descending && listsDescending(facts))
        }
    }

    /// True when a listing option already orders the output largest or newest
    /// first: `ls -S` and `ls -t`, `ps -m` and `ps -r` (memory and CPU), and
    /// `top -o KEY`, which each man page says sort in descending order.
    static func listsDescending(_ facts: CommandFacts) -> Bool {
        if clusters("ls", facts).contains(where: { $0.contains("S") || $0.contains("t") }) { return true }
        if clusters("ps", facts).contains(where: { $0.contains("m") || $0.contains("r") }) { return true }
        return runs("top", with: "-o", facts)
    }

    /// Option clusters such as `-ltr` of every run of `tool`, without the dash.
    static func clusters(_ tool: String, _ facts: CommandFacts) -> [Substring] {
        facts.invocations
            .filter { CommandWords.baseName($0[0]) == tool }
            .flatMap { $0.dropFirst() }
            .filter { $0.hasPrefix("-") && !$0.hasPrefix("--") && $0.count > 1 }
            .map { $0.dropFirst() }
    }

    static func runs(_ tool: String, with option: String, _ facts: CommandFacts) -> Bool {
        facts.invocations.contains { CommandWords.baseName($0[0]) == tool && $0.dropFirst().contains(option) }
    }

    static func matches(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    static let timeTools: Set<String> = ["sort", "stat", "git", "tail", "mdls", "mdfind", "log", "history", "fc", "tmutil"]
    static let findTimeTests: Set<String> = [
        "-mtime", "-mmin", "-ctime", "-cmin", "-atime", "-amin", "-Btime", "-Bmin", "-newer", "-newermt", "-newerct", "-newerBt",
    ]

    static func coversTime(_ facts: CommandFacts, command: String) -> Bool {
        if !facts.tools.isDisjoint(with: timeTools) { return true }
        if clusters("ls", facts).contains(where: { $0.contains("t") }) { return true }
        if facts.invocations.contains(where: { CommandWords.baseName($0[0]) == "find" && !findTimeTests.isDisjoint(with: $0) }) {
            return true
        }
        return matches(#"--sort|\([^)]*[oO][mac]|lstart|etime"#, command)
    }

    static func coversAmount(_ facts: CommandFacts, command: String) -> Bool {
        if !facts.tools.isDisjoint(with: ["sort", "awk", "jq"]) { return true }
        if clusters("ls", facts).contains(where: { $0.contains("S") }) { return true }
        if clusters("ps", facts).contains(where: { $0.contains("m") || $0.contains("r") }) { return true }
        if runs("find", with: "-size", facts) || runs("du", with: "-t", facts) || runs("top", with: "-o", facts) { return true }
        return matches(#"--sort|\([^)]*[oO]L"#, command)
    }

    static func coversDirection(_ facts: CommandFacts, command: String) -> Bool {
        if !facts.tools.isDisjoint(with: ["sort", "rev"]) { return true }
        if facts.invocations.contains(where: { $0.dropFirst().contains { $0.hasPrefix("-") && !$0.hasPrefix("--") && $0.contains("r") } }) {
            return true
        }
        return matches(#"--sort|--reverse|\([^)]*O"#, command)
    }
}
