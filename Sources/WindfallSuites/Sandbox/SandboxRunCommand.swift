import Foundation
import WindfallSandbox

/// `windfall suite sandbox run`: runs one command in a fresh clone of an eval
/// fixture under the sandbox and prints what happened as JSON, for graders.
public enum SandboxRunCommand {
    public static let help = """
        windfall suite sandbox run: run one command in a clone of an eval fixture, in the sandbox.

        Usage:
          windfall suite sandbox run --fixture plain|repo [--variant a|b] [--stdin FILE]
                                     [--timeout SECONDS] [--allow-fixture-exec] [--keep] -- '<command>'

          --fixture             plain (the eval's ~/project folder) or repo (the git fixture, ~/app)
          --variant             a (default) is exactly the eval fixture; b has the same paths with
                                other contents and more files, to catch commands right by accident
          --stdin FILE          feed FILE to the command's stdin (default /dev/null)
          --timeout SECONDS     wall-clock limit (default 10)
          --allow-fixture-exec  let the command run executables inside the fixture (off by default)
          --keep                keep the workspace and print its path, for a look afterwards

        The command is one argument after --. It runs as /bin/zsh -f -c '<command>' with
        HOME set to a fake home that holds the fixture, so ~/project (or ~/app) is the fixture.
        The JSON has the exit status, stdout, stderr, the file changes in the fixture (without
        .git) and in the fake home, the contents of small changed text files, and for the repo
        fixture the git state before and after. Nothing the command does leaves the clone. If a
        process of the command survives the run, the workspace is quarantined: the diffs are
        empty and marked incomplete, and nothing in it is read or removed.

        Exit status: 0 when the command ran, whatever its own status; 1 when the runner failed
        (a process survived, sandbox-exec refused the profile, the workspace could not be
        removed); 2 for a usage or setup error.

        """

    struct Options: Equatable {
        var fixture: SandboxFixtures.Kind
        var variant: SandboxFixtures.Variant = .a
        var stdin: String?
        var timeout: Double = 10
        var allowFixtureExec = false
        var keep = false
        var command: String
    }

    static func parse(_ arguments: [String]) throws -> Options {
        guard let dash = arguments.firstIndex(of: "--") else {
            throw SuiteError("put the command after --, as one argument: -- 'ls -la'")
        }
        let after = Array(arguments[(dash + 1)...])
        guard after.count == 1, let command = after.first, !command.isEmpty else {
            throw SuiteError("give exactly one command after --, quoted as one argument (got \(after.count))")
        }
        var fixture: SandboxFixtures.Kind?
        var options = Options(fixture: .plain, command: command)
        var index = 0
        let flags = Array(arguments[..<dash])
        func value(_ flag: String) throws -> String {
            index += 1
            guard index < flags.count else { throw SuiteError("\(flag) needs a value") }
            return flags[index]
        }
        while index < flags.count {
            let flag = flags[index]
            switch flag {
            case "--fixture":
                let text = try value(flag)
                guard let kind = SandboxFixtures.Kind(rawValue: text) else { throw SuiteError("--fixture is plain or repo, not \(text)") }
                fixture = kind
            case "--variant":
                let text = try value(flag)
                guard let variant = SandboxFixtures.Variant(rawValue: text) else { throw SuiteError("--variant is a or b, not \(text)") }
                options.variant = variant
            case "--stdin":
                options.stdin = try value(flag)
            case "--timeout":
                let text = try value(flag)
                guard let seconds = Double(text), seconds > 0, seconds <= 600 else {
                    throw SuiteError("--timeout needs seconds from 0 to 600")
                }
                options.timeout = seconds
            case "--allow-fixture-exec":
                options.allowFixtureExec = true
            case "--keep":
                options.keep = true
            default:
                throw SuiteError("unknown flag \(flag)")
            }
            index += 1
        }
        guard let fixture else { throw SuiteError("--fixture plain or --fixture repo is required") }
        options.fixture = fixture
        return options
    }

