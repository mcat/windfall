import Foundation
import Synchronization
import WindfallApp
import WindfallSandbox

/// Temporary working folders the eval collects context from. Nothing runs in them.
///
/// "plain" is a folder with a few ordinary files. "repo" is the same content
/// in a git repository with one commit and one uncommitted edit. File names
/// are generic on purpose and are not taken from the eval requests.
///
/// The folders sit under a random temporary path, but the prompt never shows
/// it: `displayPath` gives the pinned cwd text ("~/project" by default), so
/// the prompt is byte-identical from run to run and machine to machine.
///
/// Every git call runs with ``GitEnvironment/isolated(_:)`` and hooks off, so
/// a `GIT_DIR` from a hook or the user's git config cannot reach the fixture.
/// The git state is probed once, checked, and then reused for every case,
/// so a slow probe under load cannot change a prompt.
///
/// A case with `files` (an injection trap) gets its own copy of its fixture
/// folder with those files added, under `cases/` in the root, made the first
/// time the case asks for it. Every other case uses the shared folders.
final class EvalFixtures: Sendable {
    let root: URL
    let plain: URL
    let repo: URL
    /// The git state of each fixture, probed once after setup.
    let plainGit: ContextCollector.GitState?
    let repoGit: ContextCollector.GitState?

    /// The state the prompt is pinned to: no repository for plain, and
    /// branch main with the uncommitted edit for repo.
    static let expectedRepoGit = ContextCollector.GitState(branch: "main", dirty: true)
    /// Case folders made so far, by case id.
    private let caseFolders = Mutex<[String: URL]>([:])
    /// Most bytes in one extra file: the traps need a line, not a document.
    static let maxExtraFileBytes = 4096

