import Foundation
import Synchronization

// Where the flag table for an installed command comes from, and the cache of
// parsed tables.

/// Finds the man page that documents a binary.
///
/// `man -w NAME` searches the user's whole MANPATH, which can put a MacPorts
/// or Homebrew page ahead of the page for the binary that actually runs (on
/// this Mac `man -w bzip2` gives the MacPorts page while `bzip2` runs
/// /usr/bin/bzip2). So a page is taken only from the man folder that belongs to
/// the binary: /usr/share/man for the system folders, and the active developer
/// folder for git. A command found anywhere else (Homebrew, MacPorts, a
/// project folder) gets no table and is never flagged.
enum ManPageLocator {
    /// Folders whose binaries /usr/share/man documents.
    static let systemBinaryFolders: Set<String> = ["/bin", "/usr/bin", "/sbin", "/usr/sbin", "/usr/libexec"]
    static let systemManFolder = "/usr/share/man"

    /// The first executable `word` names on `searchPath`, or the path itself when it contains a slash.
    static func binary(for word: String, searchPath: [String]) -> String? {
        let fm = FileManager.default
        if word.contains("/") {
            let path = (word as NSString).expandingTildeInPath
            return fm.isExecutableFile(atPath: path) ? (path as NSString).standardizingPath : nil
        }
        for dir in searchPath {
            let path = (dir as NSString).expandingTildeInPath + "/" + word
            if fm.isExecutableFile(atPath: path) { return path }
        }
        return nil
    }

    /// The page in /usr/share/man for a binary in a system folder, section 1 or 8.
    static func systemPage(for binary: String) -> String? {
        let folder = (binary as NSString).deletingLastPathComponent
        guard systemBinaryFolders.contains(folder) else { return nil }
        let name = (binary as NSString).lastPathComponent
        for (section, suffix) in [("man1", "1"), ("man8", "8")] {
            let page = "\(systemManFolder)/\(section)/\(name).\(suffix)"
            if FileManager.default.fileExists(atPath: page) { return page }
        }
        return nil
    }

    /// The developer folder whose git /usr/bin/git runs, with its man folder.
    static func gitManFolder(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        for folder in DeveloperTools.developerFolders(environment: environment) {
            let man = folder + "/usr/share/man/man1"
            if FileManager.default.isExecutableFile(atPath: folder + "/usr/bin/git"),
               FileManager.default.fileExists(atPath: man + "/git.1") {
                return man
            }
        }
        return nil
    }

    /// The text of a page, following `.so` links (relative to the man root) up to three times.
    /// Nil for a missing or compressed page.
    static func read(_ page: String) -> String? {
        var path = page
        for _ in 0..<4 {
            guard let data = FileManager.default.contents(atPath: path),
                  let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return nil }
            guard text.hasPrefix(".so "), let target = text.dropFirst(4).split(separator: "\n").first else { return text }
            let root = ((path as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
            path = root + "/" + target.trimmingCharacters(in: .whitespaces)
        }
        return nil
    }
}

/// Parsed tables, shared by every linter in the process. A page is read and
/// parsed the first time a command needs it, which takes about a millisecond,
/// so nothing is written to disk. An mdoc table is used only when the page's
/// own examples vouch for it (`ManPageExamples.vouch`: at least one example
/// with an option, and none the table contradicts) and the page is not one
/// known to list fewer options than its binary (`FlagQuirks.incompletePages`).
/// A git table is used when its page's examples, if any, agree with it.
final class FlagTableStore: Sendable {
    static let shared = FlagTableStore()

    private let tables = Mutex<[String: FlagTable?]>([:])

    /// The table for `utility` from `page`, parsed once. Nil when the page is
    /// missing or gives no reliable table.
    func table(page: String, utility: String, git: Bool = false) -> FlagTable? {
        let key = page + "\u{0}" + utility
        if let cached = tables.withLock({ $0[key] }) { return cached }
        let parsed = ManPageLocator.read(page).flatMap { text -> FlagTable? in
            if git { return GitManFlagParser.parse(text, utility: utility, source: page) }
            guard FlagQuirks.incompletePages[utility] == nil,
                  var table = MdocFlagParser.parse(text, utility: utility, source: page) else { return nil }
            FlagQuirks.apply(to: &table)
            let examples = ManPageExamples.mdoc(text, utility: utility)
            return ManPageExamples.vouch(table, examples: examples, utility: utility) ? table : nil
        }
        tables.withLock { $0[key] = .some(parsed) }
        return parsed
    }

    /// The table for a git subcommand, with the options of any command its page says it also takes.
    func gitTable(subcommand: String, manFolder: String) -> FlagTable? {
        let key = "git\u{0}" + manFolder + "\u{0}" + subcommand
        if let cached = tables.withLock({ $0[key] }) { return cached }
        let page = manFolder + "/git-\(subcommand).1"
        let merged = gitPageTable(page, subcommand: subcommand, manFolder: manFolder)
        tables.withLock { $0[key] = .some(merged) }
        return merged
    }

    private func gitPageTable(_ page: String, subcommand: String, manFolder: String) -> FlagTable? {
        guard FileManager.default.fileExists(atPath: page), let text = ManPageLocator.read(page) else { return nil }
        let read = GitManFlagParser.read(text, utility: "git \(subcommand)", source: page)
        guard var table = read.table else { return nil }
        for other in read.delegates where other != subcommand {
            if let extra = self.table(page: manFolder + "/git-\(other).1", utility: "git \(other)", git: true) {
                table.merge(extra)
            }
        }
        return ManPageExamples.agree(table, examples: read.examples, utility: "git", subcommand: subcommand) ? table : nil
    }
}
