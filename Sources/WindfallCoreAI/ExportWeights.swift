import CryptoKit
import Foundation

/// Checks an export's weights against the hash the exporter wrote.
///
/// Each `.aimodel` bundle holds `main.mlirb`, the weights, and `main.hash`,
/// the 32-byte SHA-256 of `main.mlirb`. Core AI names its compiled copy in
/// `~/Library/Caches/coreai-cache/` after that hash and never reads the
/// weights again once the copy exists, so a truncated or half-copied
/// `main.mlirb` would still load and answer like the real model, while the
/// manifest, and so the run fingerprint and cache keys, record a different
/// export. Hashing the weights before loading stops that.
///
/// Hashing takes about a second per 2 GB. A file that passed is remembered
/// by path, size and modification time in `stamps`, so later loads skip it
/// until the file changes.
public enum ExportWeights {
    /// `~/Library/Caches/windfall/verified-weights/`.
    public static var defaultStamps: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appending(path: "windfall/verified-weights", directoryHint: .isDirectory)
    }

    /// Throws `CoreAIStandInError` when a `main.mlirb` does not match its
    /// `main.hash`, or a bundle has one without the other.
    /// - Parameter stamps: where to remember files that passed; nil checks every time.
    public static func verify(folder: URL, stamps: URL? = defaultStamps) throws {
        let fm = FileManager.default
        let bundles = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])
            .filter { $0.pathExtension == "aimodel" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !bundles.isEmpty else { throw CoreAIStandInError("\(folder.path) has no .aimodel bundle") }
        for bundle in bundles {
            let weights = bundle.appending(path: "main.mlirb")
            let hashFile = bundle.appending(path: "main.hash")
            let name = "\(bundle.lastPathComponent)/main.mlirb"
            switch (fm.fileExists(atPath: weights.path), fm.fileExists(atPath: hashFile.path)) {
            case (false, false): continue
            case (true, false): throw CoreAIStandInError("\(bundle.path) has main.mlirb but no main.hash to check it against; re-export it")
            case (false, true): throw CoreAIStandInError("\(bundle.path) has main.hash but no main.mlirb; re-export it")
            case (true, true): break
            }
            let expected = try Data(contentsOf: hashFile)
            guard expected.count == 32 else { throw CoreAIStandInError("\(hashFile.path) is not a SHA-256 hash; re-export it") }
            let target = weights.resolvingSymlinksInPath()
            let values = try target.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let stamp = stamps.map { folder in
                let key = "\(target.path)\u{0}\(values.fileSize ?? -1)\u{0}\(values.contentModificationDate?.timeIntervalSince1970 ?? 0)\u{0}\(expected.hex)"
                return folder.appending(path: SHA256.hash(data: Data(key.utf8)).hex)
            }
            if let stamp, fm.fileExists(atPath: stamp.path) { continue }
            guard try sha256(of: target) == expected else {
                throw CoreAIStandInError("\(name) in \(folder.path) does not match its main.hash: the file is damaged or incomplete; re-export or copy it again")
            }
            if let stamp {
                // A failed write only costs a check on the next load.
                try? fm.createDirectory(at: stamp.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? Data().write(to: stamp)
            }
        }
    }

    /// SHA-256 of a file, read in 8 MB pieces.
    static func sha256(of url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 8 * 1024 * 1024), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return Data(hasher.finalize())
    }
}
