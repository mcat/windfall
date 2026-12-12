import Foundation
import WindfallKit

/// Finds template text that was never filled in, such as `<file>` or `/path/to/`.
enum PlaceholderRules {
    private static let patterns: [(regex: String, options: String.CompareOptions)] = [
        (#"<[A-Za-z][A-Za-z0-9_.\-]*>"#, []),
        (#"/path/to\b"#, [.caseInsensitive]),
        (#"\bYOUR_[A-Za-z0-9_]+"#, [.caseInsensitive]),
        (#"\byour-[a-z][a-z0-9-]*"#, []),
        (#"\bexample\.(com|org|net)\b"#, [.caseInsensitive]),
    ]

    static func check(_ command: String) -> [ValidationIssue] {
        var found: [String] = []
        for (regex, options) in patterns {
            var searchRange = command.startIndex..<command.endIndex
            while let range = command.range(of: regex, options: options.union(.regularExpression), range: searchRange) {
                let text = String(command[range])
                if !found.contains(text) { found.append(text) }
                searchRange = range.upperBound..<command.endIndex
            }
        }
        return found.map {
            ValidationIssue(severity: .warning, message: "\($0) looks like a placeholder",
                            fixHint: "replace \($0) with a real value")
        }
    }
}
