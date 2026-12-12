import Foundation
import WindfallSandbox

/// Runs one command in a fresh clone of a fixture template under the sandbox
/// and records what it did as a ``CommandObservation``.
///
/// Every run gets its own workspace (``SandboxWorkspace``): an APFS clone of
/// the template inside a fake home, removed afterwards. Caution and
/// destructive commands therefore only ever touch a clone. A run that left a
/// process alive gives a runner failure and nothing else: the runner has
/// quarantined its workspace, and nothing in it is read or removed.
struct SandboxObserver: Sendable {
    var runner: SandboxRunner

    /// The limits of a grading run: the sandbox's defaults, a 10 s wall clock
    /// among them, the limits the eval data was checked with.
    static let limits = SandboxLimits.standard

    init(runner: SandboxRunner = SandboxRunner(limits: SandboxObserver.limits)) {
        self.runner = runner
    }

    /// A text that changes whenever the runner would run commands differently.
    var fingerprint: String {
        struct Parts: Encodable {
            var profile: String
            var limits: SandboxLimits
            var path: String
            var tools: SandboxPaths.DeveloperTools
            var osBuild: String
            var probe: String
        }
        let parts = Parts(profile: EvalHash.sha256(runner.profile.text), limits: runner.limits, path: SandboxRunner.pinnedPath,
                          tools: runner.developerTools, osBuild: EvalFingerprint.osBuild(),
                          probe: EvalHash.sha256(PostProbe.script(archives: [("/x", .extract), ("/y", .gzip), ("/z", .bzip2), ("/w", .diskImage)],
                                                                         git: true)))
        return EvalHash.sha256(json: parts)
    }

    /// Runs `command` in a clone of `template` (a fixture folder whose parent
    /// is the template's fake home), named `fixtureName` in the workspace,
    /// then `check` when given.
    func observe(_ command: String, template: URL, fixtureName: String, stdin: URL?,
                 check: String? = nil) async -> CommandObservation {
        let workspace: SandboxWorkspace
        do {
            workspace = try SandboxWorkspace(cloning: template, fixtureName: fixtureName)
        } catch {
            return .failure("cannot clone the fixture: \(error)")
        }
        var observation = await observe(command, in: workspace, template: template, fixtureName: fixtureName, stdin: stdin, check: check)
        if workspace.quarantinedPath == nil, let problem = workspace.remove() {
            observation.runnerFailure = [observation.runnerFailure, problem].compactMap { $0 }.joined(separator: "; ")
        }
        return observation
    }

