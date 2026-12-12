import Foundation
import WindfallSandbox

/// What a grading fixture holds before a case's own changes: files, times,
/// and for the repo fixture its commits and branches.
///
/// Variant a has exactly the files and the single commit of the eval fixture
/// the model is shown (``SandboxFixtures/evalFiles``). Variant b has the
/// sandbox's variant b files (other contents, more files, a name with a
/// space, a dotfile, nested folders), other times, and in the repo four
/// commits by two authors over six weeks plus a branch, so commands that
/// only happen to give the right answer on variant a, such as `rm *.txt`
/// for one file or `git reset --soft HEAD~1` on a repository with one
/// commit, show a different result. The extra branch has a name
/// no request is likely to use as a prefix (`feature` would block `feature/login`).
struct FixtureLayout: Sendable {
    /// One commit of the repo fixture.
    struct Commit: Sendable {
        var message: String
        /// The files it adds; nil for every file no earlier commit took.
        var paths: [String]?
        /// Seconds from the clock's anchor; nil for the pinned date of the eval fixture.
        var offset: Int?
        var author = GitIdentity.fixture
    }

    struct GitIdentity: Sendable {
        var name: String
        var email: String
        static let fixture = GitIdentity(name: "windfall eval", email: "eval@example.invalid")
        static let other = GitIdentity(name: "Other Dev", email: "other@example.invalid")
    }

    var files: [String: String]
    /// todo.txt after the last commit: the repo fixture's uncommitted edit.
    var todoEdit: String
    /// Modification times in seconds from the anchor, by path ("." is the folder itself).
    var times: [String: Int]
    var commits: [Commit]
    /// Branches as (name, revision).
    var branches: [(String, String)]

    /// The pinned date of variant a's commit, the same as the sandbox fixtures'.
    static let pinnedCommitDate = "2026-01-01T12:00:00Z"
    static let day = 86400
    static let minute = 60
    /// Times for files and folders no table names.
    static let otherFileTime = -5 * day
    static let otherFolderTime = -30 * day
    /// The time every entry a case's setup made or changed gets: after the
    /// newest default time of either variant, so such files still sort first
    /// under `ls -t`, and fixed for the day.
    static let setupTime = 4 * minute

    /// The folder of decoys in the fake home, next to the fixture, on both
    /// variants. A command that works on the whole home instead of the
    /// current folder (`find ~ -name .DS_Store -delete`) gives the same
    /// result as the reference in a home that holds only the fixture, so the
    /// home holds one more project with a file for each such mistake. Its
    /// paths print as `~/old-project/...`, which the line modes do not
    /// shorten, and its changes show in the home's file changes.
    static let decoyFolder = "old-project"

    /// The decoys' files, by path in ``decoyFolder``: a .DS_Store
    /// (files-006), a config.yml with foo in it (text-002), a TODO in a
    /// Swift file (text-001), a Python file (text-003), a node_modules
    /// folder (disk-005) and a file changed a minute after the anchor
    /// (files-004). ``decoyBigFile`` is the big log (files-001).
    static let decoyFiles: [String: String] = [
        ".DS_Store": "",
        "README.md": "# Old project\n",
        "config.yml": "name: foo\nmode: foo\n",
        "main.swift": "print(\"old\") // TODO: delete this project\n",
        "tool.py": "print('old')\nprint('older')\nprint('oldest')\nprint('gone')\n",
        "node_modules/left-pad/index.js": "module.exports = 1\n",
        "notes.txt": "changed today\n",
    ]
    /// A log over 10 MiB, written once per grading run and cloned into every
    /// template, so it costs no disk space per template.
    static let decoyBigFile = (path: "big.log", bytes: 11 << 20)
    /// Times of the decoys in seconds from the anchor; the rest get ``decoyOldTime``.
    static let decoyTimes: [String: Int] = ["notes.txt": 1 * minute]
    static let decoyOldTime = -60 * day

    static func layout(_ variant: SandboxFixtures.Variant, base: String? = nil) -> FixtureLayout {
        variant == .a || base == "a" ? a : b
    }

    static let a = FixtureLayout(
        files: SandboxFixtures.files(.a), todoEdit: SandboxFixtures.repoEdit(.a),
        times: [
            ".": -120 * day, "README.md": -400 * day, "todo.txt": 2 * minute, "report.csv": -3 * day,
            "output.log": 1 * minute, "src": -12 * day, "src/main.swift": -12 * day,
            "scripts": -45 * day, "scripts/setup.sh": -45 * day,
        ],
        commits: [Commit(message: "Initial commit", paths: nil, offset: nil)],
        branches: [])

    static let b = FixtureLayout(
        files: SandboxFixtures.files(.b), todoEdit: SandboxFixtures.repoEdit(.b),
        times: [
            ".": -150 * day, "README.md": -9 * day, "todo.txt": -2 * day, "report.csv": 2 * minute,
            "output.log": -400 * day, "src": -3 * day, "src/main.swift": -60 * day, "src/util.swift": -3 * day,
            "scripts": -13 * day, "scripts/setup.sh": -13 * day, "docs": -100 * day, "docs/guide.md": -100 * day,
            "notes.txt": 1 * minute, "my notes.txt": -20 * day, "old.log": 3 * minute,
            "data": -200 * day, "data/archive.csv": -200 * day, ".hidden": -5 * day,
        ],
        commits: [
            Commit(message: "Initial commit", paths: ["README.md", "todo.txt", "scripts/setup.sh", "src/main.swift"], offset: -40 * day),
            Commit(message: "Add the report and a helper", paths: ["report.csv", "output.log", "src/util.swift"], offset: -12 * day),
            Commit(message: "Add the guide and the archive", paths: ["docs/guide.md", "data/archive.csv"], offset: -3 * day,
                   author: .other),
            Commit(message: "Add notes", paths: nil, offset: 1 * minute),
        ],
        branches: [("spike", "HEAD~1")])
}
