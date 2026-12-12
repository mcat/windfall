import CryptoKit
import Foundation

/// Hashes and stable encodings for run fingerprints, cache keys and seeds.
enum EvalHash {
    /// Lowercase hex SHA-256 of some bytes.
    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func sha256(_ text: String) -> String {
        sha256(Data(text.utf8))
    }

    /// SHA-256 of a file, or nil when it can't be read.
    static func sha256(fileAt url: URL) -> String? {
        (try? Data(contentsOf: url, options: .mappedIfSafe)).map(sha256)
    }

    /// JSON with sorted keys and no escaped slashes, so equal values give equal bytes.
    static func canonicalJSON<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    /// SHA-256 of the canonical JSON of a value. Empty when it can't be encoded.
    static func sha256<T: Encodable>(json value: T) -> String {
        (try? canonicalJSON(value)).map(sha256) ?? ""
    }

    /// 64-bit FNV-1a. Swift's own `Hasher` is seeded per process, so seeds
    /// derived from text use this instead.
    static func fnv1a(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }

    /// A short id for a recipe, stable while its request and command stay the same.
    static func recipeID(request: String, command: String) -> String {
        "r-" + sha256(request + "\n" + command).prefix(10)
    }
}
