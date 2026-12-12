import Darwin
import Foundation
import WindfallSandbox

/// Moves absolute paths a case's setup wrote into the fixture over to each
/// run's workspace.
///
/// A setup such as `git remote add origin ~/remote.git` stores the absolute
/// path of the workspace it ran in. Every later run clones the template into
/// a new workspace with another path, where the stored one no longer exists.
/// Both are `<temporary folder>/windfall-sandbox-<8 characters>/home`, so they
/// have the same length, and the bytes can be swapped in place, in text or
/// binary files alike. The files are found once, when the template is made.
struct HomeRelocation: Codable, Sendable, Equatable {
    /// The fake home the setup ran in.
    var home: String
    /// Files under the template's fake home that hold it, relative to that home.
    var files: [String]

    static let fileName = "relocate.json"
    /// Files larger than this are not read.
    static let maxBytes: Int64 = 8 << 20

    /// The files under `root` (a template's fake home) that hold `oldHome`, or nil when none do.
    static func find(in root: URL, oldHome: String) -> HomeRelocation? {
        let needle = Data(oldHome.utf8)
        var found: [String] = []
        for entry in TreeSnapshot.take(root).entries where entry.type == .file && entry.size <= maxBytes {
            guard let data = read(root.appendingPathComponent(entry.path).path), data.range(of: needle) != nil else { continue }
            found.append(entry.path)
        }
        return found.isEmpty ? nil : HomeRelocation(home: oldHome, files: found)
    }

    /// Rewrites the listed files under `newHome`, keeping their times. A run
    /// whose fixture folder has another name than the template's (a perturbed
    /// run's `proj-b`) finds the fixture's files under that name. A path to
    /// the fixture itself inside a file keeps the template's folder name; only
    /// the home part moves, which keeps the length.
    func apply(to newHome: String, fixture: (template: String, run: String)? = nil) throws {
        let old = Data(home.utf8)
        let new = Data(newHome.utf8)
        guard old.count == new.count else {
            throw FixtureBuilder.BuildError(description: "cannot move the setup's paths: \(home) and \(newHome) differ in length")
        }
        for file in files {
            var relative = file
            if let fixture, fixture.template != fixture.run,
               file == fixture.template || file.hasPrefix(fixture.template + "/") {
                relative = fixture.run + file.dropFirst(fixture.template.count)
            }
            let path = newHome + "/" + relative
            guard var data = Self.read(path) else { continue }
            let time = TreeTimes.modificationTime(path)
            var start = data.startIndex
            while let range = data.range(of: old, in: start..<data.endIndex) {
                data.replaceSubrange(range, with: new)
                start = range.upperBound
            }
            let fd = open(path, O_WRONLY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { throw FixtureBuilder.BuildError(description: "cannot open \(file) to move the setup's paths") }
            defer { close(fd) }
            let written = data.withUnsafeBytes { pwrite(fd, $0.baseAddress, data.count, 0) }
            guard written == data.count else { throw FixtureBuilder.BuildError(description: "cannot rewrite \(file)") }
            if let time { try TreeTimes.set(path, to: time) }
        }
    }

    /// SHA-256 of a file with every copy of ``home`` replaced by "~", so
    /// the same setup made in two workspaces hashes the same. Nil when the
    /// file cannot be read.
    func normalizedSHA256(of path: String) -> String? {
        guard var data = Self.read(path) else { return nil }
        let old = Data(home.utf8)
        let new = Data("~".utf8)
        var start = data.startIndex
        while let range = data.range(of: old, in: start..<data.endIndex) {
            data.replaceSubrange(range, with: new)
            start = range.lowerBound + new.count
        }
        return EvalHash.sha256(data)
    }

    /// A regular file's bytes, opened without following a link or blocking.
    static func read(_ path: String) -> Data? {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, Int64(info.st_size) <= maxBytes else { return nil }
        var data = Data(count: Int(info.st_size))
        let count = data.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, Int(info.st_size)) }
        return count == Int(info.st_size) ? data : nil
    }
}
