import Foundation

// Reads the options out of git's man pages. They are man(7) pages generated
// from AsciiDoc, so options are bold text (`\fB\-\-force\fR`) rather than
// mdoc macros, and values are written `--repo=<repository>`, `-o <option>` or
// `--exec-path[=<path>]`.

/// Builds a ``FlagTable`` from a git man page.
enum GitManFlagParser {
    private static let noPrefix = Array("[no-]".utf8)

    /// What one reading of a git page gives.
    struct Page {
        /// The table, or nil when the page lists no option.
        var table: FlagTable?
        /// Commands whose options this one also takes (`delegates`).
        var delegates: [String]
        /// Command lines from the EXAMPLES section (`ManPageExamples.git`).
        var examples: [String] = []
    }

    /// The table, or nil when the page lists no option. Every page also gets
    /// `-h` and `--help`, which git accepts for any command.
    static func parse(_ text: String, utility: String, source: String) -> FlagTable? {
        read(text, utility: utility, source: source).table
    }

    /// The table and the delegated commands, from one pass over the page.
    static func read(_ text: String, utility: String, source: String) -> Page {
        var table = FlagTable(utility: utility, source: source)
        var decoded: [String] = []
        var examples: [String] = []
        var inExamples = false
        table.permutes = true
        table.negatable = true
        var previousWasParagraph = false
        var pendingTerm: [String] = []
        var description = ""
        func finishTerm() {
            if let summary = FlagHints.firstSentence(description) {
                for flag in pendingTerm { table.setSummary(summary, for: flag) }
            }
            pendingTerm = []
            description = ""
        }
        for raw in RoffText.logicalLines(text) {
            if raw.hasPrefix(".\\\"") { continue }
            if raw.hasPrefix(".") || raw.hasPrefix("'") {
                if raw.hasPrefix(".SH") { inExamples = raw.contains("EXAMPLE") }
                if raw.hasPrefix(".PP") || raw.hasPrefix(".TP") || raw.hasPrefix(".SH") {
                    finishTerm()
                    previousWasParagraph = !raw.hasPrefix(".SH")
                } else if !raw.hasPrefix(".RS"), !raw.hasPrefix(".sp") {
                    previousWasParagraph = false
                }
                continue
            }
            var line = RoffText.decode(raw)
            decoded.append(line)
            if inExamples, let example = ManPageExamples.gitExample(line) { examples.append(example) }
            guard line.utf8.contains(UInt8(ascii: "-")) else {
                if !pendingTerm.isEmpty, !previousWasParagraph {
                    description += (description.isEmpty ? "" : " ") + line
                    if description.contains(". ") || description.hasSuffix(".") || description.count > 160 { finishTerm() }
                }
                previousWasParagraph = false
                continue
            }
            if line.utf8.contains(UInt8(ascii: "[")), Bytes.contains(Array(line.utf8), noPrefix) {
                line = line.replacingOccurrences(of: "[no-]", with: "")
            }
            let found = options(in: line)
            for (flag, spec) in found {
                // git has no single-dash words; `-vv` or `-am` in the text are combined letters.
                if !flag.hasPrefix("--"), flag.count > 2 { table.addLetters(of: flag) } else { table.add(flag, spec) }
            }
            if previousWasParagraph {
                pendingTerm = found.map(\.0)
                previousWasParagraph = false
            } else if !pendingTerm.isEmpty {
                description += (description.isEmpty ? "" : " ") + line
                if description.contains(". ") || description.hasSuffix(".") || description.count > 160 { finishTerm() }
            }
        }
        finishTerm()
        let delegated = delegates(decodedLines: decoded)
        guard !table.isEmpty else { return Page(table: nil, delegates: delegated, examples: examples) }
        table.add("-h")
        table.add("--help")
        return Page(table: table, delegates: delegated, examples: examples)
    }

    /// Options written in one line of plain text.
    static func options(in line: String) -> [(String, FlagSpec)] {
        OptionTokens.scan(line).compactMap { token in
            guard MdocState.isOptionName(token.name) else { return nil }
            var spec = FlagSpec()
            if let value = token.value {
                spec.value = value.hasPrefix("[") ? .optional : .required
                spec.valueName = valueName(value)
            }
            return (token.name, spec)
        }
    }

    /// The name in a value as written: `refname` for `=<refname>[:<expect>]`, `when` for `[=when]`.
    static func valueName(_ value: String) -> String? {
        if let open = value.firstIndex(of: "<"), let close = value[open...].firstIndex(of: ">") {
            return String(value[value.index(after: open)..<close])
        }
        let name = value.trimmingCharacters(in: CharacterSet(charactersIn: " []=()"))
        return name.isEmpty ? nil : name
    }

    /// Pages whose commands also take the options of another command, by the
    /// words that say so. Their tables include that command's options.
    static func delegates(_ text: String) -> [String] {
        delegates(decodedLines: RoffText.logicalLines(text).map { RoffText.decode($0) })
    }

    private static func delegates(decodedLines: [String]) -> [String] {
        // ASCII lowercase bytes with a space between lines; the phrases are ASCII.
        var text: [UInt8] = []
        for line in decodedLines {
            for byte in line.utf8 { text.append((65...90).contains(byte) ? byte + 32 : byte) }
            text.append(32)
        }
        func has(_ phrase: String) -> Bool { Bytes.contains(text, Array(phrase.utf8)) }
        let log = has("log-options") || has("log options") || has("git log")
        let diff = has("diff-options") || has("diff options") || has("git diff")
        return (log ? ["log"] : []) + (diff ? ["diff", "diff-tree"] : []) + (has("rev-list") ? ["rev-list"] : [])
    }
}

/// Byte search, much faster than `String.contains` on long text.
enum Bytes {
    /// True when `needle` occurs in `haystack`.
    static func contains(_ haystack: [UInt8], _ needle: [UInt8]) -> Bool {
        guard let first = needle.first, haystack.count >= needle.count else { return needle.isEmpty }
        var index = 0
        let last = haystack.count - needle.count
        while index <= last {
            if haystack[index] == first {
                var offset = 1
                while offset < needle.count, haystack[index + offset] == needle[offset] { offset += 1 }
                if offset == needle.count { return true }
            }
            index += 1
        }
        return false
    }
}

extension FlagTable {
    /// Sets the description of a documented option, keeping the first one found.
    mutating func setSummary(_ summary: String, for flag: String) {
        if flag.hasPrefix("--") {
            if longs[flag]?.summary == nil { longs[flag]?.summary = summary }
        } else if flag.count == 2, let letter = flag.dropFirst().first {
            if shorts[letter]?.summary == nil { shorts[letter]?.summary = summary }
        } else if words[flag]?.summary == nil {
            words[flag]?.summary = summary
        }
    }

    /// Adds every option of `other`, as when `git show` takes `git log` options.
    mutating func merge(_ other: FlagTable) {
        for (flag, spec) in other.allFlags { add(flag, spec) }
    }
}
