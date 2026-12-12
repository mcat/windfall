import Foundation
import WindfallKit

/// The user's personal recipe history: one Recipe JSON object per line.
///
/// Reads tolerate bad lines. Appends dedupe on normalized request and
/// command (the new entry wins and moves to the end) and keep at most
/// `maxEntries` lines, dropping the oldest. Appends hold `history.jsonl.lock`
/// from the read to the write, so two shells that approve at once both keep
/// their entry.
public struct HistoryLog: Sendable {
    /// The JSONL file.
    public let fileURL: URL
    /// Line cap applied on every append.
    public let maxEntries: Int

    /// Default location: ~/.windfall/history.jsonl. See ``WindfallDirectory``.
    public static var defaultURL: URL {
        defaultURL(environment: ProcessInfo.processInfo.environment)
    }

    /// `history.jsonl` in the windfall home `environment` names.
    public static func defaultURL(environment: [String: String]) -> URL {
        WindfallDirectory.url(environment: environment).appendingPathComponent("history.jsonl")
    }

    public init(fileURL: URL = HistoryLog.defaultURL, maxEntries: Int = 2000) {
        self.fileURL = fileURL
        self.maxEntries = max(1, maxEntries)
    }

    /// The lock file `append` holds: `history.jsonl.lock` next to the file.
    public var lockURL: URL {
        fileURL.deletingLastPathComponent().appendingPathComponent(fileURL.lastPathComponent + ".lock")
    }

    /// Every readable recipe, oldest first. A missing file is an empty history.
    ///
    /// A file whose every line is a recipe is windfall's: when an older
    /// version left it, or a `.windfall` home, readable by others, both are
    /// tightened here (`PrivateFiles.tighten(file:)`, `tightenHome`), not
    /// only on the next append.
    public func load(warn: RecipeStore.Warning = RecipeStore.standardError) -> [Recipe] {
        let (out, bad) = read()
        if bad > 0 {
            warn("windfall: skipped \(bad) unreadable line(s) in \(fileURL.path)")
        } else if !out.isEmpty {
            PrivateFiles.tightenHome(fileURL.deletingLastPathComponent())
            PrivateFiles.tighten(file: fileURL)
        }
        return out
    }

    /// The readable recipes and the number of other lines that are not blank.
    private func read() -> (recipes: [Recipe], unreadable: Int) {
        guard let data = try? Data(contentsOf: fileURL) else { return ([], 0) }
        let decoder = JSONDecoder()
        var out: [Recipe] = []
        var bad = 0
        for line in data.split(separator: UInt8(ascii: "\n")) {
            let trimmed = line.drop(while: { $0 == 32 || $0 == 9 || $0 == 13 })
            if trimmed.isEmpty { continue }
            if let recipe = try? decoder.decode(Recipe.self, from: Data(trimmed)) {
                out.append(recipe)
            } else {
                bad += 1
            }
        }
        return (out, bad)
    }

    /// Adds a recipe, removing any earlier entry with the same normalized
    /// request and command, then trims to `maxEntries`. The file is replaced
    /// with one of mode 0600, and its folder is made ready as
    /// `PrivateFiles.prepareHome` says.
    ///
    /// Unreadable lines are dropped on rewrite in a `.windfall` home, which
    /// is windfall's own. In a folder with another name, such as a project
    /// that `WINDFALL_HOME` names, a `history.jsonl` with lines that are not
    /// recipes may be someone else's file: it is left as it is and
    /// `HistoryLogError.notWindfalls` is thrown.
    public func append(_ recipe: Recipe) throws {
        let home = fileURL.deletingLastPathComponent()
        try PrivateFiles.prepareHome(home)
        let lock = try PrivateFiles.lock(lockURL)
        defer { lock.release() }
        let (loaded, unreadable) = read()
        var entries = loaded
        if unreadable > 0, !PrivateFiles.isWindfallsOwn(home: home) {
            throw HistoryLogError.notWindfalls(fileURL.path, lines: unreadable)
        }
        let key = recipe.dedupeKey
        entries.removeAll { $0.dedupeKey == key }
        entries.append(recipe)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var data = Data()
        for entry in entries {
            data.append(try encoder.encode(entry))
            data.append(UInt8(ascii: "\n"))
        }
        // History holds your requests and commands: mode 0600, in a home no one else can list.
        try PrivateFiles.write(data, to: fileURL)
    }
}

/// Why `HistoryLog.append` left a history file alone.
public enum HistoryLogError: Error, LocalizedError, Equatable {
    /// The file has lines that are not history entries, in a folder that is not windfall's own.
    case notWindfalls(String, lines: Int)

    public var errorDescription: String? {
        switch self {
        case .notWindfalls(let path, let lines):
            "\(path) has \(lines) line\(lines == 1 ? "" : "s") that \(lines == 1 ? "is" : "are") not windfall history, "
                + "so windfall leaves it alone; set WINDFALL_HOME to a folder of its own"
        }
    }
}
