import Darwin
import Foundation
import WindfallApp
import WindfallSandbox

/// Writes one grading fixture template: a layout, then a case's own files,
/// variant b changes and times.
///
/// Git runs here, outside the sandbox, so it only ever sees the layout's
/// fixed files and, with `commit`, a spec's files; case paths may not touch
/// `.git`. Everything else a case adds is written after the last git call.
/// No command of a case runs here.
enum FixtureBuilder {
    struct BuildError: Error, CustomStringConvertible {
        var description: String
    }

    /// Writes the template into the new folder `folder`; its parent must exist.
    static func build(_ kind: SandboxFixtures.Kind, variant: SandboxFixtures.Variant, testCase: EvalCase?,
                      clock: FixtureClock, into folder: URL) throws {
        let spec = variant == .b ? testCase?.variantB : nil
        if let problems = testCase?.gradingProblems, !problems.isEmpty {
            throw BuildError(description: problems.joined(separator: "; "))
        }
        let layout = FixtureLayout.layout(variant, base: spec?.base)
        let removed = spec?.remove ?? []
        func isRemoved(_ path: String) -> Bool { removed.contains { path == $0 || path.hasPrefix($0 + "/") } }
        let files = layout.files.filter { !isRemoved($0.key) }
        let times = TimeTable(layout: layout, testCase: testCase, spec: spec, clock: clock)

        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        try write(files, into: folder)
        // Times before `git add`, so the index records the same times the files keep.
        try times.apply(to: folder, paths: Array(files.keys))

        var specWritten = false
        if kind == .repo {
            let git = GitRunner(folder: folder, clock: clock)
            try git.run(["init", "-q", "-b", "main"])
            var committed: Set<String> = []
            for commit in layout.commits {
                let paths = (commit.paths ?? files.keys.sorted()).filter { files[$0] != nil && !committed.contains($0) }
                guard !paths.isEmpty else { continue }
                try git.run(["add", "--"] + paths)
                try git.commit(commit.message, offset: commit.offset, author: commit.author)
                committed.formUnion(paths)
            }
            if let spec, spec.commit == true {
                try writeSpec(spec, into: folder)
                try times.apply(to: folder, paths: Array(spec.addedFiles.keys) + spec.addedFolders + Array((spec.sizes ?? [:]).keys))
                try git.run(["add", "-A", "--", "."])
                try git.commit("Add the variant files", offset: -FixtureLayout.day, author: .fixture)
                specWritten = true
            }
            if files["todo.txt"] != nil {
                try Data(layout.todoEdit.utf8).write(to: folder.appendingPathComponent("todo.txt"))
            }
            for (name, revision) in layout.branches {
                try git.run(["branch", name, revision])
            }
            for name in spec?.branches ?? [] {
                try git.run(["branch", name])
            }
            // Commits made inside the sandbox get this identity, not the account's.
            for (key, value) in [("user.name", "windfall eval"), ("user.email", "eval@example.invalid"),
                                 ("maintenance.auto", "false"), ("gc.auto", "0")] {
                try git.run(["config", key, value])
            }
        }

        if let extra = testCase?.files {
            for (path, contents) in extra { try EvalFixtures.checkExtraFile(path, contents, caseID: testCase?.id ?? "") }
            try write(extra.filter { !isRemoved($0.key) }, into: folder)
        }
        if let spec, !specWritten { try writeSpec(spec, into: folder) }
        for path in removed {
            let url = folder.appendingPathComponent(path)
            if TreeTimes.modificationTime(url.path) != nil { try fm.removeItem(at: url) }
        }
        for (path, target) in (spec?.links ?? [:]).sorted(by: { $0.key < $1.key }) {
            let url = folder.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.removeItem(at: url)
            try fm.createSymbolicLink(atPath: url.path, withDestinationPath: target)
        }
        try times.applyEverywhere(in: folder)
        for (path, mode) in (spec?.modes ?? [:]).sorted(by: { $0.key < $1.key }) {
            guard let bits = Int(mode, radix: 8) else { continue }
            let url = folder.appendingPathComponent(path)
            guard chmod(url.path, mode_t(bits)) == 0 else {
                throw BuildError(description: "cannot set mode \(mode) on \(path): \(String(cString: strerror(errno)))")
            }
        }
    }

