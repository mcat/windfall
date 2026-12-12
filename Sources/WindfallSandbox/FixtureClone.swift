import Darwin
import Foundation
import WindfallSandboxSPI

/// Copies and removes fixture folders.
public enum FixtureClone {
    public struct CloneError: Error, CustomStringConvertible {
        public var description: String
    }

    /// Makes `destination` an APFS clone of the folder `source`, the way `cp -c`
    /// does: clonefile(2) clones the whole tree at once, sharing blocks until
    /// either copy is written, so each run starts from an identical, cheap copy.
    /// Falls back to a plain copy on a volume without clones.
    /// `destination` must not exist; its parent must.
    public static func clone(_ source: URL, to destination: URL) throws {
        if clonefile(source.path, destination.path, UInt32(CLONE_NOFOLLOW | CLONE_NOOWNERCOPY)) == 0 { return }
        let code = errno
        guard code == ENOTSUP || code == EXDEV else {
            throw CloneError(description: "cannot clone \(source.path): \(String(cString: strerror(code)))")
        }
        try FileManager.default.copyItem(at: source, to: destination)
    }

    /// Removes the tree at `url` even after a command made it hard to remove
    /// (file flags such as `uchg`, access control lists, folders without
    /// access for the owner), and even while a process of the command still
    /// renames and relinks things in it.
    ///
    /// Only `url` itself is resolved as a path, and only paths with a
    /// component that starts with `marker` are accepted, so a wrong path
    /// cannot delete anything else. Below it, every entry is reached as a
    /// name in a folder held open, as ``FileWalker`` reads them: flags and
    /// access lists are cleared with setattrlistat(FSOPT_NOFOLLOW), modes
    /// with fchmodat(AT_SYMLINK_NOFOLLOW), and entries go with unlinkat.
    /// None of these follows a link, so a folder swapped for a link to
    /// somewhere else is removed as the link, and nothing outside the tree is
    /// touched. A folder more than ``Remover/hoistDepth`` levels down is
    /// first moved up into the root, so a deep tree needs few descriptors.
    ///
    /// Throws when something is left, naming the first entries that are.
    public static func removeTree(_ url: URL, marker: String = SandboxWorkspace.folderPrefix) throws {
        let path = url.standardizedFileURL.path
        guard path.split(separator: "/").contains(where: { $0.hasPrefix(marker) }) else {
            throw CloneError(description: "refusing to remove \(path): it is not a windfall sandbox folder")
        }
        let target = URL(fileURLWithPath: path)
        let parent = open(target.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard parent >= 0 else {
            if errno == ENOENT { return }
            throw CloneError(description: "cannot open the folder above \(path): \(String(cString: strerror(errno)))")
        }
        defer { close(parent) }
        var remover = Remover()
        remover.remove(target.lastPathComponent, in: parent, path: path, depth: 0)
        guard remover.problems.isEmpty else {
            throw CloneError(description: "could not remove all of \(path): " + remover.problems.prefix(3).joined(separator: "; ")
                             + (remover.problems.count > 3 ? " and \(remover.problems.count - 3) more" : ""))
        }
    }

    /// One removal and what went wrong in it.
    struct Remover {
        var problems: [String] = []
        /// The root folder of the removal, open, once it is known to be a folder.
        var top: Int32 = -1
        /// Names of folders moved into ``top`` from deep inside the tree.
        var hoisted: [String] = []
        /// Levels below which a folder is moved up into the root instead of
        /// descended into, so a deep tree never needs more than this many
        /// open descriptors.
        static let hoistDepth = 64

        mutating func remove(_ name: String, in folder: Int32, path: String, depth: Int) {
            // A command still running could swap the entry between two calls;
            // each round starts again from what is there now.
            for _ in 0..<8 {
                var info = stat()
                guard fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                    if errno != ENOENT { problems.append("\(path): \(String(cString: strerror(errno)))") }
                    return
                }
                guard (info.st_mode & S_IFMT) == S_IFDIR else {
                    if unlinkat(folder, name, 0) == 0 || errno == ENOENT { return }
                    unprotect(name, in: folder, info: info, isFolder: false)
                    if unlinkat(folder, name, 0) == 0 || errno == ENOENT { return }
                    continue
                }
                if depth >= Self.hoistDepth, hoist(name, from: folder) { return }
                unprotect(name, in: folder, info: info, isFolder: true)
                let child = openat(folder, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard child >= 0 else {
                    // ENOTDIR or ELOOP: no longer a folder. Look again.
                    if errno == ENOTDIR || errno == ELOOP { continue }
                    if errno != ENOENT { problems.append("\(path): \(String(cString: strerror(errno)))") }
                    return
                }
                let isTop = top < 0
                if isTop { top = child }
                for entry in FileWalker.names(in: child) ?? [] {
                    remove(entry, in: child, path: path + "/" + entry, depth: depth + 1)
                }
                if isTop {
                    // Hoisted folders are entries of the root; removing one may hoist more.
                    while let next = hoisted.popLast() {
                        remove(next, in: child, path: path + "/" + next, depth: 1)
                    }
                    top = -1
                }
                close(child)
                if unlinkat(folder, name, AT_REMOVEDIR) == 0 || errno == ENOENT { return }
                // ENOTEMPTY: something was added meanwhile. ENOTDIR: swapped. Go again.
            }
            var info = stat()
            if fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0 {
                problems.append("\(path): still there after 8 attempts")
            }
        }

        /// Clears what keeps the entry `name` from being removed or, for a
        /// folder, listed and emptied: its access control list, its flags
        /// and, for a folder, missing owner access. Never follows a link.
        func unprotect(_ name: String, in folder: Int32, info: stat, isFolder: Bool) {
            // Each can block the other: uchg refuses a new ACL, and an ACL that
            // denies writesecurity refuses chflags. The owner can always drop
            // the ACL once the flags are gone, so: list, flags, list again.
            let aclRemoved = windfall_remove_acl_at(folder, name) == 0
            if info.st_flags != 0 { _ = windfall_clear_flags_at(folder, name) }
            if !aclRemoved { _ = windfall_remove_acl_at(folder, name) }
            if isFolder, (info.st_mode & S_IRWXU) != S_IRWXU {
                _ = fchmodat(folder, name, (info.st_mode & 0o7777) | S_IRWXU, AT_SYMLINK_NOFOLLOW)
            }
        }

        /// Moves the deep folder `name` into the root folder of the removal
        /// under a fresh name, to be removed from there. renameat renames the
        /// entry itself, never what a link points to.
        mutating func hoist(_ name: String, from folder: Int32) -> Bool {
            guard top >= 0 else { return false }
            let newName = "hoisted-" + UUID().uuidString.prefix(12).lowercased()
            guard renameat(folder, name, top, newName) == 0 else { return false }
            hoisted.append(newName)
            return true
        }
    }
}
