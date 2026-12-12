import Foundation
import WindfallKit

/// Loads the recipe library and personal history.
///
/// Library source, in order of preference: an explicit directory, the
/// WINDFALL_RECIPES_DIR environment variable, then the bundled Recipes
/// folder. Every `*.json` file in the directory must hold an array of
/// Recipe; files that fail to decode are skipped with a warning.
public struct RecipeStore: Sendable {
    /// Receives one warning line. The default writes to stderr.
    public typealias Warning = @Sendable (String) -> Void

    /// Environment variable that replaces the bundled library directory.
    public static let overrideEnvironmentKey = "WINDFALL_RECIPES_DIR"

    /// Writes a warning line to stderr, with control characters shown (`TerminalText`).
    public static let standardError: Warning = { message in
        FileHandle.standardError.write(Data((TerminalText.visible(message, keepingNewlines: true) + "\n").utf8))
    }

    /// Library recipes, in file-name order then array order.
    public let bundled: [Recipe]
    /// Personal history, oldest first.
    public let personal: [Recipe]
    /// Recipes imported from tldr-pages (roadmap item 18), in file-name order
    /// then array order. Empty unless `load` was asked for them.
    public let tldr: [Recipe]

    public init(bundled: [Recipe], personal: [Recipe], tldr: [Recipe] = []) {
        self.bundled = bundled
        self.personal = personal
        self.tldr = tldr
    }

    /// Personal entries first (newest first), then bundled ones, with
    /// bundled duplicates of a personal entry removed. Personal entries
    /// marked destructive are never used as examples: the prompt tells the
    /// model to keep an example's flags, so one `rm -rf` would spread to
    /// unrelated requests.
    ///
    /// Personal recipes also carry `Recipe.origin` `.personal`, so the prompt
    /// can tell them apart from bundled ones after retrieval (only
    /// `HarnessFeatures.untrustedInPrompt` reads it).
    public var entries: [StoredRecipe] {
        var seen = Set<String>()
        var out: [StoredRecipe] = []
        out.reserveCapacity(bundled.count + personal.count)
        for recipe in personal.reversed() where recipe.risk != .destructive && seen.insert(recipe.dedupeKey).inserted {
            var marked = recipe
            marked.origin = .personal
            out.append(StoredRecipe(recipe: marked, origin: .personal))
        }
        for recipe in bundled where seen.insert(recipe.dedupeKey).inserted {
            out.append(StoredRecipe(recipe: recipe, origin: .bundled))
        }
        return out
    }

    /// The tldr recipes as stored entries, after `entries`'s own: an import
    /// that repeats a personal or bundled recipe, or an earlier import, is left out.
    /// Each recipe carries `Recipe.origin` `.tldr`, so the eval trace can mark it.
    public var tldrEntries: [StoredRecipe] {
        var seen = Set(entries.map(\.recipe.dedupeKey))
        return tldr.filter { seen.insert($0.dedupeKey).inserted }.map { recipe in
            var marked = recipe
            marked.origin = .tldr
            return StoredRecipe(recipe: marked, origin: .tldr)
        }
    }

    /// A BM25 index over `entries`, plus `tldrEntries` when
    /// `parameters.includeTldr` or `parameters.strictTldr` is on (roadmap item 18).
    public func retriever(parameters: BM25Retriever.Parameters = .init()) -> BM25Retriever {
        guard parameters.includeTldr || parameters.strictTldr, !tldr.isEmpty else {
            return BM25Retriever(entries: entries, parameters: parameters)
        }
        return BM25Retriever(entries: entries + tldrEntries, parameters: parameters)
    }

    /// Name of the resource bundle SwiftPM builds for this module.
    static let bundleName = "windfall_WindfallRecall.bundle"

    /// The Recipes folder shipped in this module's bundle, or nil when it can't be found.
    ///
    /// This does not use `Bundle.module`, which stops the process when the bundle is
    /// missing. It looks next to the executable (as invoked and with symlinks
    /// resolved), in `<prefix>/share/windfall`, next to the bundle that holds this
    /// code (the test bundle in tests), and last in the source tree it was built from.
    public static var bundledDirectory: URL? {
        bundleCandidates().lazy.compactMap(recipesFolder(inBundle:)).first
            ?? sourceRecipesFolder()
    }

