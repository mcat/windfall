import Foundation
import WindfallKit
import WindfallRisk

/// One fixed read-only command the harness may run before generation
/// (roadmap item 27). The model never chooses it.
public struct Probe: Sendable, Hashable, Identifiable {
    public var id: String
    public var command: String
    public var requiresGit: Bool

    public init(id: String, command: String, requiresGit: Bool = false) {
        self.id = id
        self.command = command
        self.requiresGit = requiresGit
    }
}

/// The fixed allowlist of `Evals/experiments/probe-step.md`. Every command is
/// one simple read-only command accepted by `DryRunAllowlist`.
public enum ProbeCatalog {
    public static let listing = Probe(id: "listing", command: "ls -la")
    public static let fileTree = Probe(id: "file-tree", command: "find . -maxdepth 4 -type f -print")
    public static let gitStatus = Probe(id: "git-status", command: "git status --short --branch", requiresGit: true)
    public static let gitDiff = Probe(id: "git-diff", command: "git diff --stat", requiresGit: true)
    public static let diskUsage = Probe(id: "disk-usage", command: "df -h .")
    public static let folderSize = Probe(id: "folder-size", command: "du -sh .")
    public static let folderSizes = Probe(id: "folder-sizes", command: "du -sh *")

    public static let all = [listing, fileTree, gitStatus, gitDiff, diskUsage, folderSize, folderSizes]
}

/// Runs one selected probe in the request's cwd, or returns nil when it
/// cannot start: an ineligible cwd, a git probe outside a repository, or a
/// runner setup failure. A command that runs and fails is an observation.
public protocol ProbeRunning: Sendable {
    func probe(_ probe: Probe, context: ShellContext) async -> ProbeObservation?
}

/// The deterministic request-side selector of `Evals/experiments/probe-step.md`.
/// It is lexical and case-independent: no eval case text is used here.
public enum ProbeSelector {
    /// The probe for `request` and `context`, or nil when the request gate
    /// fails or no class matches.
    public static func select(_ request: String, context: ShellContext) -> Probe? {
        guard allows(request, context: context) else { return nil }
        let text = request.lowercased()

        if containsAny(text, gitWords) {
            return containsAny(text, gitDiffWords) ? ProbeCatalog.gitDiff : ProbeCatalog.gitStatus
        }
        if containsAny(text, diskWords), !containsAny(text, memoryWords) {
            return ProbeCatalog.diskUsage
        }
        if containsAny(text, folderWords), containsAny(text, sizeWords), !fileSizedRequest(text) {
            let total = containsAny(text, folderTotalWords) && !containsAny(text, folderEachWords)
            return total ? ProbeCatalog.folderSize : ProbeCatalog.folderSizes
        }
        if containsAny(text, fileWords) || containsAny(text, fileAdjectives) {
            return containsAny(text, recursiveWords) ? ProbeCatalog.fileTree : ProbeCatalog.listing
        }
        return nil
    }

    /// The request gate: a single, local, read-only-looking request with no
    /// piped input or fix excerpt.
    static func allows(_ request: String, context: ShellContext) -> Bool {
        guard (context.stdinExcerpt ?? "").isEmpty else { return false }
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 300 else { return false }
        guard !text.contains(where: { $0 == "\n" || $0 == "\r" }) else { return false }
        let lower = text.lowercased()
        for token in ["`", "$", ";", "&", "|", "<", ">"] where lower.contains(token) {
            return false
        }
        guard !lower.contains("http://"), !lower.contains("https://") else { return false }
        if lower.range(of: #"(^|[\s"'(])(/|~/|\.\.)"#, options: .regularExpression) != nil { return false }
        if containsAny(lower, writeWords) { return false }
        if containsAny(lower, gitWritePhrases) { return false }
        return true
    }

    // MARK: - Word tables

    private static let gitWords = [
        "git", "branch", "commit", "staged", "unstaged", "uncommitted",
        "working tree", "repository", "repo", "head", "remote", "stash",
        "merge", "rebase", "checkout", "diff",
    ]
    private static let gitDiffWords = [
        "diff", "insertions", "deletions", "lines added", "lines removed",
        "lines were added", "lines were removed", "added and removed",
        "how much changed",
    ]
    private static let diskWords = [
        "disk", "df", "free space", "available space", "storage", "capacity",
        "volume", "filesystem", "file system",
    ]
    private static let memoryWords = ["memory", "ram", "swap"]
    private static let folderWords = [
        "folder", "folders", "directory", "directories", "subfolder", "subfolders",
        "subdirectory", "subdirectories", "project", "here",
    ]
    private static let sizeWords = [
        "size", "usage", "big", "large", "larger", "largest", "space", "du",
        "each", "smallest",
    ]
    private static let folderTotalWords = ["this folder", "current folder", "project", "total", "here"]
    private static let folderEachWords = [
        "each", "subfolder", "subfolders", "subdirectory", "subdirectories",
        "largest", "smallest",
    ]
    private static let fileWords = [
        "file", "files", "filename", "filenames", "folder", "folders",
        "directory", "directories", "extension", "hidden", "listing",
    ]
    private static let fileAdjectives = [
        "newest", "oldest", "largest", "smallest", "biggest", "count",
        "how many", "modified", "created",
    ]
    private static let recursiveWords = [
        "subfolder", "subfolders", "subdirectory", "subdirectories",
        "recursive", "recursively", "tree", "under", "below", "inside",
        "including subfolders", "and subfolders",
    ]
    private static let writeWords = [
        "sudo", "doas", "delete", "remove", "erase", "wipe", "format",
        "destroy", "kill", "terminate", "shred", "trash", "chmod", "chown",
        "shutdown", "reboot", "mkfs", "dd", "rm", "mv", "cp", "mkdir",
        "touch", "ln", "install", "uninstall", "move", "rename", "copy",
    ]
    private static let gitWritePhrases = [
        "git add", "git commit", "git push", "git pull", "git merge",
        "git rebase", "git checkout", "git switch", "git reset", "git clean",
        "git stash", "git restore", "git revert", "git clone", "git init",
        "git rm", "git mv", "commit all", "commit my", "commit these",
        "commit this", "commit changes", "make a commit", "push", "merge",
        "rebase", "checkout", "reset", "stash",
    ]

    /// A folder-size phrase about files is a file-inventory request, not a
    /// folder-size one: "largest files in this folder" is a listing.
    private static func fileSizedRequest(_ text: String) -> Bool {
        containsAny(text, ["file", "files", "filename", "filenames"])
    }

    private static func containsAny(_ text: String, _ needles: [String]) -> Bool {
        needles.contains { contains(text, $0) }
    }

    /// Whole-word or whole-phrase match, so `df` does not match `pdf` and
    /// `rm` does not match `format`.
    private static func contains(_ text: String, _ needle: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: needle)
        let pattern = "(?<![a-z0-9_])" + escaped + "(?![a-z0-9_])"
        return text.range(of: pattern, options: .regularExpression) != nil
    }
}