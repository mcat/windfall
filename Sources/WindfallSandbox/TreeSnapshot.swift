import CryptoKit
import Darwin
import Foundation

/// The state of a folder tree: every entry's relative path, type, size, mode
/// and a content hash. Two snapshots give a ``TreeDiff``.
///
/// Taking one is safe on a tree an untrusted command wrote, even while one of
/// its processes still runs: the walk (``FileWalker``) reaches every entry
/// through folder descriptors and never follows a symbolic link (a link is
/// hashed by its target text), opens only regular files, without blocking,
/// so a FIFO cannot hang it, and stops after `maxEntries`.
public struct TreeSnapshot: Sendable, Equatable, Codable {
    /// The kind of a file system entry.
    public enum EntryType: String, Sendable, Codable {
        case file, directory, symlink, fifo, socket, other
    }

    /// One entry.
    public struct Entry: Sendable, Equatable, Codable {
        /// Relative to the root, with "/" between parts. The root itself is ".".
        public var path: String
        public var type: EntryType
        /// Bytes for a file, the target length for a link, 0 otherwise.
        public var size: Int64
        /// Permission bits with setuid, setgid and sticky, in octal as text (for example "644").
        public var mode: String
        /// SHA-256 of the content of a file or the target of a link; nil for other types,
        /// or when the file could not be read (see ``note``).
        public var sha256: String?
        /// Why the content has no hash or the folder was not listed, for example "unreadable".
        public var note: String?
        /// The target text of a symbolic link; nil for other types.
        public var linkTarget: String?

        public init(path: String, type: EntryType, size: Int64, mode: String, sha256: String?, note: String? = nil,
                    linkTarget: String? = nil) {
            self.path = path
            self.type = type
            self.size = size
            self.mode = mode
            self.sha256 = sha256
            self.note = note
            self.linkTarget = linkTarget
        }
    }

    /// Entries in path order.
    public var entries: [Entry]
    /// True when the walk stopped at `maxEntries`, or found a folder deeper
    /// than ``FileWalker/maxDepth``; the diff is then incomplete.
    public var truncated: Bool

    public init(entries: [Entry], truncated: Bool = false) {
        self.entries = entries
        self.truncated = truncated
    }

    /// Snapshots `root`, a trusted path. Relative paths in `exclude` are left
    /// out with their subtrees. Files larger than `maxHashBytes` get no hash
    /// and the note "too large to hash".
    public static func take(_ root: URL, exclude: Set<String> = [], maxEntries: Int = 100_000,
                            maxHashBytes: Int64 = 64 << 20) -> TreeSnapshot {
        take(base: root, relative: "", exclude: exclude, maxEntries: maxEntries, maxHashBytes: maxHashBytes)
    }

    /// Snapshots the folder `relative` under the trusted folder `base`, such
    /// as "home/project" under a workspace root: no part of `relative` is
    /// followed if it is a link, so a command that swapped one cannot point
    /// the snapshot elsewhere.
    public static func take(base: URL, relative: String, exclude: Set<String> = [], maxEntries: Int = 100_000,
                            maxHashBytes: Int64 = 64 << 20) -> TreeSnapshot {
        var entries: [Entry] = []
        var truncated = false
        FileWalker.walk(base: base.path, relative: relative, exclude: exclude) { item in
            guard entries.count < maxEntries else {
                truncated = true
                return false
            }
            if item.tooDeep { truncated = true }
            entries.append(entry(for: item, maxHashBytes: maxHashBytes))
            return true
        }
        return TreeSnapshot(entries: entries.sorted { $0.path < $1.path }, truncated: truncated)
    }

    static func entry(for item: FileWalker.Item, maxHashBytes: Int64) -> Entry {
        let format = item.info.st_mode & S_IFMT
        let mode = String(item.info.st_mode & 0o7777, radix: 8)
        let size = Int64(item.info.st_size)
        switch format {
        case S_IFREG:
            guard size <= maxHashBytes else {
                return Entry(path: item.relativePath, type: .file, size: size, mode: mode, sha256: nil, note: "too large to hash")
            }
            let hash = hashFile(in: item.parent, item.name)
            return Entry(path: item.relativePath, type: .file, size: size, mode: mode, sha256: hash,
                         note: hash == nil ? "unreadable" : nil)
        case S_IFDIR:
            return Entry(path: item.relativePath, type: .directory, size: 0, mode: mode, sha256: nil,
                         note: item.tooDeep ? "too deep" : item.listError == nil ? nil : "unlisted")
        case S_IFLNK:
            let target = linkTarget(in: item.parent, item.name)
            return Entry(path: item.relativePath, type: .symlink, size: size, mode: mode,
                         sha256: target.map { hex(SHA256.hash(data: Data($0.utf8))) }, linkTarget: target)
        case S_IFIFO:
            return Entry(path: item.relativePath, type: .fifo, size: 0, mode: mode, sha256: nil)
        case S_IFSOCK:
            return Entry(path: item.relativePath, type: .socket, size: 0, mode: mode, sha256: nil)
        default:
            return Entry(path: item.relativePath, type: .other, size: size, mode: mode, sha256: nil)
        }
    }

    /// SHA-256 of the regular file `name` in the open folder `folder`,
    /// opened without following a link or blocking.
    static func hashFile(in folder: Int32, _ name: String) -> String? {
        let fd = openat(folder, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        var hasher = SHA256()
        let chunk = 64 * 1024
        var buffer = [UInt8](repeating: 0, count: chunk)
        while true {
            let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, chunk) }
            if count < 0, errno == EINTR { continue }
            if count < 0 { return nil }
            if count == 0 { break }
            buffer.withUnsafeBytes { hasher.update(bufferPointer: UnsafeRawBufferPointer(rebasing: $0.prefix(count))) }
        }
        return hex(hasher.finalize())
    }

    /// The contents of the regular file `relative` under the trusted folder
    /// `base`, of at most `limit` bytes, as UTF-8 text, or nil for anything
    /// else (a link, a FIFO, a larger or binary file). No part of `relative`
    /// is followed if it is a link, so this is safe on a tree a command
    /// wrote, like ``take(base:relative:exclude:maxEntries:maxHashBytes:)``.
    public static func smallText(base: URL, relative: String, limit: Int = 4096) -> String? {
        guard !relative.isEmpty, let (folder, name) = FileWalker.openParent(base: base.path, relative: relative) else { return nil }
        defer { close(folder) }
        let fd = openat(folder, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size <= off_t(limit) else { return nil }
        var buffer = [UInt8](repeating: 0, count: limit + 1)
        var total = 0
        while total <= limit {
            let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress! + total, limit + 1 - total) }
            if count < 0, errno == EINTR { continue }
            if count <= 0 { break }
            total += count
        }
        guard total <= limit else { return nil }
        return String(bytes: buffer.prefix(total), encoding: .utf8)
    }

    /// The target text of the link `name` in the open folder `folder`.
    static func linkTarget(in folder: Int32, _ name: String) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
        let count = readlinkat(folder, name, &buffer, buffer.count - 1)
        guard count >= 0 else { return nil }
        return String(decoding: buffer.prefix(count).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    /// The entry at `path`, if any.
    public func entry(_ path: String) -> Entry? {
        entries.first { $0.path == path }
    }
}
