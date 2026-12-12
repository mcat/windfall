import CryptoKit
import Foundation

/// What every suite returns: gates for the exit status, a human summary and full JSON.
public protocol SuiteReport: Encodable, Sendable {
    /// Every gate this run checked. The run passes when all of them pass.
    var gates: [GateResult] { get }
    /// A short summary for the terminal. `verbose` lists every row instead of the worst few.
    func summary(verbose: Bool) -> String
}

extension SuiteReport {
    public var passed: Bool { gates.allSatisfy(\.passed) }
}

/// An input file, recorded so two reports can be told apart later.
public struct InputFile: Codable, Sendable, Equatable {
    public var path: String
    /// Lines for JSONL and text files, files for a folder.
    public var count: Int
    /// SHA-256 of the content; for a folder, of its `*.json` files in name order.
    public var sha256: String

    public init(path: String, count: Int, sha256: String) {
        self.path = path
        self.count = count
        self.sha256 = sha256
    }

    /// Describes `url`, or nil when it does not exist.
    public static func describe(_ url: URL, display: String) -> InputFile? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return nil }
        if isDirectory.boolValue {
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? [])
                .filter { $0.hasSuffix(".json") }.sorted()
            var hasher = SHA256()
            for name in names {
                hasher.update(data: Data(name.utf8))
                hasher.update(data: (try? Data(contentsOf: url.appendingPathComponent(name))) ?? Data())
            }
            return InputFile(path: display, count: names.count, sha256: hex(hasher.finalize()))
        }
        let data = (try? Data(contentsOf: url)) ?? Data()
        let lines = data.reduce(0) { $1 == 0x0A ? $0 + 1 : $0 }
        return InputFile(path: display, count: lines, sha256: hex(SHA256.hash(data: data)))
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}

/// Header written at the top of every JSON report.
public struct RunInfo: Codable, Sendable, Equatable {
    public var suite: String
    public var date: String
    public var inputs: [InputFile]

    public init(suite: String, inputs: [InputFile], date: Date = Date()) {
        self.suite = suite
        self.inputs = inputs
        self.date = ISO8601DateFormatter().string(from: date)
    }
}

/// JSON and number formatting shared by the suites.
public enum SuiteFormat {
    /// Pretty, key-sorted JSON so diffs between runs stay readable.
    public static func json(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(value)
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    /// `part/whole` as a percentage with one decimal, or "n/a" for an empty whole.
    public static func percent(_ part: Int, _ whole: Int) -> String {
        guard whole > 0 else { return "n/a" }
        return String(format: "%.1f%%", Double(part) * 100 / Double(whole))
    }

    /// A ratio as a percentage, or "n/a".
    public static func percent(_ ratio: Double?) -> String {
        guard let ratio else { return "n/a" }
        return String(format: "%.1f%%", ratio * 100)
    }

    /// `part / whole`, nil for an empty whole.
    public static func ratio(_ part: Int, _ whole: Int) -> Double? {
        whole > 0 ? Double(part) / Double(whole) : nil
    }

    /// Pads `text` with spaces to `width` characters.
    public static func pad(_ text: String, _ width: Int) -> String {
        text.count >= width ? text : text + String(repeating: " ", count: width - text.count)
    }

    /// Shortens `text` to `limit` characters, marking the cut with "...".
    public static func clip(_ text: String, _ limit: Int = 90) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: "\\n")
        return flat.count <= limit ? flat : String(flat.prefix(limit - 3)) + "..."
    }
}
