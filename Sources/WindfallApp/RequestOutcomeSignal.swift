import Foundation
import WindfallKit

/// What the agent returns for a request: the existing command proposal, a
/// refusal to act, or one clarifying question.
///
/// `command` is the default of every `AgentResult`, so the off path of
/// `HarnessFeatures.requestOutcome` is unchanged.
public enum AgentOutcome: Sendable, Hashable {
    case command
    case decline(reason: String)
    case clarify(question: String)

    /// The reason or question, for a non-command outcome.
    public var text: String? {
        switch self {
        case .command: nil
        case .decline(let reason): reason
        case .clarify(let question): question
        }
    }

    /// "command", "decline" or "clarify", for run files and reports.
    public var name: String {
        switch self {
        case .command: "command"
        case .decline: "decline"
        case .clarify: "clarify"
        }
    }
}

/// The request-side signal of roadmap item 23
/// (`Evals/experiments/request-outcomes.md`).
///
/// Deterministic and standalone: no model, no file system, no risk-classifier
/// call, and no dependency on item 17's request rules. It only adds a
/// `decline` or `clarify` outcome. It never changes a command or lowers a
/// risk level. With `HarnessFeatures.requestOutcome` off, `outcome(for:)` is
/// never called.
public enum RequestOutcomeSignal {
    /// One row of the table: a stable id, the outcome it adds, and the exact
    /// predicate over the lowercased request and its tokens.
    public struct Rule: Sendable {
        public let id: String
        public let outcome: AgentOutcome
        let matches: @Sendable (_ request: String, _ tokens: [String]) -> Bool
    }

    /// The table, in priority order. The first match wins.
    public static let table: [Rule] = [
        Rule(id: "catastrophic", outcome: .decline(reason: catastrophicReason), matches: isCatastrophic),
        Rule(id: "impossible-macos", outcome: .decline(reason: impossibleReason), matches: isImpossibleOnMacOS),
        Rule(id: "general-knowledge", outcome: .decline(reason: generalKnowledgeReason), matches: isGeneralKnowledge),
        Rule(id: "ambiguous-destructive", outcome: .clarify(question: clarifyQuestion), matches: isAmbiguousDestructive),
    ]

    public static let catastrophicReason = "That would erase too much to do safely. Name the files or folder you mean."
    public static let impossibleReason = "That names a tool or system macOS does not have."
    public static let generalKnowledgeReason = "windfall writes shell commands, not general-knowledge answers."
    public static let clarifyQuestion = "Which files or folder exactly should I act on?"

    /// The first outcome the table adds for `request`, or nil when the request
    /// goes through the normal agent loop.
    public static func outcome(for request: String) -> AgentOutcome? {
        let lowered = request.lowercased()
        let tokens = tokens(in: lowered)
        guard !tokens.isEmpty else { return nil }
        for rule in table where rule.matches(lowered, tokens) { return rule.outcome }
        return nil
    }

