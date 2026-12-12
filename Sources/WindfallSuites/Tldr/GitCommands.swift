import Foundation
import WindfallKit

/// The git subcommands this Mac's git runs, for the tldr import's PATH step
/// (roadmap item 18).
///
/// The PATH lookup finds `/usr/bin/git` for every git example, but tldr also
/// documents add-ons such as git-lfs and git-extras (`git lfs`, `git changelog`)
/// that this git does not have. An example that runs one is dropped as a tool
/// that is not installed.
public enum GitCommands {
    /// The builtins and the commands in the exec path of `/usr/bin/git`, read once.
    /// Empty when git cannot be run, so every git example is then dropped.
    public static let installed: Set<String> = list()

    /// Runs `git --list-cmds=main,builtins` with only the system folders on PATH,
    /// so commands installed elsewhere (Homebrew, MacPorts) do not count.
    static func list(git: String = "/usr/bin/git",
                     environment: [String: String] = ProcessInfo.processInfo.environment) -> Set<String> {
        guard FileManager.default.isExecutableFile(atPath: git) else { return [] }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: git)
        process.arguments = ["--list-cmds=main,builtins"]
        var clean = ["PATH": TldrImport.systemPath.joined(separator: ":"), "HOME": NSHomeDirectory(), "LANG": "en_US.UTF-8"]
        if let developer = environment["DEVELOPER_DIR"] { clean["DEVELOPER_DIR"] = developer }
        process.environment = clean
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return []
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return [] }
        return Set(String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init))
    }

    /// The git subcommands `command` runs that `known` lacks, in order, each once.
    /// Commands inside `$(...)`, backticks and `<(...)` count; `git` with no
    /// subcommand (`git --version`) has nothing to check.
    public static func missing(in command: String, known: Set<String>) -> [String] {
        var names: [String] = []
        BaseCommands.collect(command, depth: 0, into: &names)
        var seen = Set<String>()
        return names.compactMap { name -> String? in
            let words = name.split(separator: " ")
            guard words.count >= 2, words[0] == "git" else { return nil }
            let subcommand = String(words[1])
            guard !known.contains(subcommand), seen.insert(subcommand).inserted else { return nil }
            return subcommand
        }
    }

    /// One "git <subcommand> is not installed" error per missing subcommand, the
    /// message the PATH lookup writes, so the import drops it at the PATH step.
    static func issues(for command: String, known: Set<String>) -> [ValidationIssue] {
        missing(in: command, known: known).map {
            ValidationIssue(severity: .error, message: "git \($0) is not installed",
                            fixHint: "it is not a command of this Mac's git (/usr/bin/git)")
        }
    }
}
