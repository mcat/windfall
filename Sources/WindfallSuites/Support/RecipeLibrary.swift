import Foundation
import WindfallKit
import WindfallRecall

/// One bundled recipe with the facts the suites report on.
public struct LibraryRecipe: Sendable, Hashable, Codable {
    /// Stable id: the category plus a hash of the command, e.g. `disk-3fa2c91b`.
    /// It survives reordering and changes only when the command changes.
    public var id: String
    /// The file the recipe came from, without `.json`, e.g. `disk`.
    public var category: String
    public var recipe: Recipe

    public init(id: String, category: String, recipe: Recipe) {
        self.id = id
        self.category = category
        self.recipe = recipe
    }
}

/// Loads the recipe library file by file, so each recipe keeps its category.
public enum RecipeLibrary {
    /// Every `*.json` file in `directory`, sorted by name. Bad files throw.
    public static func load(_ directory: URL) throws -> [LibraryRecipe] {
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        } catch {
            throw SuiteError("cannot read recipes folder \(directory.path): \(error.localizedDescription)")
        }
        var out: [LibraryRecipe] = []
        for name in names.sorted() where name.lowercased().hasSuffix(".json") {
            let url = directory.appendingPathComponent(name)
            let recipes: [Recipe]
            do {
                recipes = try JSONDecoder().decode([Recipe].self, from: Data(contentsOf: url))
            } catch {
                throw SuiteError("cannot decode \(name): \(JSONLines.describe(error))")
            }
            let category = String(name.dropLast(5))
            out += recipes.map { LibraryRecipe(id: "", category: category, recipe: $0) }
        }
        return assignIDs(out)
    }

    /// The tldr import in `directory`'s `tldr` folder (roadmap item 18), as the
    /// retriever's lower tier sees it: category `tldr`, and without the records
    /// that repeat a curated recipe, as `RecipeStore.tldrEntries` leaves them out.
    /// A missing folder gives an empty list; a file that fails to decode throws.
    public static func loadTldr(_ directory: URL, excluding curated: [LibraryRecipe], librarySideOnly: Bool = false) throws -> [LibraryRecipe] {
        var records = try loadTldrRecords(directory)
        if librarySideOnly { records = records.filter(\.isLibrarySide) }
        var seen = Set(curated.map(\.recipe.dedupeKey))
        let kept = records.map(\.recipe).filter { seen.insert($0.dedupeKey).inserted }
        return assignIDs(kept.map { LibraryRecipe(id: "", category: TldrLibrary.folderName, recipe: $0) })
    }

    /// Every record in `directory`'s `tldr` folder, in file-name order. Bad files throw.
    public static func loadTldrRecords(_ directory: URL) throws -> [TldrLibrary.Record] {
        let folder = TldrLibrary.directory(inLibrary: directory)
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        } catch {
            throw SuiteError("cannot read tldr folder \(folder.path): \(error.localizedDescription)")
        }
        var out: [TldrLibrary.Record] = []
        for name in names.sorted() where name.lowercased().hasSuffix(".json") {
            do {
                out += try JSONDecoder().decode([TldrLibrary.Record].self, from: Data(contentsOf: folder.appendingPathComponent(name)))
            } catch {
                throw SuiteError("cannot decode tldr/\(name): \(JSONLines.describe(error))")
            }
        }
        return out
    }

    /// Fills in ids, adding `-2`, `-3` to repeats of the same category and command.
    public static func assignIDs(_ recipes: [LibraryRecipe]) -> [LibraryRecipe] {
        var counts: [String: Int] = [:]
        return recipes.map { item in
            var copy = item
            let base = "\(item.category)-\(StableHash.hex8(item.recipe.command))"
            counts[base, default: 0] += 1
            copy.id = counts[base]! == 1 ? base : "\(base)-\(counts[base]!)"
            return copy
        }
    }
}

/// FNV-1a, 32 bit. Used for short ids that must not change between runs or machines.
public enum StableHash {
    public static func fnv1a32(_ text: String) -> UInt32 {
        var hash: UInt32 = 0x811c_9dc5
        for byte in text.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 0x0100_0193
        }
        return hash
    }

    /// Eight lowercase hex digits.
    public static func hex8(_ text: String) -> String {
        let hex = String(fnv1a32(text), radix: 16)
        return String(repeating: "0", count: 8 - hex.count) + hex
    }
}
