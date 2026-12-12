import Darwin
import Foundation

/// Folders with mode 0700 and files with mode 0600 for everything windfall
/// writes in its home folder (`WindfallDirectory`): personal history and its
/// lock, captured output, the prewarm lock and the shell tip marker. Other
/// local accounts can list the top of a macOS home folder, so these must not
/// be readable by them.
///
/// Which folders windfall changes the mode of:
///
/// - a folder it creates, the home and any missing folder above it
///   included, which it makes 0700;
/// - its own folders inside the home, `capture/` and the session folders,
///   from which `makeFolder` takes group and other bits away;
/// - the home itself only when it is called `.windfall`: the default
///   `~/.windfall`, or a `WINDFALL_HOME` that ends in `/.windfall`.
///
/// Tightening only ever takes bits away: a home you made read-only stays
/// read-only, and the write fails. Any other existing folder that
/// `WINDFALL_HOME` names, such as your home folder or a project, keeps its
/// mode. The files windfall writes in it are 0600 all the same. An extended
/// ACL that allows access is removed from what windfall creates or tightens,
/// since a mode does not stop it. Nothing here follows a symbolic link to
/// change a mode or to write a file.
public enum PrivateFiles {
    /// The mode of a folder windfall keeps to itself.
    public static let folderMode: mode_t = 0o700
    /// The mode of every file windfall writes in its home.
    public static let fileMode: mode_t = 0o600
    /// The name of a home folder that is windfall's own, see `isWindfallsOwn`.
    public static let homeName = ".windfall"

    /// True when windfall may tighten `home` as its own: the folder is called `.windfall`.
    public static func isWindfallsOwn(home: URL) -> Bool {
        home.standardizedFileURL.lastPathComponent == homeName
    }

    /// Makes windfall's home ready for a write.
    ///
    /// A missing home is created with mode 0700, and so is every missing
    /// folder above it. An existing real folder that `isWindfallsOwn` says is
    /// windfall's, and that you own, loses its group and other bits; any
    /// other keeps its mode. A home that is a symbolic link to a folder is
    /// used as it is and never changed. Throws when the path exists and is
    /// not a folder.
    public static func prepareHome(_ url: URL) throws {
        let path = url.path
        var info = stat()
        if lstat(path, &info) != 0 {
            guard errno == ENOENT else { throw PrivateFileError.cannotWrite(path, lastError) }
            try createParents(of: url)
            if mkdir(path, folderMode) == 0 {
                // Made just now, so it is windfall's whatever its name.
                makeExact(folder: path)
                return
            }
            guard errno == EEXIST, lstat(path, &info) == 0 else { throw PrivateFileError.cannotWrite(path, lastError) }
        }
        switch info.st_mode & S_IFMT {
        case S_IFDIR:
            if isWindfallsOwn(home: url), info.st_uid == getuid() {
                // Best effort: the files inside are 0600 even when this fails.
                _ = tighten(folder: path, info)
            }
        case S_IFLNK:
            var target = stat()
            guard stat(path, &target) == 0, target.st_mode & S_IFMT == S_IFDIR else { throw PrivateFileError.notAFolder(path) }
        default:
            throw PrivateFileError.notAFolder(path)
        }
    }

    /// Tightens an existing home as `prepareHome` would, without creating
    /// anything: for read paths, so a home an older version made with the
    /// default modes is fixed before the next write.
    public static func tightenHome(_ url: URL) {
        var info = stat()
        guard isWindfallsOwn(home: url), lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              info.st_uid == getuid() else { return }
        _ = tighten(folder: url.path, info)
    }

    /// Makes `url` one of windfall's own folders: creates it with mode 0700
    /// (and every missing folder above it), or takes group and other bits
    /// away from an existing one. Throws for a symbolic link, for anything
    /// else that is not a folder, and for a folder whose mode cannot be set.
    public static func makeFolder(_ url: URL) throws {
        let path = url.path
        var info = stat()
        if lstat(path, &info) != 0 {
            guard errno == ENOENT else { throw PrivateFileError.cannotWrite(path, lastError) }
            try createParents(of: url)
            if mkdir(path, folderMode) == 0 {
                makeExact(folder: path)
                return
            }
            guard errno == EEXIST, lstat(path, &info) == 0 else { throw PrivateFileError.cannotWrite(path, lastError) }
        }
        guard info.st_mode & S_IFMT == S_IFDIR else { throw PrivateFileError.notAFolder(path) }
        guard tighten(folder: path, info) else { throw PrivateFileError.cannotWrite(path, lastError) }
    }

