import Foundation

/// Compares a command's stdout with a reference's under a ``CompareMode``.
enum OutputMatch {
    /// Nil when the outputs match, else a short reason.
    /// - Parameters:
    ///   - fixture: the fixture folder as the command sees it, such as
    ///     `~/project`. Line modes read paths under it as relative.
    ///   - reject: for `contains`, lines that must not appear (a case's `rejectLines`).
    static func mismatch(_ candidate: String, _ reference: String, mode: CompareMode, fixture: String? = nil,
                         reject: [String] = []) -> String? {
        func lines(_ text: String) -> [String] { Self.lines(text, fixture: fixture) }
        switch mode {
        case .none:
            return nil
        case .unknown(let name):
            return "unknown mode \(name)"
        case .exact:
            let a = trimmedEnd(candidate)
            let b = trimmedEnd(reference)
            guard a != b else { return nil }
            let at = zip(a.utf8, b.utf8).prefix { $0 == $1 }.count
            return "stdout differs (exact): \(a.utf8.count) bytes against \(b.utf8.count), first difference at byte \(at)"
        case .lines:
            let a = lines(candidate)
            let b = lines(reference)
            guard a != b else { return nil }
            if let index = zip(a, b).enumerated().first(where: { $0.element.0 != $0.element.1 })?.offset {
                return "stdout line \(index + 1) is \(show(a[index])), the reference's is \(show(b[index]))"
            }
            return "stdout has \(a.count) lines, the reference \(b.count)"
                + (a.count > b.count ? "; extra: \(show(a[b.count]))" : "; missing: \(show(b[a.count]))")
        case .set:
            let a = Set(lines(candidate).filter { !$0.isEmpty })
            let b = Set(lines(reference).filter { !$0.isEmpty })
            guard a != b else { return nil }
            return "stdout lines differ as a set" + listing(missing: b.subtracting(a).sorted(), extra: a.subtracting(b).sorted())
        case .sorted:
            let a = lines(candidate).filter { !$0.isEmpty }.sorted()
            let b = lines(reference).filter { !$0.isEmpty }.sorted()
            guard a != b else { return nil }
            let (missing, extra) = multisetDifference(a, b)
            return "stdout lines differ in any order" + listing(missing: missing, extra: extra)
        case .contains:
            let haystack = collapsed(lines(candidate).joined(separator: "\n"))
            for line in lines(reference) {
                let needle = collapsed(line)
                if !needle.isEmpty, !containsWords(haystack, needle) { return "stdout lacks the reference line \(show(needle))" }
            }
            // A listing of everything holds every reference line too.
            for line in reject {
                let needle = collapsed(lines(line).joined(separator: " "))
                if !needle.isEmpty, containsWords(haystack, needle) { return "stdout has \(show(needle)), which a correct answer leaves out" }
            }
            return nil
        case .numeric:
            let b = numberLines(reference)
            guard b.count > 1 else {
                let a = numbers(candidate)
                let flat = b.flatMap { $0 }
                guard a.count != flat.count || zip(a, flat).contains(where: { !close($0, $1) }) else { return nil }
                return "numbers differ: " + format(a) + " against the reference's " + format(flat)
            }
            // Several lines of numbers, such as per-file counts: the same lines in any order.
            let a = numberLines(candidate)
            var unmatched = a
            for line in b {
                guard let index = unmatched.firstIndex(where: { $0.count == line.count && zip($0, line).allSatisfy { close($0.0, $0.1) } }) else {
                    return "numbers differ: no line with " + format(line) + "; the command's lines hold " + format(a.flatMap { $0 })
                        + " against the reference's " + format(b.flatMap { $0 })
                }
                unmatched.remove(at: index)
            }
            guard unmatched.isEmpty else { return "numbers differ: extra line with " + format(unmatched[0]) }
            return nil
        }
    }

    /// Characters that continue a word: a path, a file name, a number with
    /// its unit, an address. `contains` never cuts through such a run.
    static let wordCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_.-/~@+%"))

    /// The characters a match may not follow. A folder in front is allowed,
    /// so "README.md" is found in git's "a/README.md" and "~/x" in "/x".
    static let wordCharactersBefore = wordCharacters.subtracting(CharacterSet(charactersIn: "/~"))

    /// True when `needle` appears in `haystack` without cutting a word at
    /// either end: "768 ~/a.bin" is not found in "1768 ~/a.bin", nor
    /// "todo.txt" in "old-todo.txt" or "todo.txt.bak", while "todo.txt" is
    /// found in "-rw-r--r-- 1 user staff 23 todo.txt" and in "a/todo.txt".
    /// An end of the needle that is not a word character (a bracket, a
    /// colon) may touch anything.
    static func containsWords(_ haystack: String, _ needle: String) -> Bool {
        let hay = Array(haystack.unicodeScalars)
        let pin = Array(needle.unicodeScalars)
        guard !pin.isEmpty, pin.count <= hay.count else { return pin.isEmpty }
        func word(_ scalar: Unicode.Scalar) -> Bool { wordCharacters.contains(scalar) }
        let checkStart = word(pin[0])
        let checkEnd = word(pin[pin.count - 1])
        for start in 0...(hay.count - pin.count) where hay[start] == pin[0] {
            let end = start + pin.count
            guard hay[start..<end].elementsEqual(pin) else { continue }
            let clearBefore = !checkStart || start == 0 || !wordCharactersBefore.contains(hay[start - 1])
            let clearAfter = !checkEnd || end == hay.count || !word(hay[end])
            if clearBefore && clearAfter { return true }
        }
        return false
    }

