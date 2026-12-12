import WindfallKit

/// One reason that contributes to the overall level.
struct RiskFinding: Sendable, Hashable {
    var level: RiskLevel
    var reason: String
}

/// Collects findings while a command line is walked.
struct RiskContext {
    /// Nesting limit for `sh -c`, `eval`, substitutions and find -exec.
    static let maxDepth = 8

    private(set) var findings: [RiskFinding] = []
    /// Names of commands that were judged read-only, for the summary reason.
    private(set) var readOnlyNames: [String] = []
    /// Texts of the words in the simple command being judged that hold a parameter
    /// expansion, a substitution or an unquoted glob, so a rule can tell `"$s"` or `*`
    /// from `'$s'`. Set by the walker for each command; a rule that runs a nested script
    /// sees that script's own.
    var expandedWords: Set<String> = []

    /// True when xargs adds words it reads after the arguments of the command being judged.
    var appendsWords = false
    /// Texts that xargs or find replace in the arguments, such as `{}`.
    var placeholders: Set<String> = []
    /// Downloader earlier in the same pipeline, such as `curl` or `wget`.
    var pipedFromDownloader: String?

    /// True when xargs or find puts text it reads into `value`.
    func holdsPlaceholder(_ value: String) -> Bool {
        placeholders.contains(where: { !$0.isEmpty && value.contains($0) })
    }

    /// True when the shell builds `value` at run time: it is one of `expandedWords`, or
    /// the value of an option or `key=value` word that is (`-e"$s"`, `--expression=$s`,
    /// `-W "source=$s"`), or it starts with `~`, which zsh turns into a folder or a
    /// variable's value. A literal with the same text as an expanded word counts too,
    /// which only errs towards caution.
    func isExpanded(_ value: String) -> Bool {
        guard !value.isEmpty else { return false }
        return value.hasPrefix("~") || expandedWords.contains(value)
            || expandedWords.contains(where: { ($0.hasPrefix("-") && $0.hasSuffix(value)) || $0.hasSuffix("=" + value) })
    }

    mutating func add(_ level: RiskLevel, _ reason: String) {
        let finding = RiskFinding(level: level, reason: reason)
        if !findings.contains(finding) { findings.append(finding) }
    }

    mutating func readOnly(_ name: String) {
        if !readOnlyNames.contains(name) { readOnlyNames.append(name) }
    }

    /// Runs `body` and returns the highest level it added, or nil when it added nothing.
    mutating func measure(_ body: (inout RiskContext) -> Void) -> RiskLevel? {
        let before = findings.count
        body(&self)
        return findings[before...].map(\.level).max()
    }

    var assessment: RiskAssessment {
        let level = findings.map(\.level).max() ?? .safe
        if level == .safe {
            if readOnlyNames.isEmpty { return RiskAssessment(level: .safe, reasons: ["nothing to run"]) }
            return RiskAssessment(level: .safe, reasons: ["only reads: " + readOnlyNames.joined(separator: ", ")])
        }
        // Most severe first; keep discovery order within a level.
        let ordered = findings.filter { $0.level != .safe }.enumerated().sorted {
            $0.element.level != $1.element.level ? $0.element.level > $1.element.level : $0.offset < $1.offset
        }
        return RiskAssessment(level: level, reasons: ordered.map(\.element.reason))
    }
}
