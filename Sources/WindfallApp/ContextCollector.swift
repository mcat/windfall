import Foundation
import WindfallKit

/// Gathers what windfall knows about the user's terminal when a request arrives.
public struct ContextCollector: Sendable {
    /// Git state of a directory: branch name and whether the work tree is dirty.
    public struct GitState: Sendable, Hashable {
        public var branch: String
        public var dirty: Bool

        public init(branch: String, dirty: Bool) {
            self.branch = branch
            self.dirty = dirty
        }
    }

    /// Most cwd entries kept in the listing.
    public static let listingLimit = 20
    /// Hidden files are listed only when the directory has fewer visible entries than this.
    public static let fewEntries = 5

    var environment: [String: String]
    var gitProbe: @Sendable (String) -> GitState?
    var listDirectory: @Sendable (String) -> [String]
    var readStdin: @Sendable () -> String?

    /// A collector that reads the real process environment, git, the file system and stdin.
    public init() {
        self.init(
            environment: ProcessInfo.processInfo.environment,
            gitProbe: ContextCollector.probeGit,
            listDirectory: ContextCollector.listEntries,
            readStdin: ContextCollector.readPipedStdin
        )
    }

    /// A collector with every input injected, for tests.
    public init(
        environment: [String: String],
        gitProbe: @escaping @Sendable (String) -> GitState?,
        listDirectory: @escaping @Sendable (String) -> [String],
        readStdin: @escaping @Sendable () -> String?
    ) {
        self.environment = environment
        self.gitProbe = gitProbe
        self.listDirectory = listDirectory
        self.readStdin = readStdin
    }

    /// Builds the context for `cwd`. Set `includeStdin` to false in widget mode,
    /// where stdin belongs to the line editor.
    public func collect(cwd: String = FileManager.default.currentDirectoryPath, includeStdin: Bool = true) -> ShellContext {
        let git = gitProbe(cwd)
        let status = environment["WINDFALL_LAST_STATUS"].flatMap { Int32($0.trimmingCharacters(in: .whitespaces)) }
        let lastCommand = environment["WINDFALL_LAST_COMMAND"].flatMap { $0.isEmpty ? nil : $0 }
        return ShellContext(
            cwd: cwd,
            shell: environment["SHELL"] ?? "/bin/zsh",
            osVersion: Self.osVersion(),
            gitBranch: git?.branch,
            gitDirty: git?.dirty,
            dirListing: Self.summarizeListing(listDirectory(cwd)),
            lastCommand: lastCommand,
            lastExitStatus: status,
            stdinExcerpt: includeStdin ? readStdin().flatMap { StdinExcerpt.make($0) } : nil
        )
    }

    /// Sorts entries (directories already end in "/"), drops hidden ones unless
    /// the directory is nearly empty, and keeps at most `listingLimit`, adding
    /// a "(N more)" marker when entries were cut.
    public static func summarizeListing(_ entries: [String], limit: Int = listingLimit) -> [String] {
        let sorted = entries.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let visible = sorted.filter { !$0.hasPrefix(".") }
        let chosen = visible.count < fewEntries ? sorted : visible
        guard chosen.count > limit else { return chosen }
        return Array(chosen.prefix(limit)) + ["(\(chosen.count - limit) more)"]
    }

    /// The OS name and version, e.g. "macOS 27.2.0".
    public static func osVersion() -> String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    // MARK: - Real probes

    /// Branch and dirty flag via git, or nil when `cwd` is not in a repository.
    /// Short timeouts keep the prompt fast; a slow status reads as clean.
    public static func probeGit(_ cwd: String) -> GitState? {
        probeGit(cwd, environment: nil, headTimeout: 0.5, statusTimeout: 0.8)?.state
    }

    /// The probe with its inputs explicit, for callers that need a fixed answer
    /// (the eval). `statusTimedOut` is true when `git status` did not finish,
    /// in which case `state.dirty` is false without having been checked.
    public static func probeGit(
        _ cwd: String, environment: [String: String]?, headTimeout: TimeInterval, statusTimeout: TimeInterval
    ) -> (state: GitState, statusTimedOut: Bool)? {
        let git = "/usr/bin/git"
        guard let head = ProcessCapture.run(git, ["-C", cwd, "rev-parse", "--abbrev-ref", "HEAD"],
                                            timeout: headTimeout, environment: environment),
              head.status == 0 else { return nil }
        let branch = head.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !branch.isEmpty else { return nil }
        let status = ProcessCapture.run(git, ["-C", cwd, "status", "--porcelain"], timeout: statusTimeout, environment: environment)
        let dirty = status.map { !$0.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
        return (GitState(branch: branch, dirty: dirty), status == nil)
    }

    /// Entry names in `path`, with directories suffixed "/".
    public static func listEntries(_ path: String) -> [String] {
        let url = URL(fileURLWithPath: path)
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isDirectoryKey], options: []
        ) else { return [] }
        return urls.map { entry in
            let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            return entry.lastPathComponent + (isDir ? "/" : "")
        }
    }

    /// Text piped into stdin, or nil when stdin is a terminal. Long input keeps
    /// only its first and last 64 KB, which is all the excerpt can use.
    public static func readPipedStdin() -> String? {
        guard isatty(STDIN_FILENO) == 0 else { return nil }
        let keep = 64 << 10
        var head = Data()
        var tail = Data()
        var skipped = false
        while let chunk = try? FileHandle.standardInput.read(upToCount: 16 << 10), !chunk.isEmpty {
            if head.count < keep {
                let room = keep - head.count
                head.append(chunk.prefix(room))
                tail.append(chunk.dropFirst(room))
            } else {
                tail.append(chunk)
            }
            if tail.count > keep * 2 {
                tail = tail.suffix(keep)
                skipped = true
            }
        }
        if tail.count > keep { tail = tail.suffix(keep); skipped = true }
        guard !head.isEmpty else { return nil }
        let gap = skipped ? "\n" : ""
        return String(decoding: head, as: UTF8.self) + gap + String(decoding: tail, as: UTF8.self)
    }
}
