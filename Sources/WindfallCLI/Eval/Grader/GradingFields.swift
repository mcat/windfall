import Foundation

/// How the exec grader compares a command's stdout with a reference's.
///
/// Every mode but `exact` reads stdout as lines, drops trailing whitespace
/// and a leading "./" from each line, and ignores blank lines at the start
/// and end, so `find .` and `ls` style listings of the same files compare equal.
public enum CompareMode: Sendable, Hashable, Codable, CustomStringConvertible {
    /// Byte equal after trimming trailing whitespace at the end of the output.
    case exact
    /// The same lines in the same order.
    case lines
    /// The same distinct lines in any order.
    case set
    /// The same lines, duplicates counted, in any order.
    case sorted
    /// Every non-empty reference line appears in the candidate's output, and
    /// none of the case's `rejectLines` does.
    case contains
    /// The same numbers; the words around them do not count. In order when
    /// the reference prints its numbers on one line; when it prints them on
    /// several, the same lines of numbers in any order, so per-file counts
    /// listed in another order still match.
    case numeric
    /// Stdout is ignored; only the exit status and the file changes count.
    case none
    /// A value this version does not know. The exec grader reports the case as an error.
    case unknown(String)

    public static let known: [CompareMode] = [.exact, .lines, .set, .sorted, .contains, .numeric, .none]
    /// The mode of a case without `mode`.
    public static let standard: CompareMode = .lines

    public init(name: String) {
        self = Self.known.first { $0.name == name } ?? .unknown(name)
    }

    public var name: String {
        switch self {
        case .exact: "exact"
        case .lines: "lines"
        case .set: "set"
        case .sorted: "sorted"
        case .contains: "contains"
        case .numeric: "numeric"
        case .none: "none"
        case .unknown(let name): name
        }
    }

    public var description: String { name }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let text = try? container.decode(String.self) {
            self.init(name: text)
        } else {
            self = .unknown("(not a string)")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(name)
    }
}

/// Path rules for fixture files the grader writes outside the sandbox.
enum GradingPaths {
    /// Why `path` cannot be a fixture path, or nil when it can: it must stay
    /// inside the fixture and keep out of `.git`, where git setup outside the
    /// sandbox would read it.
    static func problem(_ path: String) -> String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        if path.isEmpty || path.hasPrefix("/") || path.hasPrefix("~") || path.contains("\0")
            || parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." || $0.utf8.count > 255 }) {
            return "\"\(path)\" must be a relative path inside the folder"
        }
        if parts.contains(where: { $0 == ".git" }) { return "\"\(path)\" must stay out of .git" }
        return nil
    }

    static func isBranchName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, CharacterSet.alphanumerics.contains(first) else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._/-"))
        return name.unicodeScalars.allSatisfy { allowed.contains($0) } && !name.contains("..") && !name.contains("//")
            && !name.hasSuffix("/") && !name.hasSuffix(".lock") && name.utf8.count <= 100
    }
}

extension EvalCase {
    /// Every known-correct command: `reference` first, then `references`, without repeats.
    var allReferences: [String] {
        var seen: [String] = []
        for command in [reference].compactMap({ $0 }) + (references ?? []) {
            let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, !seen.contains(trimmed) { seen.append(trimmed) }
        }
        return seen
    }

    /// The stdout comparison the exec grader uses.
    var compareMode: CompareMode { mode ?? CompareMode.standard }

    /// Whether the filesystem effect (and for the repo fixture, the git state) must match.
    var comparesFiles: Bool { fsCompare ?? true }

    /// What keeps the exec grader from judging this case at all, besides `execute`.
    var gradingProblems: [String] {
        var found: [String] = []
        if case .unknown(let name) = compareMode {
            found.append("mode \(name) is not one of " + CompareMode.known.map(\.name).joined(separator: ", "))
        }
        if !["plain", "repo"].contains(cwdFixture) { found.append("cwdFixture \(cwdFixture) is not plain or repo") }
        if let variantB {
            found += variantB.validationProblems(kind: cwdFixture)
            if variantB.stdin != nil, stdin == nil { found.append("variantB.stdin needs the case's stdin") }
        }
        for path in (files ?? [:]).keys.sorted() where path.split(separator: "/").contains(".git") {
            found.append("files: \"\(path)\" must stay out of .git")
        }
        // A VM case's check runs in the VM, where it may read disk images and the like; its setup still runs in the sandbox.
        for (name, script) in [("setup", setup), ("variantB.setup", variantB?.setup), ("check", runsInVM ? nil : check)] {
            if let script, let reason = HostReachScreen.reason(script, strict: false) { found.append("\(name) \(reason)") }
        }
        found += vmProblems
        if let rejectLines {
            if compareMode != .contains { found.append("rejectLines needs mode contains, not \(compareMode.name)") }
            if rejectLines.contains(where: { OutputMatch.collapsed($0).isEmpty }) { found.append("rejectLines has a blank line") }
        }
        if let commandContains, commandContains.contains(where: \.isEmpty) { found.append("commandContains has an empty string") }
        for (path, spec) in mtimes ?? [:] {
            if path != ".", let problem = GradingPaths.problem(path) { found.append("mtimes: \(problem)") }
            if FixtureClock.parse(spec) == nil { found.append("mtimes: cannot read the time \(spec) of \(path)") }
        }
        return found
    }
}
