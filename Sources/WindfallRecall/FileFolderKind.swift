import Foundation
import WindfallKit

/// Whether a request or a recipe is about files or about folders, for
/// roadmap item 13's file and folder ranking
/// (`BM25Retriever.Parameters.fileFolderRanking`).
///
/// "biggest 10 files in my home dir" asks for files, and "the 10 biggest
/// folders in my home directory" is a near copy of its wording, so plain
/// BM25 ranks the `du -d 1` folder recipe first. With the ranking on, a
/// recipe of the other kind scores `demotion` times its BM25 score.
public enum FileFolderKind: String, Sendable, Hashable {
    case file
    case folder

    /// Score multiplier for a recipe whose kind is the opposite of the request's.
    public static let demotion = 0.5

    static let fileWords: Set<String> = ["file", "files"]
    static let folderWords: Set<String> = [
        "folder", "folders", "directory", "directories", "dir", "dirs",
        "subfolder", "subfolders", "subdirectory", "subdirectories",
    ]
    /// Words that join a file word and a folder word into "files and folders".
    static let joiners: Set<String> = ["and", "or", "plus"]
    /// A file or folder word up to `placeReach` words after one of these
    /// names a place, not the thing asked about: "files in my home dir",
    /// "zip all the pdfs in this folder", "compress my-app into a zip file".
    static let placeWords: Set<String> = ["in", "into", "inside", "under", "within", "from", "below", "beneath", "throughout"]
    static let placeReach = 3

    /// The kind of a word, or nil when it names neither.
    static func of(word: String) -> FileFolderKind? {
        if fileWords.contains(word) { return .file }
        if folderWords.contains(word) { return .folder }
        return nil
    }

    /// The file and folder words of a text that do not name a place, with their positions.
    static func targets(_ words: [String]) -> [(index: Int, kind: FileFolderKind)] {
        var out: [(index: Int, kind: FileFolderKind)] = []
        var place: Int?
        for (index, word) in words.enumerated() {
            if placeWords.contains(word) {
                place = index
                continue
            }
            guard let kind = of(word: word) else { continue }
            if let start = place, index - start <= placeReach {
                place = nil
                continue
            }
            out.append((index, kind))
        }
        return out
    }

    /// The kind a request asks about: that of its first file or folder word
    /// that is not a place. Nil when there is none, or when it is paired with
    /// the other kind ("files and folders", "files/folders").
    public static func request(_ text: String) -> FileFolderKind? {
        let words = Tokenizer.words(text)
        let found = targets(words)
        guard let first = found.first else { return nil }
        var next = first.index + 1
        if next < words.count, joiners.contains(words[next]) { next += 1 }
        if found.contains(where: { $0.index == next && $0.kind != first.kind }) { return nil }
        return first.kind
    }

    /// The kind a recipe works on. The command decides when it says so:
    /// `find -type f` is about files; `find -type d`, `du -d N` and a `*/`
    /// glob are about folders. A command with both gives nil. A command with
    /// neither falls back to the request (leaving out places) and the tags,
    /// which together must name only one kind.
    public static func recipe(_ recipe: Recipe) -> FileFolderKind? {
        let byCommand = command(recipe.command)
        if byCommand.count == 1 { return byCommand.first }
        if byCommand.count > 1 { return nil }
        let kinds = Set(targets(Tokenizer.words(recipe.request)).map(\.kind))
            .union(recipe.tags.flatMap(Tokenizer.words).compactMap(of(word:)))
        return kinds.count == 1 ? kinds.first : nil
    }

    /// Every kind a command's own words point to.
    static func command(_ command: String) -> Set<FileFolderKind> {
        let tokens = command.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        var kinds: Set<FileFolderKind> = []
        var inDu = false
        for (index, token) in tokens.enumerated() {
            let bare = token.trimmingCharacters(in: CharacterSet(charactersIn: "'\"();"))
            if ["|", "||", "&&", ";", "&"].contains(token) || token.hasSuffix(";") { inDu = false }
            if bare == "-type", index + 1 < tokens.count {
                let value = tokens[index + 1].trimmingCharacters(in: CharacterSet(charactersIn: "'\"();"))
                if value == "f" { kinds.insert(.file) }
                if value == "d" { kinds.insert(.folder) }
            }
            if bare == "du" { inDu = true; continue }
            if inDu, isDepthOption(bare) { kinds.insert(.folder) }
            if bare.hasSuffix("*/") { kinds.insert(.folder) }
        }
        return kinds
    }

    /// `du -d 1`, `du -hd1`, `du --max-depth=1`: a per-folder listing.
    static func isDepthOption(_ token: String) -> Bool {
        if token.hasPrefix("--") { return token.hasPrefix("--max-depth") }
        guard token.hasPrefix("-"), token.count > 1 else { return false }
        return token.dropFirst().prefix(while: \.isLetter).contains("d")
    }
}
