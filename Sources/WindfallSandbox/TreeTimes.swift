import Darwin
import Foundation

/// Sets file times on fixture trees, for graders that need deterministic
/// modification times (`ls -t`, `find -mtime`).
///
/// clonefile(2) keeps the times of files but gives every folder of the clone
/// the time of the clone, so a grader that clones a template sets the folder
/// times again with ``copyFolderTimes(from:to:)`` before the command runs.
public enum TreeTimes {
    public struct TimeError: Error, CustomStringConvertible {
        public var description: String
    }

    /// Sets the access and modification time of `path` to `date`. A symbolic
    /// link gets its own times; its target is never touched.
    public static func set(_ path: String, to date: Date) throws {
        let spec = timespec(date)
        var times = [spec, spec]
        guard utimensat(AT_FDCWD, path, &times, AT_SYMLINK_NOFOLLOW) == 0 else {
            throw TimeError(description: "cannot set the times of \(path): \(String(cString: strerror(errno)))")
        }
    }

    /// The modification time of `path` itself (a link is not followed), or nil.
    public static func modificationTime(_ path: String) -> Date? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9)
    }

    /// The modification time of every entry under `root` (the root itself as
    /// "."), by relative path, with nanoseconds. Links are not followed.
    public static func modificationTimes(_ root: URL, exclude: Set<String> = []) -> [String: Date] {
        var times: [String: Date] = [:]
        FileWalker.walk(root.path, exclude: exclude) { item in
            let time = item.info.st_mtimespec
            times[item.relativePath] = Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) / 1e9)
            return true
        }
        return times
    }

    /// Gives `date` to every entry under `root` (the root too) whose
    /// modification time lies in `window`, such as the entries a setup
    /// script made or changed while it ran. A time outside the window, set on
    /// purpose with `touch -t`, stays. Links get their own times. Returns the
    /// number of entries changed.
    @discardableResult
    public static func restamp(_ root: URL, changedIn window: ClosedRange<Date>, to date: Date) throws -> Int {
        var changed = 0
        var failure: String?
        let spec = timespec(date)
        FileWalker.walk(root.path) { item in
            let time = item.info.st_mtimespec
            let modified = Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) / 1e9)
            guard window.contains(modified) else { return true }
            // Through the folder the walk holds open, so a link is never followed.
            var times = [spec, spec]
            guard utimensat(item.parent, item.name, &times, AT_SYMLINK_NOFOLLOW) == 0 else {
                failure = "cannot set the times of \(item.absolutePath): \(String(cString: strerror(errno)))"
                return false
            }
            changed += 1
            return true
        }
        if let failure { throw TimeError(description: failure) }
        return changed
    }

    static func timespec(_ date: Date) -> Darwin.timespec {
        let seconds = date.timeIntervalSince1970.rounded(.down)
        let nanoseconds = Int((date.timeIntervalSince1970 - seconds) * 1_000_000_000)
        return Darwin.timespec(tv_sec: Int(seconds), tv_nsec: max(0, min(999_999_999, nanoseconds)))
    }

    /// Gives every folder under `clone` (the root too) the modification time
    /// of the folder at the same relative path under `template`. Links are
    /// never followed, and folders missing from either tree are skipped.
    public static func copyFolderTimes(from template: URL, to clone: URL) throws {
        var folders: [(relative: String, date: Date)] = []
        FileWalker.walk(template.path) { item in
            if (item.info.st_mode & S_IFMT) == S_IFDIR {
                let time = item.info.st_mtimespec
                folders.append((item.relativePath, Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) / 1e9)))
            }
            return true
        }
        for folder in folders {
            let path = folder.relative == "." ? clone.path : clone.path + "/" + folder.relative
            var info = stat()
            guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR else { continue }
            try set(path, to: folder.date)
        }
    }
}