    private func observe(_ command: String, in workspace: SandboxWorkspace, template: URL, fixtureName: String, stdin: URL?,
                         check: String?) async -> CommandObservation {
        do {
            try TreeTimes.copyFolderTimes(from: template, to: workspace.fixture)
            try Self.cloneHome(of: template, into: workspace)
            let sidecar = template.deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent(HomeRelocation.fileName)
            if let data = try? Data(contentsOf: sidecar) {
                try JSONDecoder().decode(HomeRelocation.self, from: data)
                    .apply(to: workspace.home.path, fixture: (template.lastPathComponent, fixtureName))
            }
        } catch {
            return .failure("cannot prepare the workspace: \(error)")
        }
        let fixtureBefore = workspace.snapshotFixture(exclude: [".git"])
        let homeBefore = workspace.snapshotHome(exclude: ["tmp"])
        let result = await runner.runOnThread(command, in: workspace, stdin: stdin)
        if workspace.quarantinedPath != nil {
            return .failure(result.runnerFailures.joined(separator: "; "))
        }
        let fixtureDiff = TreeDiff(from: fixtureBefore, to: workspace.snapshotFixture(exclude: [".git"]))
        var homeDiff = TreeDiff(from: homeBefore, to: workspace.snapshotHome(exclude: ["tmp"]))
        homeDiff.changes = Self.withoutNoise(homeDiff.changes)
        let paths = WorkspacePaths(home: workspace.home.path)

        // Archives the command made or changed, by the path the effect lines use.
        var archives: [(label: String, path: String, reader: PostProbe.Reader)] = []
        for (diff, prefix, root) in [(fixtureDiff, "", workspace.fixture.path), (homeDiff, "~/", workspace.home.path)] {
            for change in diff.changes where change.kind != .removed && change.after?.type == .file {
                if let reader = PostProbe.reader(for: change.path) {
                    archives.append((prefix + change.path, root + "/" + change.path, reader))
                }
            }
        }
        var runnerFailures = result.runnerFailures
        var checked: String?
        if let check {
            let probed = await runner.runOnThread(check, in: workspace)
            runnerFailures += probed.runnerFailures.map { "check: " + $0 }
            // stdout and stderr together, as the eval data's checks were written.
            checked = paths.normalize(probed.stdout.text)
                + (probed.stderr.text.isEmpty ? "" : "\n[stderr]\n" + paths.normalize(probed.stderr.text))
        }
        var git: String?
        var contents: [String: String] = [:]
        let repo = TreeTimes.modificationTime(template.appendingPathComponent(".git").path) != nil
        if repo || !archives.isEmpty {
            let script = PostProbe.script(archives: archives.map { ($0.path, $0.reader) }, git: repo)
            let probed = await runner.runOnThread(script, in: workspace)
            runnerFailures += probed.runnerFailures.map { "post-run probe: " + $0 }
            let sections = PostProbe.sections(paths.normalize(probed.stdout.text))
            if repo { git = sections["git"] ?? "" }
            for (index, archive) in archives.enumerated() {
                contents[archive.label] = sections["archive \(index)"] ?? ""
            }
        }
        let links = LinkPlace(home: workspace.home.path, fixtureName: workspace.fixtureName)
        let effect = FileEffect(
            fixture: fixtureDiff.changes.map { FileEffect.line($0, prefix: "", contents: contents, links: links) },
            home: homeDiff.changes.map { FileEffect.line($0, prefix: "~/", contents: contents, links: links) },
            git: git, check: checked, incomplete: fixtureDiff.incomplete || homeDiff.incomplete)
        return CommandObservation(
            status: result.status, timedOut: result.timedOut, stdout: paths.normalize(result.stdout.text),
            stdoutTruncated: result.stdout.truncated,
            stderr: String(decoding: Array(paths.normalize(result.stderr.text).utf8.prefix(CommandObservation.stderrLimit)), as: UTF8.self),
            effect: effect, leftProcesses: result.timedOut || result.leftoverProcesses.isEmpty ? nil : result.leftoverProcesses.count,
            runnerFailure: runnerFailures.isEmpty ? nil : runnerFailures.joined(separator: "; "),
            seconds: (result.durationSeconds * 1000).rounded() / 1000)
    }

    /// Clones what the template's fake home holds besides the fixture (made
    /// by a case's setup, such as ~/Downloads) into the workspace's fake home.
    static func cloneHome(of template: URL, into workspace: SandboxWorkspace) throws {
        let fm = FileManager.default
        let home = template.deletingLastPathComponent()
        for name in try fm.contentsOfDirectory(atPath: home.path).sorted()
        where name != template.lastPathComponent && name != "tmp" {
            let source = home.appendingPathComponent(name)
            let target = workspace.home.appendingPathComponent(name)
            try FixtureClone.clone(source, to: target)
            var isFolder: ObjCBool = false
            if fm.fileExists(atPath: source.path, isDirectory: &isFolder), isFolder.boolValue {
                try TreeTimes.copyFolderTimes(from: source, to: target)
            }
        }
    }

    /// Paths in the fake home that tools write on their own, whatever the
    /// command asked for: python's bytecode cache and history files.
    static let homeNoise = ["Library/Caches/com.apple.python", ".python_history", ".lesshst", ".viminfo", ".wget-hsts",
                            ".zsh_history", ".bash_history", ".sh_history"]

    /// Home changes without the noise paths and without folders that were
    /// added only to hold them (`~/Library` and `~/Library/Caches` for python).
    static func withoutNoise(_ changes: [TreeDiff.Change]) -> [TreeDiff.Change] {
        let kept = changes.filter { change in !homeNoise.contains { change.path == $0 || change.path.hasPrefix($0 + "/") } }
        func holdsNoise(_ change: TreeDiff.Change) -> Bool {
            change.kind == .added && change.after?.type == .directory && homeNoise.contains { $0.hasPrefix(change.path + "/") }
        }
        let real = kept.filter { !holdsNoise($0) }
        return kept.filter { change in
            !holdsNoise(change) || real.contains { $0.path.hasPrefix(change.path + "/") }
        }
    }
}