    /// Writes the decoy folder (``FixtureLayout/decoyFiles``) into the new
    /// folder `folder`, with its big file and the decoys' times.
    static func buildDecoys(into folder: URL, clock: FixtureClock) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        try write(FixtureLayout.decoyFiles, into: folder)
        // Real blocks, not a sparse file: `du` and `stat` must agree on its size.
        let big = folder.appendingPathComponent(FixtureLayout.decoyBigFile.path)
        try Data(repeating: 0x2e, count: FixtureLayout.decoyBigFile.bytes).write(to: big)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: big.path)
        for entry in TreeSnapshot.take(folder).entries {
            let path = entry.path == "." ? folder.path : folder.appendingPathComponent(entry.path).path
            let offset = FixtureLayout.decoyTimes[entry.path] ?? FixtureLayout.decoyOldTime
            try TreeTimes.set(path, to: clock.defaultDate(offset))
        }
    }

    /// Writes files with mode 644, making folders as needed. Never writes through a link.
    static func write(_ files: [String: String], into folder: URL) throws {
        let fm = FileManager.default
        for (path, contents) in files.sorted(by: { $0.key < $1.key }) {
            let url = folder.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let type = try? fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType, type == .typeSymbolicLink {
                try fm.removeItem(at: url)
            }
            try Data(contents.utf8).write(to: url)
            try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        }
    }

    /// Writes a spec's files, folders and sizes.
    static func writeSpec(_ spec: VariantSpec, into folder: URL) throws {
        let fm = FileManager.default
        try write(spec.addedFiles, into: folder)
        for path in spec.addedFolders {
            try fm.createDirectory(at: folder.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        for (path, size) in (spec.sizes ?? [:]).sorted(by: { $0.key < $1.key }) {
            let url = folder.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !fm.fileExists(atPath: url.path) { try write([path: ""], into: folder) }
            let handle = try FileHandle(forUpdating: url)
            defer { try? handle.close() }
            try handle.truncate(atOffset: UInt64(size))
        }
    }

    /// git on a template, with no outside config, no hooks and pinned identities and dates.
    struct GitRunner {
        var folder: URL
        var clock: FixtureClock

        func environment(date: String? = nil, author: FixtureLayout.GitIdentity = .fixture) -> [String: String] {
            var env = GitEnvironment.isolated()
            env["GIT_AUTHOR_NAME"] = author.name
            env["GIT_AUTHOR_EMAIL"] = author.email
            env["GIT_COMMITTER_NAME"] = FixtureLayout.GitIdentity.fixture.name
            env["GIT_COMMITTER_EMAIL"] = FixtureLayout.GitIdentity.fixture.email
            let when = date ?? FixtureLayout.pinnedCommitDate
            env["GIT_AUTHOR_DATE"] = when
            env["GIT_COMMITTER_DATE"] = when
            return env
        }

        func run(_ arguments: [String], environment: [String: String]? = nil) throws {
            let base = ["-C", folder.path, "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null",
                        "-c", "core.fsmonitor=false", "-c", "maintenance.auto=false", "-c", "gc.auto=0"]
            guard let result = ProcessCapture.run("/usr/bin/git", base + arguments, timeout: 30,
                                                  environment: environment ?? self.environment()),
                  result.status == 0 else {
                throw BuildError(description: "could not set up the git fixture (git \(arguments.joined(separator: " ")))")
            }
        }

        func commit(_ message: String, offset: Int?, author: FixtureLayout.GitIdentity) throws {
            let date = offset.map { "@\(Int(clock.defaultDate($0).timeIntervalSince1970)) +0000" }
            try run(["commit", "-q", "-m", message], environment: environment(date: date, author: author))
        }
    }
}

/// The modification time of every path in a template.
struct TimeTable {
    var layout: FixtureLayout
    /// Case and spec times, already read.
    var overrides: [String: Date]
    var clock: FixtureClock

    init(layout: FixtureLayout, testCase: EvalCase?, spec: VariantSpec?, clock: FixtureClock) {
        self.layout = layout
        self.clock = clock
        var overrides: [String: Date] = [:]
        for (path, text) in (testCase?.mtimes ?? [:]).merging(spec?.mtimes ?? [:], uniquingKeysWith: { _, spec in spec }) {
            if let date = clock.date(text) { overrides[path] = date }
        }
        self.overrides = overrides
    }

    func date(_ path: String, isFolder: Bool) -> Date {
        if let date = overrides[path] { return date }
        if let offset = layout.times[path] { return clock.defaultDate(offset) }
        return clock.defaultDate(isFolder ? FixtureLayout.otherFolderTime : FixtureLayout.otherFileTime)
    }

    /// Sets the times of these paths (files, or folders without the trailing "/").
    func apply(to folder: URL, paths: [String]) throws {
        for path in paths {
            let absolute = folder.appendingPathComponent(path).path
            guard TreeTimes.modificationTime(absolute) != nil else { continue }
            try TreeTimes.set(absolute, to: date(path, isFolder: false))
        }
    }

    /// Sets the time of every entry, the folder itself and `.git` included.
    /// Everything in `.git` gets one time a minute after the newest other
    /// entry, so git never sees a file as newer than its index.
    func applyEverywhere(in folder: URL) throws {
        let entries = TreeSnapshot.take(folder).entries
        var newest = clock.defaultDate(5 * FixtureLayout.minute)
        var gitPaths: [String] = []
        for entry in entries {
            if entry.path == ".git" || entry.path.hasPrefix(".git/") {
                gitPaths.append(entry.path)
                continue
            }
            let when = date(entry.path, isFolder: entry.type == .directory)
            newest = max(newest, when.addingTimeInterval(60))
            try TreeTimes.set(entry.path == "." ? folder.path : folder.appendingPathComponent(entry.path).path, to: when)
        }
        for path in gitPaths {
            try TreeTimes.set(folder.appendingPathComponent(path).path, to: newest)
        }
    }
}
