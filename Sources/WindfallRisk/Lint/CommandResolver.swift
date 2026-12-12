import Foundation

/// Checks whether a command word resolves to an executable on the search path.
struct CommandResolver: Sendable {
    /// Directories searched in order.
    let searchPath: [String]

    /// zsh builtins and reserved words. These never need to exist on disk.
    static let builtins: Set<String> = [
        ".", ":", "[", "[[", "]]", "alias", "autoload", "bg", "bindkey", "break", "builtin", "bye", "cd", "chdir",
        "command", "continue", "declare", "dirs", "disable", "disown", "echo", "emulate", "enable", "eval", "exec",
        "exit", "export", "false", "fc", "fg", "float", "functions", "getln", "getopts", "hash", "history",
        "integer", "jobs", "kill", "let", "limit", "local", "logout", "noglob", "nocorrect", "popd", "print",
        "printf", "pushd", "pushln", "pwd", "r", "read", "readonly", "rehash", "return", "sched", "set", "setopt",
        "shift", "source", "suspend", "test", "times", "trap", "true", "ttyctl", "type", "typeset", "ulimit",
        "umask", "unalias", "unfunction", "unhash", "unlimit", "unset", "unsetopt", "vared", "wait", "whence",
        "where", "which", "zcompile", "zle", "zmodload", "zparseopts", "zstyle", "time", "if", "then", "else",
        "elif", "fi", "for", "foreach", "while", "until", "do", "done", "case", "esac", "select", "function",
        "repeat", "coproc", "{", "}", "!", "-", "in",
    ]

    /// Uses `PATH` from the environment plus the Homebrew locations.
    static func fromEnvironment() -> CommandResolver {
        let env = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        var dirs = env.split(separator: ":").map(String.init)
        for extra in ["/opt/homebrew/bin", "/usr/local/bin"] where !dirs.contains(extra) {
            dirs.append(extra)
        }
        return CommandResolver(searchPath: dirs)
    }

    /// True when `word` is a builtin, an executable path, or found on the search path.
    func resolves(_ word: String) -> Bool {
        if Self.builtins.contains(word) { return true }
        let fm = FileManager.default
        if word.contains("/") {
            let path = (word as NSString).expandingTildeInPath
            return fm.isExecutableFile(atPath: path)
        }
        for dir in searchPath {
            let expanded = (dir as NSString).expandingTildeInPath
            if fm.isExecutableFile(atPath: expanded + "/" + word) { return true }
        }
        return false
    }
}

/// Where `xcrun` finds developer tools such as `simctl`, which are not on PATH.
enum DeveloperTools {
    /// The active developer folder and the standard install locations, in the
    /// order xcrun prefers them: `DEVELOPER_DIR`, the `xcode-select` link,
    /// Xcode in /Applications, then the Command Line Tools.
    static func developerFolders(environment: [String: String] = ProcessInfo.processInfo.environment) -> [String] {
        var folders: [String] = []
        if let dir = environment["DEVELOPER_DIR"], !dir.isEmpty { folders.append(dir) }
        if let link = try? FileManager.default.destinationOfSymbolicLink(atPath: "/var/db/xcode_select_link") {
            folders.append(link)
        }
        folders += ["/Applications/Xcode.app/Contents/Developer", "/Library/Developer/CommandLineTools"]
        var seen: Set<String> = []
        return folders.filter { seen.insert($0).inserted }
    }

    /// The tool folders inside each developer folder.
    static func searchPath(environment: [String: String] = ProcessInfo.processInfo.environment) -> [String] {
        developerFolders(environment: environment).flatMap { [$0 + "/usr/bin", $0 + "/Toolchains/XcodeDefault.xctoolchain/usr/bin"] }
    }

    /// A resolver for a command run by xcrun: the developer folders, then the normal search path.
    static func resolver(fallback: CommandResolver) -> CommandResolver {
        CommandResolver(searchPath: searchPath() + fallback.searchPath)
    }
}