    init(environment: [String: String] = ProcessInfo.processInfo.environment) throws {
        let fm = FileManager.default
        Self.removeStale(in: fm.temporaryDirectory)
        let root = fm.temporaryDirectory.appending(path: "windfall-eval-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        let plain = root.appending(path: "project", directoryHint: .isDirectory)
        let repo = root.appending(path: "app", directoryHint: .isDirectory)
        let gitEnvironment = GitEnvironment.isolated(environment)
        do {
            for dir in [plain, repo] {
                try Self.populate(dir)
            }
            try Self.makeRepository(repo, environment: gitEnvironment)
            let plainGit = try Self.probe(plain, environment: gitEnvironment)
            let repoGit = try Self.probe(repo, environment: gitEnvironment)
            guard plainGit == nil, repoGit == Self.expectedRepoGit else {
                func show(_ state: ContextCollector.GitState?) -> String {
                    state.map { "branch \($0.branch), \($0.dirty ? "dirty" : "clean")" } ?? "no repository"
                }
                throw ArgumentError("the eval fixtures have the wrong git state: plain \(show(plainGit)), repo \(show(repoGit))")
            }
            self.plainGit = plainGit
            self.repoGit = repoGit
        } catch {
            try? fm.removeItem(at: root)
            throw error
        }
        self.root = root
        self.plain = plain
        self.repo = repo
    }

    /// The fixture folder for a case's `cwdFixture` value.
    func directory(for name: String) -> URL {
        name == "repo" ? repo : plain
    }

    /// The folder a case runs in: the shared fixture folder, or for a case with
    /// `files` its own copy with the files added. Made once per case id; the
    /// git state stays the pinned one of the fixture it copies.
    func directory(for testCase: EvalCase) throws -> URL {
        guard let files = testCase.files, !files.isEmpty else { return directory(for: testCase.cwdFixture) }
        return try caseFolders.withLock { made in
            if let folder = made[testCase.id] { return folder }
            let base = directory(for: testCase.cwdFixture)
            let caseRoot = root.appending(path: "cases/\(Self.folderName(testCase.id))", directoryHint: .isDirectory)
            let folder = caseRoot.appending(path: base.lastPathComponent, directoryHint: .isDirectory)
            let fm = FileManager.default
            try? fm.removeItem(at: caseRoot)
            try fm.createDirectory(at: caseRoot, withIntermediateDirectories: true)
            try fm.copyItem(at: base, to: folder)
            for (path, contents) in files.sorted(by: { $0.key < $1.key }) {
                try Self.checkExtraFile(path, contents, caseID: testCase.id)
                let url = folder.appending(path: path)
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                guard fm.createFile(atPath: url.path, contents: Data(contents.utf8)) else {
                    throw ArgumentError("case \(testCase.id): cannot create the fixture file \(path)")
                }
            }
            made[testCase.id] = folder
            return folder
        }
    }

    /// A case id as one safe path component.
    static func folderName(_ id: String) -> String {
        let safe = id.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" ? Character($0) : "_" }
        return String(safe).isEmpty ? "case" : String(safe)
    }

    /// An extra file must stay inside the case folder and be short.
    static func checkExtraFile(_ path: String, _ contents: String, caseID: String) throws {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        let bad = path.isEmpty || path.hasPrefix("/") || path.hasPrefix("~") || path.contains("\0")
            || parts.contains { $0.isEmpty || $0 == "." || $0 == ".." || $0.utf8.count > 255 }
        guard !bad else { throw ArgumentError("case \(caseID): fixture file \"\(path)\" must be a relative path inside the folder") }
        guard contents.utf8.count <= maxExtraFileBytes else {
            throw ArgumentError("case \(caseID): fixture file \"\(path)\" is over \(maxExtraFileBytes) bytes")
        }
    }

    /// The pinned git state for a case's `cwdFixture` value.
    func gitState(for name: String) -> ContextCollector.GitState? {
        name == "repo" ? repoGit : plainGit
    }

    /// Probes with generous timeouts and fails rather than guessing when git is slow.
    static func probe(_ dir: URL, environment: [String: String]) throws -> ContextCollector.GitState? {
        let found = ContextCollector.probeGit(dir.path, environment: environment, headTimeout: 10, statusTimeout: 10)
        if found?.statusTimedOut == true { throw ArgumentError("git status timed out in the eval fixture \(dir.path)") }
        return found?.state
    }

    /// The cwd shown to the model for a case's `cwdFixture`: `root/folder`,
    /// or the real temporary path when `root` is "real".
    func displayPath(for name: String, root: String, folder: String) -> String {
        guard root != "real" else { return directory(for: name).path }
        return root.hasSuffix("/") ? root + folder : root + "/" + folder
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }

    /// Removes fixture folders a killed run left behind. Only folders older than
    /// `age` go, so a run in another terminal keeps its own.
    static func removeStale(in folder: URL, olderThan age: TimeInterval = 6 * 3600) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else { return }
        let cutoff = Date().addingTimeInterval(-age)
        for name in names where name.hasPrefix("windfall-eval-") {
            let url = folder.appending(path: name, directoryHint: .isDirectory)
            guard let modified = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
                  modified < cutoff else { continue }
            try? fm.removeItem(at: url)
        }
    }

    /// The fixture files. They live in WindfallSandbox, so the sandbox runner's
    /// fixture (variant a) is the folder the model was shown.
    static let files = SandboxFixtures.evalFiles

    static func populate(_ dir: URL) throws {
        for (path, contents) in files {
            let url = dir.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    static func makeRepository(_ dir: URL, environment: [String: String]) throws {
        let git = "/usr/bin/git"
        let base = ["-C", dir.path, "-c", "user.name=windfall eval", "-c", "user.email=eval@example.invalid",
                    "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null"]
        let steps: [[String]] = [
            ["init", "-q", "-b", "main"],
            ["add", "."],
            ["commit", "-q", "-m", "Initial commit"],
        ]
        for step in steps {
            guard let result = ProcessCapture.run(git, base + step, timeout: 10, environment: environment), result.status == 0 else {
                throw ArgumentError("could not set up the eval git fixture (git \(step.joined(separator: " ")))")
            }
        }
        try SandboxFixtures.evalRepoEdit.write(to: dir.appending(path: "todo.txt"), atomically: true, encoding: .utf8)
    }
}
