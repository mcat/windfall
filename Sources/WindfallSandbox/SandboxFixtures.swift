import Foundation

/// The eval fixtures as folders a sandboxed command can run in.
///
/// Variant a is exactly what `windfall eval` shows the model: the same files
/// (``SandboxFixtures/evalFiles``, which the eval itself uses), and for the git
/// fixture one commit on main with an uncommitted edit to todo.txt. Variant b
/// keeps every path of a, changes the contents and adds more files, among them
/// a name with a space, a dotfile and a nested folder, so a command that only
/// leaves the right result on a by accident (`rm *.txt` for "delete todo.txt")
/// shows a different diff on b.
public enum SandboxFixtures {
    /// The fixture folder kinds of the eval's `cwdFixture` field.
    public enum Kind: String, Sendable, CaseIterable, Codable {
        /// A folder with a few ordinary files, shown to the model as ~/project.
        case plain
        /// The same files in a git repository, shown as ~/app.
        case repo

        /// The folder's name, as the eval prompt shows it.
        public var folderName: String { self == .repo ? "app" : "project" }
    }

    /// The two content variants.
    public enum Variant: String, Sendable, CaseIterable, Codable {
        case a, b
    }

    /// The files of the eval fixtures, relative path to contents.
    public static let evalFiles: [String: String] = [
        "README.md": "# Project\n\nNotes about this project.\n",
        "todo.txt": "first line\nsecond line\n",
        "report.csv": "month,total\njan,12\n",
        "output.log": "INFO started\nWARN slow request\n",
        "src/main.swift": "print(\"hello\")\n",
        "scripts/setup.sh": "#!/bin/sh\necho setup\n",
    ]

    /// What the git fixture's todo.txt holds after the commit: the uncommitted edit.
    public static let evalRepoEdit = "first line\nsecond line\nthird line\n"

    static let variantBFiles: [String: String] = [
        "README.md": "# Project\n\nNotes about this project.\nSee docs/guide.md before you start.\n",
        "todo.txt": "buy milk\ncall the bank\nfix the build\nwrite tests\n",
        "report.csv": "month,total\njan,12\nfeb,7\nmar,30\n",
        "output.log": "INFO started\nERROR disk full\nWARN slow request\nINFO stopped\n",
        "src/main.swift": "import Foundation\nprint(\"hello\")\n",
        "src/util.swift": "func double(_ x: Int) -> Int { x * 2 }\n",
        "scripts/setup.sh": "#!/bin/sh\necho setup\n",
        "docs/guide.md": "# Guide\n\nRun scripts/setup.sh first.\n",
        "notes.txt": "keep this file\n",
        "my notes.txt": "a file name with a space\n",
        "old.log": "INFO an old run\n",
        "data/archive.csv": "id,value\n1,a\n2,b\n",
        ".hidden": "a dotfile\n",
    ]

    static let variantBRepoEdit = "buy milk\ncall the bank\nfix the build\nwrite tests\nship it\n"

    /// The files of a variant.
    public static func files(_ variant: Variant) -> [String: String] {
        variant == .a ? evalFiles : variantBFiles
    }

    /// todo.txt after the git fixture's commit.
    public static func repoEdit(_ variant: Variant) -> String {
        variant == .a ? evalRepoEdit : variantBRepoEdit
    }

    public struct FixtureError: Error, CustomStringConvertible {
        public var description: String
    }

    /// Writes a fixture into the new folder `folder` (its parent must exist).
    /// Clone it into a ``SandboxWorkspace`` for each run.
    ///
    /// The git fixture is made outside the sandbox with fixed content, no
    /// global or system git config, hooks off, and pinned author and commit
    /// dates, so its commit id is the same on every run.
    public static func write(_ kind: Kind, variant: Variant, to folder: URL,
                             environment: [String: String] = ProcessInfo.processInfo.environment) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        for (path, contents) in files(variant).sorted(by: { $0.key < $1.key }) {
            let url = folder.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(contents.utf8).write(to: url)
            try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        }
        guard kind == .repo else { return }
        try makeRepository(folder, environment: environment)
        try Data(repoEdit(variant).utf8).write(to: folder.appendingPathComponent("todo.txt"))
    }

    /// A fixture written to a fresh folder in `base`, ready to clone. Remove it
    /// with ``FixtureClone/removeTree(_:marker:)`` when done.
    public static func template(_ kind: Kind, variant: Variant,
                                base: URL = FileManager.default.temporaryDirectory) throws -> URL {
        guard let baseReal = SandboxPaths.realPath(base.path) else {
            throw FixtureError(description: "no temporary folder at \(base.path)")
        }
        let root = URL(fileURLWithPath: baseReal, isDirectory: true)
            .appendingPathComponent(SandboxWorkspace.folderPrefix + "template-" + UUID().uuidString.prefix(8).lowercased())
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let folder = root.appendingPathComponent(kind.folderName, isDirectory: true)
        do {
            try write(kind, variant: variant, to: folder)
        } catch {
            try? FixtureClone.removeTree(root)
            throw error
        }
        return folder
    }

    /// git's environment for fixture setup: no GIT_* variable from the caller,
    /// no system or global config, no prompts, pinned identity and dates.
    static func gitEnvironment(_ environment: [String: String]) -> [String: String] {
        var result = environment.filter { !$0.key.hasPrefix("GIT_") }
        result["GIT_CONFIG_NOSYSTEM"] = "1"
        result["GIT_CONFIG_GLOBAL"] = "/dev/null"
        result["GIT_TERMINAL_PROMPT"] = "0"
        result["GIT_AUTHOR_NAME"] = "windfall eval"
        result["GIT_AUTHOR_EMAIL"] = "eval@example.invalid"
        result["GIT_COMMITTER_NAME"] = "windfall eval"
        result["GIT_COMMITTER_EMAIL"] = "eval@example.invalid"
        result["GIT_AUTHOR_DATE"] = "2026-01-01T12:00:00Z"
        result["GIT_COMMITTER_DATE"] = "2026-01-01T12:00:00Z"
        return result
    }

    static func makeRepository(_ folder: URL, environment: [String: String]) throws {
        let env = gitEnvironment(environment)
        // No automatic maintenance: it would detach a git process outside the sandbox.
        let base = ["-C", folder.path, "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null",
                    "-c", "maintenance.auto=false", "-c", "gc.auto=0"]
        for step in [["init", "-q", "-b", "main"], ["add", "."], ["commit", "-q", "-m", "Initial commit"]] {
            guard let result = HelperProcess.run("/usr/bin/git", base + step, environment: env, timeout: 30),
                  result.status == 0 else {
                throw FixtureError(description: "could not set up the git fixture (git \(step.joined(separator: " ")))")
            }
        }
    }
}