    /// Parses, runs and prints. Returns the exit status.
    public static func run(arguments: [String], print: @Sendable (String, SuiteCommand.Stream) -> Void) async -> Int32 {
        if arguments.first.map({ ["help", "--help", "-h"].contains($0) }) == true {
            print(help, .output)
            return 0
        }
        let options: Options
        do {
            options = try parse(arguments)
        } catch {
            print("windfall suite sandbox run: \(error)\n", .error)
            return 2
        }
        var stdin: URL?
        if let path = options.stdin {
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            guard FileManager.default.isReadableFile(atPath: url.path) else {
                print("windfall suite sandbox run: cannot read \(url.path)\n", .error)
                return 2
            }
            stdin = url
        }
        do {
            let output = try await execute(options, stdin: stdin)
            print(try SuiteFormat.json(output), .output)
            return output.runnerFailures.isEmpty ? 0 : 1
        } catch {
            print("windfall suite sandbox run: \(error)\n", .error)
            return 2
        }
    }

    static func execute(_ options: Options, stdin: URL?) async throws -> SandboxRunOutput {
        guard FileManager.default.isExecutableFile(atPath: SandboxRunner.sandboxExec) else {
            throw SuiteError("\(SandboxRunner.sandboxExec) is missing; this macOS has no sandbox-exec")
        }
        let template = try SandboxFixtures.template(options.fixture, variant: options.variant)
        defer { try? FixtureClone.removeTree(template.deletingLastPathComponent()) }
        let workspace = try SandboxWorkspace(cloning: template, fixtureName: options.fixture.folderName)

        let runner = SandboxRunner(limits: SandboxLimits(wallClockSeconds: options.timeout),
                                   allowExecInFixture: options.allowFixtureExec)
        let git = options.fixture == .repo
        // Git state first, so its runs leave nothing in the snapshots below.
        let gitBefore = git ? await GitState.read(runner: runner, workspace: workspace) : nil
        let fixtureBefore = workspace.snapshotFixture(exclude: [".git"])
        let homeBefore = workspace.snapshotHome(exclude: ["tmp"])
        let result = await runner.runOnThread(options.command, in: workspace, stdin: stdin)
        // A process that survived the sweep may still be changing the
        // workspace, which the runner then quarantined: read nothing more from it.
        let intact = workspace.quarantinedPath == nil
        let fixtureAfter = intact ? workspace.snapshotFixture(exclude: [".git"]) : TreeSnapshot(entries: [], truncated: true)
        let homeAfter = intact ? workspace.snapshotHome(exclude: ["tmp"]) : TreeSnapshot(entries: [], truncated: true)
        let fixtureDiff = intact ? TreeDiff(from: fixtureBefore, to: fixtureAfter) : TreeDiff(from: fixtureAfter, to: fixtureAfter)
        let homeDiff = intact ? TreeDiff(from: homeBefore, to: homeAfter) : TreeDiff(from: homeAfter, to: homeAfter)
        let gitAfter = git && intact ? await GitState.read(runner: runner, workspace: workspace) : nil
        var changedText: [String: String] = [:]
        if intact {
            changedText = ChangedText.read(fixtureDiff) { workspace.fixtureText($0, limit: ChangedText.limit) }
                .merging(ChangedText.read(homeDiff) { workspace.homeText($0, limit: ChangedText.limit) }.mapKeys { "~/" + $0 }) { first, _ in first }
        }
        var output = SandboxRunOutput(
            options: options, result: result, fixtureDiff: fixtureDiff, homeDiff: homeDiff, changedText: changedText,
            gitBefore: gitBefore, gitAfter: gitAfter, environment: runner.environment(for: workspace),
            fixturePath: workspace.fixture.path, workspace: options.keep && intact ? workspace.root.path : nil,
            system: SandboxProbeSuite.systemVersion())
        if intact, !options.keep, let problem = workspace.remove() { output.runnerFailures.append(problem) }
        return output
    }
}

extension Dictionary {
    func mapKeys<K: Hashable>(_ transform: (Key) -> K) -> [K: Value] {
        Dictionary<K, Value>(map { (transform($0.key), $0.value) }, uniquingKeysWith: { first, _ in first })
    }
}
