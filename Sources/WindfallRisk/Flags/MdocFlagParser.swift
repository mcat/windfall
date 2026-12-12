import Foundation

// Reads the options out of an mdoc(7) page, the format of most BSD and Apple
// man pages. Options are marked up with `.Fl` (`.Fl l` prints `-l`), their
// values with `.Ar`, and optional parts with `.Op`.

/// Builds a ``FlagTable`` from the text of an mdoc page.
enum MdocFlagParser {
    /// mdoc macros that may appear after the first word of a macro line.
    static let callable: Set<String> = [
        "Ac", "Ad", "An", "Ao", "Ap", "Aq", "Ar", "At", "Bc", "Bo", "Bq", "Brc", "Bro", "Brq", "Bsx", "Bx", "Cd",
        "Cm", "Dc", "Do", "Dq", "Dv", "Dx", "Ec", "Em", "En", "Eo", "Er", "Es", "Ev", "Fa", "Fc", "Fl", "Fn", "Fo",
        "Fr", "Ft", "Fx", "Ic", "In", "It", "Lb", "Li", "Lk", "Ms", "Mt", "Nm", "No", "Ns", "Nx", "Oc", "Oo", "Op",
        "Ot", "Ox", "Pa", "Pc", "Pf", "Po", "Pq", "Qc", "Ql", "Qo", "Qq", "Sc", "Sm", "So", "Sq", "St", "Sx", "Sy",
        "Ta", "Tn", "Ux", "Va", "Vt", "Xc", "Xo", "Xr",
    ]
    /// Punctuation mdoc treats as a separator rather than an argument.
    static let delimiters: Set<String> = ["(", "[", ")", "]", ".", ",", ";", ":", "?", "!", "|"]
    /// Macros that, right after an option, mark up its value.
    static let valueMacros: Set<String> = [
        "Ar", "Pa", "Cm", "Li", "Ic", "Va", "Dq", "Sq", "Qq", "Ql", "Do", "So", "Qo", "Em", "Sy", "Ev", "Dv", "Ad",
        "Ms", "Fa", "Aq", "Ao", "Pq", "Brq", "Bq",
    ]
    /// Value names that mean the first operand is a subcommand.
    static let verbNames: Set<String> = ["verb", "command", "subcommand", "cmd", "action", "operation"]

    /// True when the page is mdoc: it has `.Dd` or `.Dt` and section headers.
    static func isMdoc(_ text: String) -> Bool {
        let head = text.prefix(8000)
        return (head.contains("\n.Dd") || head.hasPrefix(".Dd") || head.contains("\n.Dt")) && text.contains("\n.Sh ")
    }

    /// The table, or nil when the page is not mdoc, does not name `utility`
    /// in its NAME section, or documents no option.
    static func parse(_ text: String, utility: String, source: String) -> FlagTable? {
        guard isMdoc(text) else { return nil }
        var state = MdocState()
        let lines = RoffText.logicalLines(text)
        for (index, line) in lines.enumerated() {
            state.read(line, next: { nextMacroWords(lines, after: index) })
        }
        guard state.names.contains(utility) else { return nil }
        return state.table(utility: utility, source: source)
    }

    /// The words of the next macro line after `index`, skipping comments and `.Sm`.
    static func nextMacroWords(_ lines: [String], after index: Int) -> [String] {
        var next = index + 1
        while next < lines.count {
            let line = lines[next]
            next += 1
            guard line.hasPrefix(".") || line.hasPrefix("'") else { return [] }
            if line.hasPrefix(".\\\"") { continue }
            let words = RoffText.words(line.dropFirst())
            if words.first == "Sm" || words.isEmpty { continue }
            return words
        }
        return []
    }
}