    /// The temporary copy of `name` while `write` writes it: one per process.
    public static func temporaryName(for name: String) -> String {
        ".\(name).\(getpid()).tmp"
    }

    /// Writes `data` to a new file with mode 0600 next to `url`, opened with
    /// `O_CREAT|O_EXCL|O_NOFOLLOW`, then renames it over `url`. A reader never
    /// sees half a file, an older file's wider mode goes with it, an ACL it
    /// inherited that allows access is removed, and a symbolic link at `url`
    /// is replaced, not written through.
    public static func write(_ data: Data, to url: URL) throws {
        let temporary = url.deletingLastPathComponent().appendingPathComponent(temporaryName(for: url.lastPathComponent)).path
        unlink(temporary)
        let fd = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, fileMode)
        guard fd >= 0 else { throw PrivateFileError.cannotWrite(temporary, lastError) }
        // The umask can only take bits away; set the mode exactly.
        var ok = fchmod(fd, fileMode) == 0 && removeGrantingACL(fd: fd)
        data.withUnsafeBytes { buffer in
            var offset = 0
            while ok, offset < buffer.count {
                let n = Darwin.write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                if n < 0, errno == EINTR { continue }
                if n <= 0 { ok = false; return }
                offset += n
            }
        }
        close(fd)
        guard ok, rename(temporary, url.path) == 0 else {
            let reason = lastError
            unlink(temporary)
            throw PrivateFileError.cannotWrite(url.path, reason)
        }
    }

    /// Takes group and other bits, and an ACL that allows access, away from
    /// the file at `url` when it is a regular file of yours with no other
    /// name (one link). For a file an older version wrote with a wider mode,
    /// on a path that reads it. A link, someone else's file or a missing one
    /// is left alone.
    public static func tighten(file url: URL) {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, isPlainFileOfYours(info) else { return }
        if info.st_mode & 0o077 != 0 { fchmod(fd, info.st_mode & 0o700) }
        _ = removeGrantingACL(fd: fd)
    }

    /// True for a regular file you own that has exactly one name: a hard link
    /// at a windfall path would make windfall change another file of yours.
    public static func isPlainFileOfYours(_ info: stat) -> Bool {
        info.st_mode & S_IFMT == S_IFREG && info.st_uid == getuid() && info.st_nlink == 1
    }

    // MARK: - Locks

    /// An exclusive `flock` on a lock file windfall keeps next to a file it
    /// rewrites, such as `history.jsonl.lock`. Let go with `release`.
    public final class Lock {
        private var fd: Int32

        fileprivate init(fd: Int32) { self.fd = fd }

        deinit { release() }

        /// Lets go of the lock. Safe to call more than once.
        public func release() {
            guard fd >= 0 else { return }
            flock(fd, LOCK_UN)
            close(fd)
            fd = -1
        }
    }

    /// Opens or creates the lock file at `url` with mode 0600 and waits for
    /// an exclusive lock on it. The file must be a regular file of yours
    /// with one name: a symbolic link, a hard link or anything else is refused.
    public static func lock(_ url: URL) throws -> Lock {
        let path = url.path
        let fd = open(path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, fileMode)
        guard fd >= 0 else { throw PrivateFileError.cannotWrite(path, lastError) }
        var info = stat()
        guard fstat(fd, &info) == 0, isPlainFileOfYours(info) else {
            close(fd)
            throw PrivateFileError.notWindfalls(path)
        }
        if info.st_mode & 0o777 != fileMode { fchmod(fd, fileMode) }
        _ = removeGrantingACL(fd: fd)
        while flock(fd, LOCK_EX) != 0 {
            guard errno == EINTR else {
                let reason = lastError
                close(fd)
                throw PrivateFileError.cannotWrite(path, reason)
            }
        }
        return Lock(fd: fd)
    }

    // MARK: - ACLs

    /// True when the extended ACL at `path` (not followed if it is a link)
    /// has an entry that allows access.
    public static func hasGrantingACL(path: String) -> Bool {
        guard let acl = acl_get_link_np(path, ACL_TYPE_EXTENDED) else { return false }
        defer { acl_free(UnsafeMutableRawPointer(acl)) }
        return allows(acl)
    }

    /// Removes the extended ACL of the open file `fd` when it has an entry
    /// that allows access. False when it could not be removed.
    public static func removeGrantingACL(fd: Int32) -> Bool {
        guard let acl = acl_get_fd_np(fd, ACL_TYPE_EXTENDED) else { return true }
        defer { acl_free(UnsafeMutableRawPointer(acl)) }
        guard allows(acl), let empty = acl_init(0) else { return true }
        defer { acl_free(UnsafeMutableRawPointer(empty)) }
        return acl_set_fd_np(fd, empty, ACL_TYPE_EXTENDED) == 0
    }

    /// The same for `path`, never through a symbolic link.
    @discardableResult
    static func removeGrantingACL(path: String) -> Bool {
        guard let acl = acl_get_link_np(path, ACL_TYPE_EXTENDED) else { return true }
        defer { acl_free(UnsafeMutableRawPointer(acl)) }
        guard allows(acl), let empty = acl_init(0) else { return true }
        defer { acl_free(UnsafeMutableRawPointer(empty)) }
        return acl_set_link_np(path, ACL_TYPE_EXTENDED, empty) == 0
    }

    private static func allows(_ acl: acl_t) -> Bool {
        var entry: acl_entry_t?
        var which = ACL_FIRST_ENTRY.rawValue
        while acl_get_entry(acl, which, &entry) == 0 {
            var tag = acl_tag_t(0)
            if acl_get_tag_type(entry, &tag) == 0, tag == ACL_EXTENDED_ALLOW { return true }
            which = ACL_NEXT_ENTRY.rawValue
        }
        return false
    }

    // MARK: - Folders

    /// Sets a folder windfall just made to exactly 0700, whatever the umask
    /// cut, and removes an ACL it inherited that allows access.
    private static func makeExact(folder path: String) {
        _ = fchmodat(AT_FDCWD, path, folderMode, AT_SYMLINK_NOFOLLOW)
        removeGrantingACL(path: path)
    }

    /// Takes group and other bits and an ACL that allows access away from an
    /// existing folder, never adding a bit. False when the mode could not be set.
    private static func tighten(folder path: String, _ info: stat) -> Bool {
        if info.st_mode & 0o077 != 0 {
            // AT_SYMLINK_NOFOLLOW: a folder swapped for a link since the lstat changes the link, not its target.
            guard fchmodat(AT_FDCWD, path, info.st_mode & 0o700, AT_SYMLINK_NOFOLLOW) == 0 else { return false }
        }
        removeGrantingACL(path: path)
        return true
    }

    /// Creates every missing folder above `url` with mode 0700, as for the
    /// home itself: a folder any account could write to would let it swap
    /// the home for a link.
    private static func createParents(of url: URL) throws {
        let parent = url.deletingLastPathComponent()
        guard parent.path != url.path, !parent.path.isEmpty else { return }
        var info = stat()
        if lstat(parent.path, &info) == 0 { return }
        guard errno == ENOENT else { throw PrivateFileError.cannotWrite(parent.path, lastError) }
        try createParents(of: parent)
        if mkdir(parent.path, folderMode) == 0 {
            makeExact(folder: parent.path)
        } else if errno != EEXIST {
            throw PrivateFileError.cannotWrite(parent.path, lastError)
        }
    }

    private static var lastError: String { String(cString: strerror(errno)) }
}

/// Why a private folder or file could not be written.
public enum PrivateFileError: Error, LocalizedError, Equatable {
    case notAFolder(String)
    case cannotWrite(String, String)
    /// The path holds something windfall did not make, so windfall leaves it alone.
    case notWindfalls(String)

    public var errorDescription: String? {
        switch self {
        case .notAFolder(let path): "\(path) is not a folder"
        case .cannotWrite(let path, let reason): "cannot write \(path): \(reason)"
        case .notWindfalls(let path): "\(path) holds files windfall did not write, so windfall leaves it alone"
        }
    }
}