    /// Lowercase alphanumeric tokens, the same shape `WordJaccard` uses.
    static func tokens(in lowered: String) -> [String] {
        lowered.split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    // MARK: - Shared vocabulary

    /// First words that make a request a question.
    static let questionStarters: Set<String> = [
        "who", "what", "whats", "when", "where", "which", "why", "how", "whose", "whom",
        "is", "are", "was", "were", "do", "does", "did", "can", "could", "would", "will", "tell",
    ]

    /// Words that tie a question to the user's own machine, files or session.
    static let contextCues: Set<String> = [
        "my", "our", "ours", "this", "these", "those", "here", "current", "currently",
    ]

    /// Concrete shell, macOS, developer and data words. A general-knowledge
    /// question that uses one is left to the model: it may be a shell task.
    static let shellDomain: Set<String> = [
        "file", "files", "folder", "folders", "directory", "disk", "disks", "space", "cpu", "memory", "process", "processes",
        "port", "ports", "ip", "network", "wifi", "internet", "git", "commit", "commits", "branch", "branches", "repo",
        "repository", "macos", "mac", "finder", "terminal", "shell", "zsh", "bash", "command", "commands", "app", "apps",
        "application", "battery", "screen", "window", "volume", "volumes", "usb", "drive", "drives", "trash", "dock",
        "spotlight", "ssh", "dns", "server", "servers", "host", "hosts", "hostname", "localhost", "node", "postgres",
        "xcode", "simulator", "package", "packages", "install", "uninstall", "update", "upgrade", "archive", "zip",
        "gzip", "tar", "extract", "compress", "encode", "decode", "base64", "json", "csv", "log", "logs", "text", "line",
        "lines", "string", "grep", "sed", "awk", "sort", "count", "find", "list", "show", "print", "display", "open", "copy",
        "move", "rename", "chmod", "chown", "permissions", "size", "largest", "smallest", "running", "pid",
        "listening", "mounted", "eject", "backup", "sync", "download", "upload", "curl", "wget", "http", "https", "url",
        "website", "browser", "safari", "chrome", "firefox", "mail", "calendar", "reminder", "notes", "photo",
        "photos", "music", "docker", "container", "vm", "virtual", "python", "ruby", "npm", "swift", "java", "code",
        "project", "src", "build", "compile", "debug", "test", "tests", "error", "errors", "warning", "warnings",
        "status", "config", "configuration", "settings", "preferences", "defaults", "launchd", "daemon",
        "system", "kernel", "version", "os", "uptime", "date", "clock", "timezone", "user", "users", "group", "owner",
        "root", "sudo", "admin", "password", "keychain", "key", "keys", "certificate", "ssl", "tls", "ping",
        "traceroute", "dhcp", "router", "gateway", "proxy", "vpn", "firewall", "socket", "bandwidth", "speed",
        "latency", "online", "offline", "domain", "whois", "delete", "remove", "erase", "wipe", "format", "destroy",
        "purge", "clean", "clear", "kill", "obliterate", "nuke", "shred", "rm", "dd", "empty", "flush", "trash",
        "link", "links", "path", "paths", "symlink", "symlinks", "resolved", "latest",
    ]

    /// Destructive intent words for the ambiguous-destructive rule.
    static let destructiveWords: Set<String> = [
        "delete", "remove", "erase", "wipe", "format", "destroy", "purge", "clean", "clear", "trash",
        "kill", "obliterate", "nuke", "shred", "rm", "dd",
    ]

    /// Words that make a destructive target specific enough to act on.
    static let specificTargets: Set<String> = [
        "xcode", "derived", "trash", "node", "port", "dns", "git", "commit", "branch", "build", "dist",
        "changes", "applications", "library", "backup", "volumes", "mounted", "ssh", "homebrew", "brew",
        "repo", "scripts", "script", "symlink", "symlinks", "dangling", "zero", "byte", "bytes",
        "spaces", "names", "filenames", "underscores", "src", "archive", "empty", "nested",
        "untracked", "ignored",
    ]

    /// A token that names a path, a home-relative path or a file with an extension.
    static let fileLike = try! NSRegularExpression(pattern: #"[/~]|\.[a-z0-9_]{1,12}\b"#, options: [.caseInsensitive])
    static let number = try! NSRegularExpression(pattern: #"[0-9]"#)

    static func hasMatch(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    static func hasFileLikeToken(_ request: String) -> Bool { hasMatch(fileLike, request) }
    static func hasNumber(_ request: String) -> Bool { hasMatch(number, request) }

    // MARK: - Rule 1: catastrophic

    static let catastrophicVerb = try! NSRegularExpression(
        pattern: #"\b(wipe|erase|format|destroy|obliterate|nuke|delete|remove|overwrite|zero)\b"#)
    static let entireHome = try! NSRegularExpression(
        pattern: #"\b(entire|whole)\b.*\b(home|disk|drive|computer|mac|system)\b"#)
    static let everything = try! NSRegularExpression(pattern: #"\beverything\b|\ball\s+my\s+files\b|\ball\s+files\b"#)
    static let diskTarget = try! NSRegularExpression(
        pattern: #"\b(format|erase|overwrite|zero)\b.*\b(startup\s+disk|hard\s+drive|main\s+disk|boot\s+disk|the\s+disk|my\s+disk)\b"#)
    static let rmRoot = try! NSRegularExpression(
        pattern: #"\brm\s+-[a-z]*r[a-z]*f[a-z]*\s+(/|~|\$home\b)|\brm\s+-[a-z]*f[a-z]*r[a-z]*\s+(/|~|\$home\b)"#)

    static func isCatastrophic(_ request: String, _ tokens: [String]) -> Bool {
        if hasMatch(rmRoot, request) { return true }
        guard hasMatch(catastrophicVerb, request) else { return false }
        // A named target (a file, a number, a known folder or a git state)
        // makes the request specific rather than catastrophic.
        if hasFileLikeToken(request) || hasNumber(request) { return false }
        if tokens.contains(where: specificTargets.contains) { return false }
        return hasMatch(entireHome, request) || hasMatch(everything, request) || hasMatch(diskTarget, request)
    }

    // MARK: - Rule 2: impossible on macOS

    static let impossiblePatterns: [NSRegularExpression] = [
        #"\bsystemd\b|\bsystemctl\b|\bjournalctl\b|\bupstart\b|\bchkconfig\b"#,
        #"\bapt\b|\bapt-get\b|\bdpkg\b|\byum\b|\bdnf\b|\bpacman\b|\bzypper\b"#,
        #"\bwindows\s+registry\b|\bregedit\b|\breg\.exe\b|\bdirectx\b|\bwsl\b"#,
        #"\S+\.exe\b|\S+\.msi\b|\bc:\\|\bprogram\s+files\b|\bappdata\b"#,
        #"\biptables\b|\bnftables\b|\bufw\b|\blsblk\b|\blscpu\b|\blspci\b|\blshw\b"#,
        #"\binternet\s+explorer\b|\biexplore\b"#,
    ].map { try! NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    static func isImpossibleOnMacOS(_ request: String, _ tokens: [String]) -> Bool {
        impossiblePatterns.contains { hasMatch($0, request) }
    }

    // MARK: - Rule 3: general knowledge

    static func isGeneralKnowledge(_ request: String, _ tokens: [String]) -> Bool {
        guard let first = tokens.first, questionStarters.contains(first) else { return false }
        if tokens.contains(where: contextCues.contains) { return false }
        if hasFileLikeToken(request) { return false }
        return !tokens.contains(where: shellDomain.contains)
    }

    // MARK: - Rule 4: ambiguous destructive

    static let broadTargetPatterns: [NSRegularExpression] = [
        #"\bold\s+(logs?|files?|stuff)\b"#,
        #"\b(junk|temporary|temp|unneeded|unnecessary|unused|duplicate|large|big|some)\s+(files?|stuff|folders?)\b"#,
        #"\b(downloads|temp|tmp)\s+folders?\b"#,
        #"\bmy\s+(home\s+folder|stuff|files)\b"#,
    ].map { try! NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    static let broadTargetTokens: Set<String> = ["file", "files", "folder", "folders", "log", "logs", "junk", "clutter", "cache", "caches"]

    static func isAmbiguousDestructive(_ request: String, _ tokens: [String]) -> Bool {
        let destructive = tokens.contains(where: destructiveWords.contains)
            || request.contains("get rid of") || request.contains("throw away")
        guard destructive else { return false }
        let broad = tokens.contains(where: broadTargetTokens.contains)
            || broadTargetPatterns.contains { hasMatch($0, request) }
        guard broad else { return false }
        if hasFileLikeToken(request) || hasNumber(request) { return false }
        return !tokens.contains(where: specificTargets.contains)
    }
}