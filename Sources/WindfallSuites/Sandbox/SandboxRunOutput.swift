import Foundation
import WindfallSandbox

/// The JSON `windfall suite sandbox run` prints.
struct SandboxRunOutput: Encodable {
    /// A diff with its path lists up front.
    struct Changes: Encodable {
        var added: [String]
        var removed: [String]
        var modified: [String]
        /// True when a snapshot hit its entry limit, so changes may be missing.
        var incomplete: Bool
        /// Every change with the entries before and after (type, size, mode, sha256).
        var changes: [TreeDiff.Change]

        init(_ diff: TreeDiff) {
            added = diff.added
            removed = diff.removed
            modified = diff.modified
            incomplete = diff.incomplete
            changes = diff.changes
        }
    }

    var fixture: String
    var variant: String
    var command: String
    var exitCode: Int32?
    var signal: Int32?
    var status: Int32
    var timedOut: Bool
    var diskLimitExceeded: Bool
    var durationSeconds: Double
    var stdout: CapturedOutput
    var stderr: CapturedOutput
    /// Changes in the fixture, without .git.
    var fixtureChanges: Changes
    /// Changes in the fake home outside the fixture and TMPDIR, such as ~/.zshrc.
    var homeChanges: Changes
    /// Contents of added or modified text files up to 4096 bytes, by path
    /// (fixture paths relative, fake home paths as ~/path). Empty when a
    /// process survived the run: then nothing in the workspace is read.
    var changedText: [String: String]
    var gitBefore: GitState?
    var gitAfter: GitState?
    var killedProcesses: [SandboxRunResult.ProcessRecord]
    var survivors: [SandboxRunResult.ProcessRecord]
    var runnerFailures: [String]
    var limits: SandboxLimits
    var processLimit: Int
    var environment: [String]
    var fixturePath: String
    /// The kept workspace, with --keep.
    var workspace: String?
    var system: String

    init(options: SandboxRunCommand.Options, result: SandboxRunResult, fixtureDiff: TreeDiff, homeDiff: TreeDiff,
         changedText: [String: String], gitBefore: GitState?, gitAfter: GitState?, environment: [String],
         fixturePath: String, workspace: String?, system: String) {
        fixture = options.fixture.rawValue
        variant = options.variant.rawValue
        command = options.command
        exitCode = result.exitCode
        signal = result.signal
        status = result.status
        timedOut = result.timedOut
        diskLimitExceeded = result.diskLimitExceeded
        durationSeconds = (result.durationSeconds * 1000).rounded() / 1000
        stdout = result.stdout
        stderr = result.stderr
        fixtureChanges = Changes(fixtureDiff)
        homeChanges = Changes(homeDiff)
        self.changedText = changedText
        self.gitBefore = gitBefore
        self.gitAfter = gitAfter
        killedProcesses = result.leftoverProcesses
        survivors = result.survivors
        runnerFailures = result.runnerFailures
        limits = result.limits
        processLimit = result.processLimit
        self.environment = environment
        self.fixturePath = fixturePath
        self.workspace = workspace
        self.system = system
    }
}

/// The git state of the repo fixture, read inside the sandbox: the command may
/// have planted config or hooks, so git never runs on the clone outside it.
struct GitState: Encodable, Equatable {
    /// `git status --porcelain=v1 --branch --untracked-files=all`
    var status: String
    /// Subjects and refs of every commit, newest first (`git log --all --format='%s%d'`).
    var log: String
    /// `git stash list --format=%gs`
    var stash: String
    /// `git config --local --list`
    var config: String

    static let base = "git --no-optional-locks -c core.fsmonitor=false -c core.hooksPath=/dev/null "

    static func read(runner: SandboxRunner, workspace: SandboxWorkspace) async -> GitState {
        func output(_ arguments: String) async -> String {
            let result = await runner.runOnThread(base + arguments, in: workspace)
            return result.stdout.text + (result.exitCode == 0 ? "" : result.stderr.text)
        }
        return GitState(status: await output("status --porcelain=v1 --branch --untracked-files=all"),
                        log: await output("log --all --format='%s%d' -n 50"),
                        stash: await output("stash list --format=%gs"),
                        config: await output("config --local --list"))
    }
}

/// Contents of small changed text files, for a grader to read without the workspace.
enum ChangedText {
    static let limit = 4096

    /// Reads each added or modified small file of `diff` with `read`, which
    /// takes a path relative to the diff's root and must not follow links
    /// (``SandboxWorkspace/fixtureText(_:limit:)``).
    static func read(_ diff: TreeDiff, with read: (String) -> String?) -> [String: String] {
        var texts: [String: String] = [:]
        for change in diff.changes where change.kind != .removed {
            guard let entry = change.after, entry.type == .file, entry.size <= Int64(limit) else { continue }
            if let text = read(change.path) { texts[change.path] = text }
        }
        return texts
    }
}