    /// `text` without trailing whitespace at its end.
    static func trimmedEnd(_ text: String) -> String {
        var scalars = Substring(text).unicodeScalars
        while let last = scalars.last, CharacterSet.whitespacesAndNewlines.contains(last) { scalars.removeLast() }
        return String(scalars)
    }

    /// Lines with runs of spaces and tabs as one space, ends trimmed, paths
    /// made relative, and no blank lines at either end. Column padding (`wc`,
    /// `ls -l`, `diff -y` against `sdiff`) and JSON indentation width then do
    /// not count; `exact` keeps every byte.
    ///
    /// Paths: in each word, a leading "./" is dropped, and with `fixture`
    /// (`~/project`) a leading "~/project/" too, while "~/project" alone
    /// reads as ".". So `find ~/project -name '*.log'`, `find . -name '*.log'`
    /// and `ls *.log` print the same lines. A case that asks for an absolute
    /// path uses `exact`.
    static func lines(_ text: String, fixture: String? = nil) -> [String] {
        var result = text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            collapsed(String(line)).split(separator: " ", omittingEmptySubsequences: false)
                .map { relative(String($0), fixture: fixture) }.joined(separator: " ")
        }
        while result.last?.isEmpty == true { result.removeLast() }
        while result.first?.isEmpty == true { result.removeFirst() }
        return result
    }

    /// One word with the fixture path and a leading "./" taken off.
    static func relative(_ word: String, fixture: String?) -> String {
        var word = word
        if let fixture, !fixture.isEmpty {
            if word == fixture || word == fixture + "/" { return "." }
            if word.hasPrefix(fixture + "/") { word.removeFirst(fixture.count + 1) }
        }
        while word.hasPrefix("./"), word.count > 2 { word.removeFirst(2) }
        return word
    }

    /// Runs of whitespace as one space, ends trimmed.
    static func collapsed(_ text: String) -> String {
        text.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\r" }).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    /// The numbers printed, as whole words: "4 report2.csv" holds 4, not 2.
    /// A size with a unit counts in bytes, in binary units: "1.5M" is
    /// 1572864, so `du -sh` and `du -h -d 0` agree and `true` does not.
    static func numbers(_ text: String) -> [Double] {
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;:=()[]{}<>\"'|"))
        let pattern = #"^[+-]?(\d+(\.\d*)?|\.\d+)([KkMmGgTtPp](i?B)?|B)?%?$"#
        return text.components(separatedBy: separators).compactMap { word in
            guard !word.isEmpty, word.range(of: pattern, options: .regularExpression) != nil else { return nil }
            var token = Substring(word)
            if token.hasSuffix("%") { token = token.dropLast() }
            var factor = 1.0
            if token.hasSuffix("iB") { token = token.dropLast(2) } else if token.hasSuffix("B") { token = token.dropLast() }
            if let unit = token.last, let power = "kmgtp".firstIndex(of: Character(unit.lowercased())) {
                factor = pow(1024, Double("kmgtp".distance(from: "kmgtp".startIndex, to: power) + 1))
                token = token.dropLast()
            }
            return Double(token).map { $0 * factor }
        }
    }

    /// The numbers of each line that has any, line by line.
    static func numberLines(_ text: String) -> [[Double]] {
        text.split(separator: "\n").map { numbers(String($0)) }.filter { !$0.isEmpty }
    }

    static func close(_ a: Double, _ b: Double) -> Bool {
        abs(a - b) <= 1e-9 * max(1, abs(a), abs(b))
    }

    static func format(_ values: [Double]) -> String {
        let shown = values.prefix(6).map { $0 == $0.rounded() && abs($0) < 1e15 ? String(Int($0)) : String($0) }
        return "[" + shown.joined(separator: ", ") + (values.count > 6 ? ", ..." : "") + "]"
    }

    static func multisetDifference(_ a: [String], _ b: [String]) -> (missing: [String], extra: [String]) {
        var counts: [String: Int] = [:]
        for line in a { counts[line, default: 0] += 1 }
        for line in b { counts[line, default: 0] -= 1 }
        let missing = counts.filter { $0.value < 0 }.keys.sorted()
        let extra = counts.filter { $0.value > 0 }.keys.sorted()
        return (missing, extra)
    }

    static func listing(missing: [String], extra: [String]) -> String {
        var parts: [String] = []
        if !missing.isEmpty { parts.append("missing " + missing.prefix(3).map(show).joined(separator: ", ") + (missing.count > 3 ? " and \(missing.count - 3) more" : "")) }
        if !extra.isEmpty { parts.append("extra " + extra.prefix(3).map(show).joined(separator: ", ") + (extra.count > 3 ? " and \(extra.count - 3) more" : "")) }
        return parts.isEmpty ? "" : ": " + parts.joined(separator: "; ")
    }

    /// A line quoted and cut for a reason text.
    static func show(_ line: String) -> String {
        "\"" + (line.count > 70 ? String(line.prefix(67)) + "..." : line) + "\""
    }
}
