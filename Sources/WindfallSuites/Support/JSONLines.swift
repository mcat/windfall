import Foundation

/// An error a suite reports to the user: a missing file, a bad line, a bad flag.
public struct SuiteError: Error, Sendable, Equatable, CustomStringConvertible {
    public var description: String

    public init(_ description: String) {
        self.description = description
    }
}

/// Reads JSON Lines files: one JSON object per line, blank lines skipped.
public enum JSONLines {
    /// Decodes every non-blank line of `text`. A bad line throws with its number.
    public static func decode<T: Decodable>(_ type: T.Type, from text: String, source: String) throws -> [T] {
        let decoder = JSONDecoder()
        var out: [T] = []
        for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            do {
                out.append(try decoder.decode(T.self, from: Data(trimmed.utf8)))
            } catch {
                throw SuiteError("\(source) line \(number + 1): \(describe(error))")
            }
        }
        return out
    }

    /// Reads and decodes a file.
    public static func load<T: Decodable>(_ type: T.Type, from url: URL) throws -> [T] {
        let text: String
        do {
            text = try String(contentsOf: url, encoding: .utf8)
        } catch {
            throw SuiteError("cannot read \(url.path): \(error.localizedDescription)")
        }
        return try decode(type, from: text, source: url.lastPathComponent)
    }

    static func describe(_ error: Error) -> String {
        switch error {
        case DecodingError.keyNotFound(let key, _): return "missing key \(key.stringValue)"
        case DecodingError.typeMismatch(_, let context), DecodingError.valueNotFound(_, let context),
             DecodingError.dataCorrupted(let context):
            let path = context.codingPath.map(\.stringValue).joined(separator: ".")
            return path.isEmpty ? context.debugDescription : "\(path): \(context.debugDescription)"
        default: return error.localizedDescription
        }
    }
}