    static func bundleCandidates() -> [URL] {
        var folders: [URL] = []
        if let executable = Bundle.main.executableURL {
            folders.append(executable.deletingLastPathComponent())
            let resolved = executable.resolvingSymlinksInPath().deletingLastPathComponent()
            folders.append(resolved)
            folders.append(resolved.deletingLastPathComponent().appendingPathComponent("share/windfall", isDirectory: true))
        }
        folders.append(Bundle.main.bundleURL)
        folders.append(Bundle(for: BundleMarker.self).bundleURL.deletingLastPathComponent())
        return folders.map { $0.appendingPathComponent(bundleName, isDirectory: true) }
    }

    private static func recipesFolder(inBundle url: URL) -> URL? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return Bundle(url: url)?.url(forResource: "Recipes", withExtension: nil)
    }

    /// The Recipes folder next to this source file, for runs from a checkout.
    private static func sourceRecipesFolder() -> URL? {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Recipes", isDirectory: true)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
        return folder
    }

    /// The library directory to use given an environment.
    public static func libraryDirectory(environment: [String: String]) -> URL? {
        if let path = environment[overrideEnvironmentKey], !path.isEmpty {
            return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        }
        return bundledDirectory
    }

    /// Loads the library and history.
    ///
    /// - Parameters:
    ///   - libraryDirectory: directory of `*.json` recipe arrays. Nil means
    ///     resolve from `environment` (override variable, then the bundle).
    ///   - history: personal history log. Nil skips history.
    ///   - environment: used only when `libraryDirectory` is nil.
    ///   - tldr: also read the library's `tldr` folder (roadmap item 18,
    ///     `HarnessFeatures.tldrLibrary` or `strictTldrLibrary`). Off, the folder is never opened.
    ///   - librarySideOnly: keep only records on the library side of the items 8 and 9 split.
    public static func load(
        libraryDirectory: URL? = nil,
        history: HistoryLog? = HistoryLog(),
        environment: [String: String] = ProcessInfo.processInfo.environment,
        warn: Warning = RecipeStore.standardError,
        tldr: Bool = false,
        librarySideOnly: Bool = false
    ) -> RecipeStore {
        let dir = libraryDirectory ?? Self.libraryDirectory(environment: environment)
        if dir == nil {
            warn("windfall: no recipe library found, so commands get no examples. Reinstall windfall or set \(overrideEnvironmentKey).")
        }
        let bundled = dir.map { loadDirectory($0, warn: warn) } ?? []
        let personal = history?.load(warn: warn) ?? []
        guard tldr, let dir else { return RecipeStore(bundled: bundled, personal: personal) }
        var records = TldrLibrary.load(TldrLibrary.directory(inLibrary: dir), warn: warn)
        if librarySideOnly { records = records.filter(\.isLibrarySide) }
        let imported = records.map(\.recipe)
        if imported.isEmpty {
            warn("windfall: tldrLibrary is on but \(TldrLibrary.directory(inLibrary: dir).path) holds no recipes.")
        }
        return RecipeStore(bundled: bundled, personal: personal, tldr: imported)
    }

    /// Reads every `*.json` file in a directory as an array of Recipe,
    /// sorted by file name. Bad files are skipped with a warning.
    public static func loadDirectory(_ directory: URL, warn: Warning = RecipeStore.standardError) -> [Recipe] {
        let fm = FileManager.default
        let names: [String]
        do {
            names = try fm.contentsOfDirectory(atPath: directory.path)
        } catch {
            warn("windfall: cannot read recipes directory \(directory.path): \(error.localizedDescription)")
            return []
        }
        let decoder = JSONDecoder()
        var out: [Recipe] = []
        for name in names.sorted() where name.lowercased().hasSuffix(".json") {
            let url = directory.appendingPathComponent(name)
            do {
                let data = try Data(contentsOf: url)
                out.append(contentsOf: try decoder.decode([Recipe].self, from: data))
            } catch {
                warn("windfall: skipped recipes file \(name): \(describe(error))")
            }
        }
        return out
    }

    private static func describe(_ error: Error) -> String {
        switch error {
        case DecodingError.dataCorrupted(let c): return "invalid JSON (\(c.debugDescription))"
        case DecodingError.keyNotFound(let key, _): return "missing key \(key.stringValue)"
        case DecodingError.typeMismatch(_, let c), DecodingError.valueNotFound(_, let c):
            return "wrong shape at \(c.codingPath.map(\.stringValue).joined(separator: ".")): \(c.debugDescription)"
        default: return error.localizedDescription
        }
    }
}

/// Lets `Bundle(for:)` find the bundle that holds this module's code.
private final class BundleMarker {}
