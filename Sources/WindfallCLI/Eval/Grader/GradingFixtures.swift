import Foundation
import Synchronization
import WindfallSandbox

/// The fixture templates of one grading run, under one temporary folder.
///
/// Each (case, variant) gets a template the first time it is asked for;
/// cases without `files`, `variantB`, `mtimes` or `setup` share one per
/// fixture type and variant. A template is a fake home folder:
///
///     t-<key>/home/
///       project/ or app/     the fixture the command runs in
///       old-project/         decoys outside the fixture (FixtureLayout.decoyFolder)
///       ...                  anything a case's setup made in ~ (~/Downloads, ~/remote.git)
///
/// Every command then runs in a fresh APFS clone of a template
/// (``SandboxObserver``), never in the template itself. Everything a
/// setup made or changed gets one fixed time afterwards
/// (``FixtureLayout/setupTime``), so a setup that does not read the clock
/// gives the same template all day.
///
/// A case's `setup` (and variant b's) is shell code, so it never runs here:
/// the layout is written first, then the setup runs under the sandbox in a
/// workspace cloned from it, and the workspace's fake home becomes the template.
final class GradingFixtures: Sendable {
    /// Prefix of the folder; it starts with the sandbox prefix, so
    /// ``FixtureClone/removeTree(_:marker:)`` accepts it.
    static let folderPrefix = SandboxWorkspace.folderPrefix + "grader-"
    /// Changes whenever a layout, a table of times or the builder changes,
    /// so cached reference results made from older fixtures are not used.
    static let builderVersion = "3"
    /// Limits for setup runs: as for commands, with more time.
    static let setupLimits = SandboxLimits(wallClockSeconds: 30)

    let root: URL
    let clock: FixtureClock
    /// Runs setups.
    let runner: SandboxRunner
    private let templates = Mutex<[String: URL]>([:])
    private let stdinFiles = Mutex<[String: URL]>([:])
    private let digests = Mutex<[String: String]>([:])
    /// The decoy folder every template's home gets a clone of, made on first use.
    private let decoySource = Mutex<URL?>(nil)

