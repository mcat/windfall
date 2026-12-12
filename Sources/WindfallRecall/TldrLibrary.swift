import CryptoKit
import Foundation
import WindfallKit

/// Recipes imported from tldr-pages (roadmap item 18, `HarnessFeatures.tldrLibrary`).
///
/// The import lives in the `tldr` folder inside the recipe library, apart from
/// the curated recipes: `RecipeStore.loadDirectory` reads only the library's
/// own `*.json` files, so the curated count and every curated recipe stay the
/// same whether or not the import is there. `tools/tldr/import_tldr.py` writes
/// the folder, with an ATTRIBUTION.md for the CC BY 4.0 licence of the pages.
public enum TldrLibrary {
    /// The folder name inside the recipe library.
    public static let folderName = "tldr"
    /// The `origin` every stored record carries.
    public static let originName = "tldr"
    /// Salt for the items 8 and 9 seed/library page split (`tools/tldr/seed-side.txt`).
    public static let seedSplitSalt = "windfall-items-8-9:"

    /// True when `pageStem` belongs to the seed half of the items 8 and 9 split.
    public static func isSeedSide(_ pageStem: String) -> Bool {
        Array(SHA256.hash(data: Data((seedSplitSalt + pageStem).utf8)))[0] < 128
    }

    /// One imported recipe as stored: the recipe fields plus where it came from.
    ///
    /// The extra keys do not stop a plain `Recipe` decoder from reading the
    /// file, so a tldr file decodes as a recipe array too.
    public struct Record: Codable, Sendable, Hashable {
        public var request: String
        public var command: String
        public var tags: [String]
        /// The risk classifier's level when the import ran, never a label from tldr.
        public var risk: RiskLevel
        /// Always "tldr".
        public var origin: String
        /// The page inside the tldr repository's `pages` folder, e.g. `osx/caffeinate.md`.
        public var page: String
        /// The 1-based line of the example's command in that page.
        public var line: Int

        public init(request: String, command: String, tags: [String], risk: RiskLevel, page: String, line: Int,
                    origin: String = TldrLibrary.originName) {
            self.request = request
            self.command = command
            self.tags = tags
            self.risk = risk
            self.origin = origin
            self.page = page
            self.line = line
        }

        /// The recipe the retriever indexes. Provenance stays in the record.
        public var recipe: Recipe {
            Recipe(request: request, command: command, tags: tags, risk: risk)
        }

        /// "osx/caffeinate.md:12".
        public var source: String { "\(page):\(line)" }

        /// Page file name without folder or `.md`, e.g. `caffeinate`.
        public var pageStem: String {
            let file = page.split(separator: "/").last.map(String.init) ?? page
            return file.hasSuffix(".md") ? String(file.dropLast(3)) : file
        }

        /// True when this record's page is on the library side of the items 8 and 9 split.
        public var isLibrarySide: Bool { !TldrLibrary.isSeedSide(pageStem) }
    }

    /// The import folder of a recipe library.
    public static func directory(inLibrary library: URL) -> URL {
        library.appendingPathComponent(folderName, isDirectory: true)
    }

    /// Reads every `*.json` file in `directory` as an array of records, in
    /// file-name order. A missing folder gives no records and no warning; a
    /// file that fails to decode is skipped with a warning.
    public static func load(_ directory: URL, warn: RecipeStore.Warning = RecipeStore.standardError) -> [Record] {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return []
        }
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        } catch {
            warn("windfall: cannot read tldr recipes \(directory.path): \(error.localizedDescription)")
            return []
        }
        let decoder = JSONDecoder()
        var out: [Record] = []
        for name in names.sorted() where name.lowercased().hasSuffix(".json") {
            do {
                let data = try Data(contentsOf: directory.appendingPathComponent(name))
                out += try decoder.decode([Record].self, from: data)
            } catch {
                warn("windfall: skipped tldr recipes file \(name): \(error.localizedDescription)")
            }
        }
        return out
    }
}
