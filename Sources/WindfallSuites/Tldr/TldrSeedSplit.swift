import CryptoKit
import Foundation

/// The split of tldr pages into a seed side and a library side, fixed by the
/// roadmap items 8 and 9 pre-registration (`Evals/experiments/items-8-9.md`).
/// A page named `n` (its file name without `.md`) is on the seed side when the
/// first byte of SHA-256 of `windfall-items-8-9:n` is below 128. Only
/// seed-side pages seed eval cases; `tools/tldr/seed_split.py` writes the
/// same split to `tools/tldr/seed-side.txt`, which `import_tldr.py` excludes.
public enum TldrSeedSplit {
    public static let salt = "windfall-items-8-9:"
    /// The tldr commit the split and item 18's import use.
    public static let commit = "9b9b9f1c854096634999ca0dd163d284c4e7ccdc"
    /// Where the pages are kept, outside the checkout: `~/.windfall/tldr/<first 8 of the commit>`.
    public static var defaultSource: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".windfall/tldr/" + commit.prefix(8), isDirectory: true)
    }
    public static let platforms = ["osx", "common"]

    public static func isSeedSide(_ name: String) -> Bool {
        let first = Array(SHA256.hash(data: Data((salt + name).utf8)))[0]
        return first < 128
    }

    /// One example description of a library-side page.
    public struct Description: Sendable, Hashable {
        /// `osx/tar.md` style.
        public var page: String
        public var text: String
    }

    /// The example descriptions (the `- ...:` lines) of every library-side
    /// page under `source/pages/osx` and `source/pages/common`. Reads text only.
    public static func libraryDescriptions(source: URL) throws -> [Description] {
        var out: [Description] = []
        let fm = FileManager.default
        for platform in platforms {
            let folder = source.appendingPathComponent("pages/" + platform, isDirectory: true)
            let names: [String]
            do {
                names = try fm.contentsOfDirectory(atPath: folder.path)
            } catch {
                throw SuiteError("cannot read \(folder.path): \(error.localizedDescription)")
            }
            for name in names.sorted() where name.hasSuffix(".md") {
                let stem = String(name.dropLast(3))
                guard !isSeedSide(stem) else { continue }
                guard let text = try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8) else { continue }
                for line in text.split(separator: "\n") {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    guard trimmed.hasPrefix("- ") else { continue }
                    var description = String(trimmed.dropFirst(2))
                    if description.hasSuffix(":") { description.removeLast() }
                    out.append(Description(page: platform + "/" + name, text: description))
                }
            }
        }
        return out
    }
}

/// The request score of the README's "Slices" section without typo
/// folding: the larger of word Jaccard without stopwords and with them.
/// Used to compare a request with requests that are not recipes (other
/// cases, held-out requests, tldr descriptions).
public struct RequestTokens: Sendable, Hashable {
    public var content: Set<String>
    public var all: Set<String>

    public init(_ text: String) {
        let tokens = WordJaccard.tokens(text)
        all = Set(tokens)
        content = Set(tokens.filter { !WordJaccard.stopwords.contains($0) })
    }

    public func score(_ other: RequestTokens) -> Double {
        max(WordJaccard.similarity(content, other.content), WordJaccard.similarity(all, other.all))
    }

    public static func score(_ a: String, _ b: String) -> Double {
        RequestTokens(a).score(RequestTokens(b))
    }
}