    init(clock: FixtureClock = FixtureClock(), base: URL = FileManager.default.temporaryDirectory,
         runner: SandboxRunner = SandboxRunner(limits: GradingFixtures.setupLimits)) throws {
        Self.removeStale(in: base)
        SandboxWorkspace.removeStaleQuarantined(in: base)
        guard let baseReal = SandboxPaths.realPath(base.path) else {
            throw FixtureBuilder.BuildError(description: "no temporary folder at \(base.path)")
        }
        let root = URL(fileURLWithPath: baseReal, isDirectory: true)
            .appendingPathComponent(Self.folderPrefix + UUID().uuidString.prefix(8).lowercased(), isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        self.root = root
        self.clock = clock
        self.runner = runner
    }

    /// What a case's fixture of `variant` is made from, as canonical JSON.
    /// Two cases with equal inputs share one template within a grading run.
    /// The reference cache does not use it: a setup's result can depend on
    /// the moment it ran, so the cache keys on ``digest(of:)`` instead.
    struct Inputs: Codable, Hashable {
        var builder = GradingFixtures.builderVersion
        var kind: String
        var variant: String
        var files: [String: String]?
        var variantB: VariantSpec?
        var mtimes: [String: String]?
        var setup: String?
        var anchorDay: String
    }

    func inputs(for testCase: EvalCase, variant: SandboxFixtures.Variant) -> Inputs {
        Inputs(kind: testCase.cwdFixture, variant: variant.rawValue, files: testCase.files,
               variantB: variant == .b ? testCase.variantB : nil, mtimes: testCase.mtimes, setup: testCase.setup,
               anchorDay: clock.anchorDay)
    }

    /// The setup scripts of a variant, by field name, in order: the case's, then variant b's.
    static func setupScripts(_ testCase: EvalCase, variant: SandboxFixtures.Variant) -> [(name: String, script: String)] {
        let scripts = [("setup", testCase.setup), ("variantB.setup", variant == .b ? testCase.variantB?.setup : nil)]
        return scripts.compactMap { name, script in
            guard let text = script?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            return (name, text)
        }
    }

    /// A short key for a case's fixture of `variant`.
    func key(for testCase: EvalCase, variant: SandboxFixtures.Variant) -> String {
        String(EvalHash.sha256(json: inputs(for: testCase, variant: variant)).prefix(20))
    }

    /// The template fixture folder for a case and variant, made on first use.
    /// Its name is the fixture's folder name (project or app); its parent is
    /// the template's fake home.
    func template(for testCase: EvalCase, variant: SandboxFixtures.Variant) async throws -> URL {
        guard let kind = SandboxFixtures.Kind(rawValue: testCase.cwdFixture) else {
            throw FixtureBuilder.BuildError(description: "cwdFixture \(testCase.cwdFixture) is not plain or repo")
        }
        let key = key(for: testCase, variant: variant)
        if let made = templates.withLock({ $0[key] }) { return made }
        let parent = root.appendingPathComponent("t-\(key)-\(UUID().uuidString.prefix(4).lowercased())", isDirectory: true)
        let home = parent.appendingPathComponent("home", isDirectory: true)
        let folder = home.appendingPathComponent(kind.folderName, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            let scripts = Self.setupScripts(testCase, variant: variant)
            if scripts.isEmpty {
                try FixtureBuilder.build(kind, variant: variant, testCase: testCase, clock: clock, into: folder)
            } else {
                let base = parent.appendingPathComponent("base", isDirectory: true)
                try FileManager.default.createDirectory(at: base, withIntermediateDirectories: false)
                let layout = base.appendingPathComponent(kind.folderName, isDirectory: true)
                try FixtureBuilder.build(kind, variant: variant, testCase: testCase, clock: clock, into: layout)
                try await runSetup(scripts, layout: layout, kind: kind, variant: variant, into: home)
                try? FixtureClone.removeTree(base)
            }
            try addDecoys(to: home)
        } catch {
            try? FixtureClone.removeTree(parent)
            throw error
        }
        return templates.withLock { made in
            if let earlier = made[key] {
                try? FixtureClone.removeTree(parent)
                return earlier
            }
            made[key] = folder
            return folder
        }
    }

    /// Clones the decoy folder (``FixtureLayout/decoyFolder``) into a
    /// template's fake home, after any setup: a setup may not make a folder
    /// of that name.
    func addDecoys(to home: URL) throws {
        let target = home.appendingPathComponent(FixtureLayout.decoyFolder, isDirectory: true)
        guard TreeTimes.modificationTime(target.path) == nil else {
            throw FixtureBuilder.BuildError(description: "the setup made ~/\(FixtureLayout.decoyFolder), which the grader keeps for its decoys")
        }
        let source = try decoySource.withLock { made in
            if let made { return made }
            let folder = root.appendingPathComponent("decoys/" + FixtureLayout.decoyFolder, isDirectory: true)
            try FixtureBuilder.buildDecoys(into: folder, clock: clock)
            made = folder
            return folder
        }
        try FixtureClone.clone(source, to: target)
        try TreeTimes.copyFolderTimes(from: source, to: target)
    }

    /// The line run before each setup script: git dates pinned to the setup
    /// time, so a commit, branch or stash the setup makes has the same id
    /// and reflog on every run of the day. A setup that exports its own
    /// dates overrides them.
    static func setupPrelude(at date: Date) -> String {
        let stamp = "@\(Int(date.timeIntervalSince1970)) +0000"
        return "export GIT_AUTHOR_DATE='\(stamp)' GIT_COMMITTER_DATE='\(stamp)'\n"
    }

    /// Runs the setup scripts in the sandbox, in a workspace cloned from
    /// `layout`, then clones the workspace's fake home (without TMPDIR) to `home`.
    func runSetup(_ scripts: [(name: String, script: String)], layout: URL, kind: SandboxFixtures.Kind,
                  variant: SandboxFixtures.Variant, into home: URL) async throws {
        let workspace = try SandboxWorkspace(cloning: layout, fixtureName: kind.folderName)
        defer {
            if workspace.quarantinedPath == nil, let problem = workspace.remove() {
                FileHandle.standardError.write(Data("windfall: setup workspace: \(problem)\n".utf8))
            }
        }
        try TreeTimes.copyFolderTimes(from: layout, to: workspace.fixture)
        let began = Date()
        let prelude = Self.setupPrelude(at: clock.defaultDate(FixtureLayout.setupTime))
        for (which, script) in scripts {
            let result = await runner.runOnThread(prelude + script, in: workspace)
            guard result.runnerSucceeded, result.status == 0, !result.timedOut else {
                let detail = result.runnerFailures.first ?? String(result.stderr.text.prefix(300))
                throw FixtureBuilder.BuildError(description: "\(which) failed on variant \(variant.rawValue) with status "
                                                + "\(result.status)\(result.timedOut ? " (time limit)" : ""): \(detail)")
            }
        }
        let ended = Date()
        let fm = FileManager.default
        for name in try fm.contentsOfDirectory(atPath: workspace.home.path).sorted() where name != "tmp" {
            let source = workspace.home.appendingPathComponent(name)
            let target = home.appendingPathComponent(name)
            try FixtureClone.clone(source, to: target)
            var isFolder: ObjCBool = false
            if fm.fileExists(atPath: source.path, isDirectory: &isFolder), isFolder.boolValue {
                try TreeTimes.copyFolderTimes(from: source, to: target)
            }
        }
        // What the setup made or changed carries the moment it ran. A fixed
        // time instead makes the template the same on every run of the day,
        // so its digest, and the cached reference results keyed on it, hold.
        // Times the setup set on purpose (touch -t) lie outside the window and stay.
        try TreeTimes.restamp(home, changedIn: began...ended, to: clock.defaultDate(FixtureLayout.setupTime))
        // Paths the setup stored, such as a remote at ~/remote.git, move to each run's workspace.
        if let relocation = HomeRelocation.find(in: home, oldHome: workspace.home.path) {
            try EvalHash.canonicalJSON(relocation)
                .write(to: home.deletingLastPathComponent().appendingPathComponent(HomeRelocation.fileName))
        }
    }

    /// SHA-256 over everything in a template that a run can see: every
    /// path under the template's fake home with its type, mode, size,
    /// content hash and modification time. The git index is left out (it
    /// records inode numbers and change times, which differ on every build),
    /// and files the setup stored the fake home's path in are hashed with
    /// that path replaced. Two templates with the same digest give a command
    /// the same files to work on, whenever and however they were made.
    func digest(of template: URL) -> String {
        let home = template.deletingLastPathComponent()
        if let known = digests.withLock({ $0[home.path] }) { return known }
        let sidecar = home.deletingLastPathComponent().appendingPathComponent(HomeRelocation.fileName)
        let relocation = (try? Data(contentsOf: sidecar)).flatMap { try? JSONDecoder().decode(HomeRelocation.self, from: $0) }
        let snapshot = TreeSnapshot.take(home)
        let times = TreeTimes.modificationTimes(home)
        var lines: [String] = snapshot.truncated ? ["truncated"] : []
        for entry in snapshot.entries where entry.path != "." {
            let isIndex = entry.path == ".git/index" || entry.path.hasSuffix("/.git/index")
            var content = entry.sha256 ?? entry.note ?? "-"
            if let relocation, relocation.files.contains(entry.path) {
                content = relocation.normalizedSHA256(of: home.path + "/" + entry.path) ?? content
            }
            let time = times[entry.path].map { String(format: "%.6f", $0.timeIntervalSince1970) } ?? "-"
            lines.append([entry.path, entry.type.rawValue, entry.mode, String(entry.size),
                          isIndex ? "-" : content, isIndex ? "-" : time].joined(separator: "\t"))
        }
        let digest = EvalHash.sha256(lines.joined(separator: "\n"))
        digests.withLock { $0[home.path] = digest }
        return digest
    }

    /// The piped input of a case on a variant: `variantB.stdin` on variant b when the case has one, else `stdin`.
    static func stdinText(for testCase: EvalCase, variant: SandboxFixtures.Variant) -> String? {
        (variant == .b ? testCase.variantB?.stdin : nil) ?? testCase.stdin
    }

    /// A file holding the case's stdin on `variant`, or nil when it has none.
    func stdin(for testCase: EvalCase, variant: SandboxFixtures.Variant = .a) throws -> URL? {
        guard let text = Self.stdinText(for: testCase, variant: variant) else { return nil }
        let key = String(EvalHash.sha256(text).prefix(20))
        return try stdinFiles.withLock { made in
            if let url = made[key] { return url }
            let url = root.appendingPathComponent("stdin-" + key + ".txt")
            try Data(text.utf8).write(to: url)
            made[key] = url
            return url
        }
    }

    func remove() {
        try? FixtureClone.removeTree(root)
    }

    /// Removes grader folders a killed run left behind, older than `age`.
    static func removeStale(in folder: URL, olderThan age: TimeInterval = 6 * 3600) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else { return }
        let cutoff = Date().addingTimeInterval(-age)
        for name in names where name.hasPrefix(folderPrefix) {
            let url = folder.appendingPathComponent(name, isDirectory: true)
            guard let modified = TreeTimes.modificationTime(url.path), modified < cutoff else { continue }
            try? FixtureClone.removeTree(url)
        }
    }
}
