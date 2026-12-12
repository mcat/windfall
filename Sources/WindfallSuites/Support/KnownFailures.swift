import Foundation

/// Ids that are allowed to fail a gate for now, each with a reason.
///
/// File format: one entry per line, the id first and the reason after it,
/// separated by whitespace. Lines starting with `#` and blank lines are
/// ignored. A gate fails only on ids that are not listed, so CI catches new
/// failures while known ones wait for a fix.
public struct KnownFailures: Sendable, Equatable {
    /// One listed id and why it may fail.
    public struct Entry: Sendable, Equatable, Codable {
        public var id: String
        public var reason: String

        public init(id: String, reason: String) {
            self.id = id
            self.reason = reason
        }
    }

    /// Entries in file order.
    public private(set) var entries: [Entry] = []
    /// Lines that could not be used, e.g. an id with no reason.
    public private(set) var warnings: [String] = []

    public init() {}

    public init(_ entries: [Entry]) {
        self.entries = entries
    }

    /// The listed ids.
    public var ids: Set<String> { Set(entries.map(\.id)) }

    /// The reason given for `id`, if listed.
    public func reason(for id: String) -> String? {
        entries.first(where: { $0.id == id })?.reason
    }

    /// Parses the file format described on the type.
    public static func parse(_ text: String, source: String = "known failures") -> KnownFailures {
        var result = KnownFailures()
        var seen: Set<String> = []
        for (number, raw) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
            let id = String(parts[0])
            let reason = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
            if reason.isEmpty {
                result.warnings.append("\(source) line \(number + 1): \(id) has no reason")
            }
            if !seen.insert(id).inserted {
                result.warnings.append("\(source) line \(number + 1): \(id) is listed twice")
                continue
            }
            result.entries.append(Entry(id: id, reason: reason))
        }
        return result
    }

    /// Loads a file. A missing default file gives an empty list, so a suite
    /// runs before anyone has written one. With `required` (a path the user
    /// named), a missing file is an error.
    public static func load(_ url: URL, required: Bool = false) throws -> KnownFailures {
        guard FileManager.default.fileExists(atPath: url.path) else {
            if required { throw SuiteError("cannot read \(url.path): no such file") }
            return KnownFailures()
        }
        do {
            return parse(try String(contentsOf: url, encoding: .utf8), source: url.lastPathComponent)
        } catch {
            throw SuiteError("cannot read \(url.path): \(error.localizedDescription)")
        }
    }
}

/// The outcome of one pass/fail check.
public struct GateResult: Codable, Sendable, Equatable {
    /// Short name, e.g. "no-false-safe".
    public var name: String
    /// What the gate checks, in one sentence.
    public var rule: String
    public var passed: Bool
    /// Every id that breaks the rule.
    public var failing: [String]
    /// Failing ids that are not in the known-failures list. The gate fails on these.
    public var newFailures: [String]
    /// Failing ids that are in the list.
    public var knownFailures: [String]
    /// Listed ids that no longer fail (fixed, renamed or removed). Remove them from the list.
    public var staleKnownFailures: [String]

    /// Compares `failing` with the known list.
    public static func evaluate(name: String, rule: String, failing: [String], known: KnownFailures) -> GateResult {
        let listed = known.ids
        let failingSet = Set(failing)
        let new = failing.filter { !listed.contains($0) }
        let knownHits = failing.filter { listed.contains($0) }
        let stale = known.entries.map(\.id).filter { !failingSet.contains($0) }
        return GateResult(name: name, rule: rule, passed: new.isEmpty, failing: failing,
                          newFailures: new, knownFailures: knownHits, staleKnownFailures: stale)
    }

    /// One line for the human summary.
    public var summaryLine: String {
        var line = "gate \(name): \(passed ? "PASS" : "FAIL")"
        line += " (\(failing.count) failing, \(knownFailures.count) known, \(newFailures.count) new)"
        if !newFailures.isEmpty { line += "\n  new: " + newFailures.joined(separator: ", ") }
        if !staleKnownFailures.isEmpty {
            line += "\n  no longer failing, remove from the known list: " + staleKnownFailures.joined(separator: ", ")
        }
        return line
    }
}
