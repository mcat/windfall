import CryptoKit
import Foundation

/// Recorded Chat Completions replies, so an eval can measure the remote path
/// without a live endpoint (research section 3.8: "The eval needs a
/// recorded-response mode for the remote path").
///
/// One entry per request body: `DIR/<first two hex>/<key>.json`, where the key
/// is the SHA-256 of the body's bytes (model, messages, sampling options and
/// response format). A changed prompt or option is a miss, never a stale
/// answer. Recording keeps the first reply for a key; replay reads it and
/// never opens a connection.
public struct RemoteRecording: Sendable, Hashable {
    public enum Mode: String, Sendable, Hashable, Codable {
        /// Send the request and save the reply.
        case record
        /// Answer from the saved reply; a miss is an error.
        case replay
    }

    public var directory: URL
    public var mode: Mode

    public init(directory: URL, mode: Mode) {
        self.directory = directory
        self.mode = mode
    }

    struct Entry: Codable, Sendable {
        var key: String
        var content: String
        var createdAt: String
    }

    /// SHA-256 of the request body, as lower-case hex.
    public static func key(forRequestBody body: Data) -> String {
        Data(SHA256.hash(data: body)).map { String(format: "%02x", $0) }.joined()
    }

    func url(for key: String) -> URL {
        directory.appending(path: String(key.prefix(2)), directoryHint: .isDirectory)
            .appending(path: key + ".json")
    }

    /// The recorded reply for `key`, or nil on a miss or an unreadable file.
    func load(_ key: String) -> String? {
        guard let data = try? Data(contentsOf: url(for: key)),
              let entry = try? JSONDecoder().decode(Entry.self, from: data),
              entry.key == key else { return nil }
        return entry.content
    }

    /// Saves the first reply for `key`. A failed write only costs a later
    /// miss, so it is ignored.
    func store(key: String, content: String) {
        let target = url(for: key)
        guard !FileManager.default.fileExists(atPath: target.path) else { return }
        try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let entry = Entry(key: key, content: content, createdAt: ISO8601DateFormatter().string(from: Date()))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(entry) else { return }
        try? data.write(to: target, options: .atomic)
    }

    /// SHA-256 over the entry file names and bytes, sorted by path, for the
    /// run fingerprint. Nil when the folder holds no entry.
    public func contentHash() -> String? {
        guard let walker = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil) else { return nil }
        var files: [URL] = []
        for case let url as URL in walker where url.pathExtension == "json" { files.append(url) }
        guard !files.isEmpty else { return nil }
        var hasher = SHA256()
        for url in files.sorted(by: { $0.path < $1.path }) {
            hasher.update(data: Data(url.lastPathComponent.utf8))
            if let data = try? Data(contentsOf: url) { hasher.update(data: data) }
        }
        return Data(hasher.finalize()).map { String(format: "%02x", $0) }.joined()
    }
}