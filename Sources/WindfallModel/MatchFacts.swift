import Foundation

/// Facts windfall reads from grep-style output (`path:line:text`, `path:text`
/// or `grep -c`'s `path:count`), so "which file has the most" does not depend
/// on the small model counting: how many matching lines, in how many files,
/// and the files with the most.
struct MatchFacts: Sendable, Equatable {
    /// Matching lines in all.
    var matches: Int
    /// Files with at least one match, most matches first; ties keep output order.
    var files: [(path: String, count: Int)]

    static func == (a: MatchFacts, b: MatchFacts) -> Bool {
        a.matches == b.matches && a.files.map(\.path) == b.files.map(\.path) && a.files.map(\.count) == b.files.map(\.count)
    }

    /// Files named in the sentence, at most.
    static let namedFiles = 3

    /// One line for the prompt, e.g. "4 matching lines in 3 files. Most: src/app.py (2), tests/a.py (1), src/b.py (1)."
    var sentence: String {
        let lines = "\(matches) matching \(matches == 1 ? "line" : "lines")"
        let where_ = files.count == 1 ? "in 1 file: \(files[0].path)." : "in \(files.count) files."
        guard files.count > 1 else { return lines + " " + where_ }
        let named = files.prefix(Self.namedFiles).map { "\($0.path) (\($0.count))" }.joined(separator: ", ")
        return lines + " " + where_ + " Most: " + named + "."
    }

    /// `path:line:text`, `path:text` or `path:count`. The path has no spaces
    /// and looks like a file: it has a dot or a slash.
    static let line = try! NSRegularExpression(pattern: #"^([^\s:]*[./][^\s:]*):(?:(\d+)(?::|$))?"#)

    /// The facts of grep-style output, or nil when most lines are not in that form.
    static func read(_ output: String) -> MatchFacts? {
        let lines = output.split(separator: "\n").map(String.init).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard lines.count >= 2 else { return nil }
        var counts: [String: Int] = [:]
        var order: [String] = []
        var matched = 0
        for text in lines {
            guard let match = line.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let pathRange = Range(match.range(at: 1), in: text) else { continue }
            let path = String(text[pathRange])
            // `path:count` from grep -c counts that many lines; anything else is one line.
            var weight = 1
            if let numberRange = Range(match.range(at: 2), in: text), numberRange.upperBound == text.endIndex,
               let number = Int(text[numberRange]) {
                weight = number
            }
            matched += 1
            if counts[path] == nil { order.append(path) }
            counts[path, default: 0] += weight
        }
        // Most lines must have the form, or this is not grep output.
        guard matched * 5 >= lines.count * 4 else { return nil }
        let files = order.enumerated()
            .map { (index: $0.offset, path: $0.element, count: counts[$0.element] ?? 0) }
            .filter { $0.count > 0 }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.index < $1.index }
            .map { (path: $0.path, count: $0.count) }
        guard !files.isEmpty else { return nil }
        return MatchFacts(matches: files.reduce(0) { $0 + $1.count }, files: files)
    }
}
