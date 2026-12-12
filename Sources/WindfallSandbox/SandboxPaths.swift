import Darwin
import Foundation

/// Path facts the profile needs: real paths, the user's real home and the
/// developer tools that git and the other xcrun shims run.
public enum SandboxPaths {
    /// `path` with every symbolic link resolved, or nil when it does not exist.
    /// The sandbox matches resolved paths, and `/tmp`, `/var` and `/etc` are links.
    public static func realPath(_ path: String) -> String? {
        guard let resolved = Darwin.realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// The account's home folder from the user database, resolved. `$HOME` is
    /// not used: a caller with a temporary HOME still gets the real one denied.
    public static func userHome() -> String {
        if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir {
            let path = String(cString: dir)
            return realPath(path) ?? path
        }
        return realPath(NSHomeDirectory()) ?? NSHomeDirectory()
    }

    /// True when `path` is `folder` or inside it. Both should be real paths.
    public static func isInside(_ path: String, _ folder: String) -> Bool {
        let base = folder.hasSuffix("/") ? String(folder.dropLast()) : folder
        return path == base || path.hasPrefix(base + "/")
    }

    /// The developer tools the sandboxed command uses for git, and the folder
    /// the profile opens for reading and exec.
    public struct DeveloperTools: Sendable, Equatable, Codable {
        /// The value of DEVELOPER_DIR for the command, or nil when none was found.
        public var developerDirectory: String?
        /// The folder the profile allows: the Command Line Tools folder, or the
        /// whole Xcode.app for an Xcode developer folder.
        public var root: String
        /// True when `root` is an Xcode.app.
        public var isXcode: Bool

        public init(developerDirectory: String?, root: String, isXcode: Bool) {
            self.developerDirectory = developerDirectory
            self.root = root
            self.isXcode = isXcode
        }
    }

    static let commandLineTools = "/Library/Developer/CommandLineTools"

    /// Prefers the Command Line Tools: their git runs alone, while the xcrun
    /// shim in front of an Xcode git also starts xcodebuild, which reads much
    /// more of the system and prints warnings in the sandbox. Falls back to
    /// the selected Xcode (`/var/select/developer_dir`), then to nothing, in
    /// which case git fails with "no developer tools were found".
    public static func developerTools(fileManager: FileManager = .default) -> DeveloperTools {
        if fileManager.isExecutableFile(atPath: commandLineTools + "/usr/bin/git"),
           let root = realPath(commandLineTools) {
            return DeveloperTools(developerDirectory: root, root: root, isXcode: false)
        }
        for link in ["/private/var/select/developer_dir", "/private/var/db/xcode_select_link"] {
            guard let target = realPath(link), fileManager.isExecutableFile(atPath: target + "/usr/bin/git") else { continue }
            if let range = target.range(of: ".app/Contents/Developer", options: .backwards) {
                return DeveloperTools(developerDirectory: target, root: String(target[..<range.lowerBound]) + ".app", isXcode: true)
            }
            return DeveloperTools(developerDirectory: target, root: target, isXcode: false)
        }
        return DeveloperTools(developerDirectory: nil, root: commandLineTools, isXcode: false)
    }
}
