import CryptoKit
import Foundation

/// A hash that identifies a Core AI export without reading its weights.
///
/// It covers the content of every file up to `contentLimit` bytes (the
/// metadata files, the exporter's own `main.hash`, the tokenizer files and
/// the chat template) and the relative path and size of every larger file
/// (the weights). Re-exporting a model, with other compression or another
/// window, changes the metadata and so the hash.
///
/// A symbolic link to a file counts as the file it points to, so an export
/// whose weights or template are links gets the hash of the files Core AI
/// will read. A link to a folder is refused, because the walk would not
/// see inside it.
public enum ExportManifest {
    /// Files up to this size are hashed by content. The largest tokenizer
    /// files are about 17 MB; weights are hundreds of MB and more.
    public static let contentLimit = 32 * 1024 * 1024

    /// Lowercase hex SHA-256 of the folder's manifest. Hidden files are skipped.
    public static func sha256(folder: URL) throws -> String {
        let fm = FileManager.default
        let root = folder.standardizedFileURL.resolvingSymlinksInPath()
        guard let walker = fm.enumerator(
            at: root, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey], options: [.skipsHiddenFiles]
        ) else {
            throw CoreAIStandInError("cannot read the folder \(folder.path)")
        }
        var entries: [(path: String, url: URL, size: Int)] = []
        for case let url as URL in walker {
            // The path is the link's own, inside the export; size and content are the target's.
            let path = url.standardizedFileURL.path
            let relative = path.hasPrefix(root.path + "/") ? String(path.dropFirst(root.path.count + 1)) : url.lastPathComponent
            var target = url
            if try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true {
                target = url.resolvingSymlinksInPath()
                guard fm.fileExists(atPath: target.path) else {
                    throw CoreAIStandInError("\(relative) in \(folder.path) is a link to a missing file")
                }
                if try target.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
                    throw CoreAIStandInError("\(relative) in \(folder.path) is a link to a folder; copy the folder instead")
                }
            }
            let values = try target.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values.isRegularFile == true else { continue }
            entries.append((relative, target, values.fileSize ?? 0))
        }
        guard !entries.isEmpty else { throw CoreAIStandInError("\(folder.path) has no files") }
        var hasher = SHA256()
        for entry in entries.sorted(by: { $0.path < $1.path }) {
            var line = "\(entry.path)\u{0}\(entry.size)"
            if entry.size <= contentLimit {
                let data = try Data(contentsOf: entry.url, options: .mappedIfSafe)
                line += "\u{0}" + SHA256.hash(data: data).hex
            }
            hasher.update(data: Data((line + "\n").utf8))
        }
        return hasher.finalize().hex
    }
}

extension Sequence<UInt8> {
    /// Lowercase hex.
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}
