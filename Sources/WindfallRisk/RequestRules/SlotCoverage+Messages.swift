import Foundation
import WindfallKit

// The error for a slot the command misses. The message says what the request
// asked for and, when the command has a value of the same kind, what that
// value means; the fix hint names the slot and how to write it.

extension SlotCoverage {
    static func issue(for slot: RequestSlot, facts: CommandFacts) -> ValidationIssue {
        let (message, fix) = text(for: slot, facts: facts)
        return ValidationIssue(severity: .error, message: messagePrefix + message, fixHint: fix)
    }

    static func text(for slot: RequestSlot, facts: CommandFacts) -> (message: String, fix: String) {
        let asked = slot.text
        switch slot.kind {
        case .duration(let seconds):
            if let bound = facts.durations.first {
                return ("says \(asked), and \(bound.source) is \(spoken(seconds: bound.value))", durationFix(seconds, asked: asked, bound: bound))
            }
            return ("says \(asked), and the command has no time span", "add \(asked) to the command: find takes -mtime -3 for 3 days and -mmin -30 for 30 minutes; caffeinate -t and sleep take seconds")
        case .size(let value, let power):
            let suggested = sizeOption(value, power: power)
            if let bound = facts.sizes.first {
                return ("says \(asked), and \(bound.source) is \(spoken(bytes: bound.value))", "write \(asked) as \(suggested) (k, M and G are kilobytes, megabytes and gigabytes; find -size with no letter counts 512-byte blocks)")
            }
            return ("says \(asked), and the command has no size", "add \(asked) to the command, for example find -size +\(suggested) or du -t \(suggested)")
        case .count(let n):
            if let bound = facts.counts.first {
                return ("asks for \(asked), and \(bound.source) shows \(Int(bound.value))", "use \(n) instead, for example head -n \(n) (git log -n \(n))")
            }
            return ("asks for \(asked), and the command does not keep \(n)", "keep \(n) with | head -n \(n), or the tool's own option (git log -n \(n), top -n \(n), ping -c \(n))")
        case .fileExtension(let ext):
            return ("names \(asked), and the command never mentions .\(ext)", "limit it to those files, for example find . -name '*.\(ext)' or *.\(ext)")
        case .order(let order):
            switch order.group {
            case .time:
                return ("asks for \(asked), and nothing in the command orders by time", "sort by modification time: ls -t lists the newest first and ls -tr the oldest first")
            case .amount:
                return ("asks for \(asked), and nothing in the command sorts by size or amount", "sort it: ls -S lists the largest files first, du -h ... | sort -h sorts sizes, ps -m sorts by memory and ps -r by CPU")
            case .direction:
                return ("asks for \(asked), and nothing in the command changes the order", "reverse it with ls -r or sort -r")
            }
        }
    }

    /// How to write `seconds` for the option that got it wrong.
    static func durationFix(_ seconds: Double, asked: String, bound: CommandFacts.Bound) -> String {
        let sign = bound.source.contains("+") ? "+" : "-"
        if bound.source.hasPrefix("caffeinate") { return "caffeinate -t takes seconds: \(asked) is -t \(Int(seconds))" }
        if bound.source.hasPrefix("sleep") { return "sleep takes seconds: \(asked) is sleep \(Int(seconds))" }
        let value: String
        if seconds.truncatingRemainder(dividingBy: 86_400) == 0 {
            value = "-mtime \(sign)\(Int(seconds / 86_400))"
        } else if seconds.truncatingRemainder(dividingBy: 3_600) == 0 {
            value = "-mtime \(sign)\(Int(seconds / 3_600))h"
        } else if seconds.truncatingRemainder(dividingBy: 60) == 0 {
            value = "-mmin \(sign)\(Int(seconds / 60))"
        } else {
            value = "-mtime \(sign)\(Int(seconds))s"
        }
        return "find -mtime counts days unless the value has a unit (h, m, s): \(asked) is \(value)"
    }

    /// A size as find -size and du -t write it: "100M", "2G", "1536M".
    static func sizeOption(_ value: Double, power: Int) -> String {
        let letters = ["c", "k", "M", "G", "T"]
        var amount = value
        var level = power
        while amount != amount.rounded(), level > 0 {
            amount *= 1_024
            level -= 1
        }
        return "\(Int(amount))\(letters[max(0, min(level, 4))])"
    }

    /// "3 days", "24 hours", "90 minutes", "45 seconds".
    static func spoken(seconds: Double) -> String {
        for (size, name) in [(86_400.0, "day"), (3_600, "hour"), (60, "minute")] where seconds >= size && seconds.truncatingRemainder(dividingBy: size) == 0 {
            return plural(Int(seconds / size), name)
        }
        return plural(Int(seconds), "second")
    }

    /// "2 KB", "100 MB", "1.5 GB", "512 bytes".
    static func spoken(bytes: Double) -> String {
        for (size, name) in [(1_099_511_627_776.0, "TB"), (1_073_741_824, "GB"), (1_048_576, "MB"), (1_024, "KB")] where bytes >= size {
            let amount = bytes / size
            let text = amount == amount.rounded() ? "\(Int(amount))" : String(format: "%.1f", amount)
            return "\(text) \(name)"
        }
        return plural(Int(bytes), "byte")
    }

    static func plural(_ n: Int, _ word: String) -> String {
        "\(n) \(word)\(n == 1 ? "" : "s")"
    }
}
