import Foundation

/// The placeholder format for the text components an eval config can replace.
///
/// A template is text with `{name}` placeholders. Values are inserted once and
/// literally: braces inside a value are never read as placeholders, and an
/// unknown placeholder stays as written.
///
/// A line may begin with guards such as `{issues?}`. The line is left out when
/// that placeholder has no value. A line made only of placeholders is left out
/// when all of them are empty. Any other line is kept, so a template can hold
/// blank lines and fixed text.
struct PromptTemplate: Sendable, Hashable {
    var text: String

    /// Renders the template.
    /// - Parameters:
    ///   - values: placeholder name to its text, without braces.
    ///   - present: names that count as present for `{name?}` guards. A
    ///     placeholder can be present and still render empty.
    func render(values: [String: String], present: Set<String>) -> String {
        text.components(separatedBy: "\n").compactMap { line -> String? in
            var line = line
            while let guardName = Self.leadingGuard(line) {
                guard present.contains(guardName.name) else { return nil }
                line.removeFirst(guardName.length)
            }
            let rendered = Self.substitute(line, values: values)
            if Self.isPlaceholderOnly(line), rendered.isEmpty { return nil }
            return rendered
        }.joined(separator: "\n")
    }

    /// `{name?}` at the start of `line`, with its character length.
    private static func leadingGuard(_ line: String) -> (name: String, length: Int)? {
        guard line.hasPrefix("{"), let close = line.firstIndex(of: "}") else { return nil }
        let name = line[line.index(after: line.startIndex)..<close]
        guard name.hasSuffix("?") else { return nil }
        let bare = name.dropLast()
        guard isName(bare) else { return nil }
        return (String(bare), line.distance(from: line.startIndex, to: line.index(after: close)))
    }

    /// True when `line` is one or more `{name}` placeholders and nothing else.
    private static func isPlaceholderOnly(_ line: String) -> Bool {
        var rest = Substring(line)
        var sawOne = false
        while !rest.isEmpty {
            guard rest.hasPrefix("{"), let close = rest.firstIndex(of: "}") else { return false }
            guard isName(rest[rest.index(after: rest.startIndex)..<close]) else { return false }
            sawOne = true
            rest = rest[rest.index(after: close)...]
        }
        return sawOne
    }

    private static func isName(_ name: Substring) -> Bool {
        !name.isEmpty && name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    /// One pass, so a value that contains `{command}` is not read again.
    private static func substitute(_ line: String, values: [String: String]) -> String {
        var out = ""
        var i = line.startIndex
        while i < line.endIndex {
            if line[i] == "{", let close = line[i...].firstIndex(of: "}") {
                let name = String(line[line.index(after: i)..<close])
                if let value = values[name] {
                    out += value
                    i = line.index(after: close)
                    continue
                }
            }
            out.append(line[i])
            i = line.index(after: i)
        }
        return out
    }
}