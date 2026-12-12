import Foundation

/// Where windfall keeps its config and history. Everything windfall writes
/// there goes through `PrivateFiles`: the folder 0700 when it is windfall's
/// own, every file 0600.
public enum WindfallDirectory {
    /// Environment variable that names the folder directly, e.g. for tests.
    public static let overrideEnvironmentKey = "WINDFALL_HOME"

    /// `$WINDFALL_HOME` when set, else `$HOME/.windfall`. `HOME` is read from the
    /// environment first so a temporary HOME is honoured; the account's home
    /// folder is the fallback.
    public static func url(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let override = environment[overrideEnvironmentKey], !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
        }
        let home: URL
        if let path = environment["HOME"], !path.isEmpty {
            home = URL(fileURLWithPath: path, isDirectory: true)
        } else {
            home = FileManager.default.homeDirectoryForCurrentUser
        }
        return home.appendingPathComponent(".windfall", isDirectory: true)
    }
}
