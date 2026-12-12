import Darwin
import Foundation

/// Walks a folder tree through folder descriptors, never following a
/// symbolic link, so a command that swaps a folder for a link while the walk
/// runs cannot lead it out of the tree.
///
/// Every entry is reached as a name in a folder the walk holds open: it is
/// statted with `fstatat(AT_SYMLINK_NOFOLLOW)`, a folder is opened with
/// `O_NOFOLLOW`, and readers (``TreeSnapshot``) open files through the same
/// descriptor. No path is resolved below the walk's trusted base, so a link
/// can only ever be seen as a link. A walk holds one descriptor per level and
/// goes at most ``maxDepth`` levels down.
enum FileWalker {
    /// One visited item. `parent` stays open only while `visit` runs.
    struct Item {
        /// Path relative to the root, "." for the root itself.
        var relativePath: String
        /// For messages only; never resolve it again.
        var absolutePath: String
        var info: stat
        /// Set for a folder that could not be listed.
        var listError: Int32?
        /// The folder holding the entry, open while `visit` runs.
        var parent: Int32
        /// The entry's name in `parent`.
        var name: String
        /// Set for a folder at ``FileWalker/maxDepth`` whose contents were not walked.
        var tooDeep = false
    }

    /// Levels below the root the walk descends; a folder deeper than this is
    /// visited but not listed (``Item/tooDeep``). Bounds the descriptors a
    /// walk holds open.
    static let maxDepth = 96

    /// Visits the root and everything under it in sorted path order, depth first.
    ///
    /// - Parameters:
    ///   - base: a trusted folder: links in its own path are followed, so
    ///     pass one the command cannot write, such as the workspace root.
    ///   - relative: the root of the walk below `base` ("home/project"), each
    ///     part opened without following links; empty to walk `base` itself,
    ///     which then counts as an entry of its parent folder.
    ///   - exclude: relative paths whose subtrees are skipped (the entry itself too).
    /// - Returns: false when it stopped early because `visit` returned false.
    @discardableResult
    static func walk(base: String, relative: String = "", exclude: Set<String> = [], visit: (Item) -> Bool) -> Bool {
        guard let (parent, name) = openParent(base: base, relative: relative) else { return true }
        defer { close(parent) }
        let root = relative.isEmpty ? base : base + "/" + relative
        return walk(parent: parent, name: name, relative: ".", absolute: root, depth: 0, exclude: exclude, visit: visit)
    }

    /// ``walk(base:relative:exclude:visit:)`` of `root` itself.
    @discardableResult
    static func walk(_ root: String, exclude: Set<String> = [], visit: (Item) -> Bool) -> Bool {
        walk(base: root, relative: "", exclude: exclude, visit: visit)
    }

    private static func walk(parent: Int32, name: String, relative: String, absolute: String, depth: Int,
                             exclude: Set<String>, visit: (Item) -> Bool) -> Bool {
        var info = stat()
        guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return true }
        guard (info.st_mode & S_IFMT) == S_IFDIR else {
            return visit(Item(relativePath: relative, absolutePath: absolute, info: info, listError: nil, parent: parent, name: name))
        }
        guard depth < maxDepth else {
            return visit(Item(relativePath: relative, absolutePath: absolute, info: info, listError: nil, parent: parent,
                              name: name, tooDeep: true))
        }
        let folder = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        var names: [String] = []
        var listError: Int32?
        if folder < 0 {
            listError = errno
        } else {
            // The folder actually opened: if the entry changed since fstatat, describe what was listed.
            var opened = stat()
            if fstat(folder, &opened) == 0 { info = opened }
            if let listed = self.names(in: folder) { names = listed.sorted() } else { listError = errno }
        }
        defer { if folder >= 0 { close(folder) } }
        guard visit(Item(relativePath: relative, absolutePath: absolute, info: info, listError: listError, parent: parent, name: name)) else {
            return false
        }
        guard folder >= 0 else { return true }
        for child in names {
            let childRelative = relative == "." ? child : relative + "/" + child
            if exclude.contains(childRelative) { continue }
            guard walk(parent: folder, name: child, relative: childRelative, absolute: absolute + "/" + child, depth: depth + 1,
                       exclude: exclude, visit: visit) else {
                return false
            }
        }
        return true
    }

    /// The names in the open folder `folder`, without "." and "..", or nil
    /// when it cannot be read. `folder` stays open.
    static func names(in folder: Int32) -> [String]? {
        let copy = dup(folder)
        guard copy >= 0 else { return nil }
        guard let stream = fdopendir(copy) else {
            close(copy)
            return nil
        }
        defer { closedir(stream) }
        // fdopendir reads from the descriptor's offset, which dup shares.
        rewinddir(stream)
        var names: [String] = []
        while let entry = readdir(stream) {
            let length = Int(entry.pointee.d_namlen)
            let name = withUnsafeBytes(of: entry.pointee.d_name) { raw in
                String(decoding: raw.prefix(length), as: UTF8.self)
            }
            if name != "." && name != ".." { names.append(name) }
        }
        return names
    }

    /// Opens the folder that holds the root of a walk and returns it with
    /// the root's name in it. `base` is opened as given; each part of
    /// `relative` but the last is opened with `O_NOFOLLOW`.
    static func openParent(base: String, relative: String) -> (Int32, String)? {
        var parts = relative.split(separator: "/").map(String.init)
        var start = base
        if parts.isEmpty {
            let url = URL(fileURLWithPath: base)
            start = url.deletingLastPathComponent().path
            parts = [url.lastPathComponent]
        }
        var folder = open(start, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard folder >= 0 else { return nil }
        for part in parts.dropLast() {
            let next = openat(folder, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            close(folder)
            guard next >= 0 else { return nil }
            folder = next
        }
        return (folder, parts[parts.count - 1])
    }

    /// Bytes and entries under the roots (each `relative` to `base`), stopping
    /// once either passes its limit. A tree deeper than ``maxDepth`` counts
    /// as over both limits, since what lies below it was not counted.
    static func usage(base: String, _ roots: [String], byteLimit: Int64, entryLimit: Int) -> (bytes: Int64, entries: Int) {
        var bytes: Int64 = 0
        var entries = 0
        for root in roots {
            let finished = walk(base: base, relative: root) { item in
                entries += 1
                // Allocated blocks, so a sparse file counts what it really uses.
                bytes += Int64(item.info.st_blocks) * 512
                if item.tooDeep {
                    bytes = max(bytes, byteLimit + 1)
                    entries = max(entries, entryLimit + 1)
                }
                return bytes <= byteLimit && entries <= entryLimit
            }
            if !finished { break }
        }
        return (bytes, entries)
    }
}
