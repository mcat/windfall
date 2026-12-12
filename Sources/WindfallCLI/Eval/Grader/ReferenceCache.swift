import Foundation

/// Reference results on disk, one JSON file per key, so regrading and
/// self-checks do not run every reference again.
///
/// A key covers the grader and fixture builder versions, the runner
/// (profile, limits, PATH, developer tools, OS build), the UTC day, a digest
/// of the fixture template after any setup (every path, mode, size, content
/// and time), the folder name, stdin, `check` and the command
/// (``ExecGrader/observationKey(_:testCase:variant:folder:)``). Changing any
/// of them misses the cache, so a stale result is never used: a setup whose
/// files depend on the moment it ran (`touch -t $(date -v-2H ...)`) gives
/// another digest at another moment. Only runs the runner finished cleanly
/// are stored.
struct ReferenceCache: Sendable {
    let directory: URL

    /// The default folder: `.cache/grader` next to the eval file (gitignored).
    static func directory(for evalFile: URL) -> URL {
        evalFile.deletingLastPathComponent().appendingPathComponent(".cache/grader", isDirectory: true)
    }

    func url(_ key: String) -> URL {
        directory.appendingPathComponent(key + ".json")
    }

    func load(_ key: String) -> CommandObservation? {
        guard let data = try? Data(contentsOf: url(key)) else { return nil }
        return try? JSONDecoder().decode(CommandObservation.self, from: data)
    }

    func store(_ observation: CommandObservation, key: String) {
        guard observation.runnerFailure == nil else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try EvalHash.canonicalJSON(observation).write(to: url(key), options: .atomic)
        } catch {
            // A cache that cannot be written only costs time.
        }
    }
}
