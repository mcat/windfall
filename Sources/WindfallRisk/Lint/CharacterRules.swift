import Foundation
import WindfallKit

/// Finds characters that are not shell syntax where they appear: the kind of
/// damage a model's output picks up (a no-break space between words, a
/// trailing ellipsis character, curly quotes, a glob where a redirection
/// target should be). zsh -n accepts all of these, and most of them make the
/// command fail or do something else when it runs.
///
/// Only text outside quotes is checked for spaces, invisible characters,
/// ellipses, curly quotes and globs: inside quotes they are data, as in
/// `echo "Loading…"` or an emoji joined with U+200D. Control characters and
/// bidirectional controls are errors anywhere, inside quotes and after a
/// backslash too: `echo \<ESC>c` still sends ESC c to the terminal, and
/// U+202E reverses how the text after it is drawn.
enum CharacterRules {
    /// A `?` run this long is not a plausible glob.
    static let suspiciousQuestionRun = 6

    static func check(_ command: String) -> [ValidationIssue] {
        var issues: [ValidationIssue] = []
        func add(_ message: String, _ fix: String) {
            let issue = ValidationIssue(severity: .error, message: message, fixHint: fix)
            if !issues.contains(issue) { issues.append(issue) }
        }

        let scalars = Array(command.unicodeScalars)
        // Every scalar, before the quote scan below skips the one a backslash escapes.
        for scalar in scalars {
            if isControl(scalar) {
                add("the command contains control character \(name(scalar))", "remove it")
            } else if bidiControls.contains(scalar) {
                add("the command contains \(name(scalar)), which changes how the text after it is drawn", "remove it")
            }
        }

        var state = QuoteState.none
        var questionRun = 0
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            let outside = state == .none

            if isControl(scalar) || bidiControls.contains(scalar) {
                // Reported above.
            } else if outside, isInvisible(scalar) {
                add("the command contains invisible character \(name(scalar))", "remove it")
            } else if outside, isNonASCIISpace(scalar) {
                add("\(name(scalar)) outside quotes is not a space to zsh, so the words around it run together",
                    "replace it with a plain space")
            } else if outside, scalar == "\u{2026}" {
                add("\(name(scalar)) is not shell syntax; the command looks cut off", "write the full command")
            } else if outside, curlyQuotes.contains(scalar) {
                add("\(name(scalar)) is not a shell quote", "use a straight ' or \" instead")
            }

            if outside, scalar == "?" {
                questionRun += 1
                if questionRun == suspiciousQuestionRun {
                    add("a run of \(suspiciousQuestionRun) or more ? looks like garbled output, not a glob",
                        "write the file name or pattern you mean")
                }
            } else {
                questionRun = 0
            }

            if outside, scalar == ">" || scalar == "<", let target = redirectionTarget(scalars, after: index) {
                if target.contains(where: { $0 == "?" || $0 == "*" || $0 == "\u{2026}" }) {
                    add("redirection target \(target) is a glob, not a file name", "redirect to a real path, such as /dev/null")
                }
            }

            (state, index) = QuoteState.step(state, scalars, at: index)
        }
        return issues
    }

    // MARK: - Character classes

    private static let curlyQuotes: Set<Unicode.Scalar> = ["\u{2018}", "\u{2019}", "\u{201C}", "\u{201D}"]

    /// The explicit bidirectional embeddings, overrides and isolates (U+202A
    /// to U+202E, U+2066 to U+2069): they reorder the text around them when
    /// it is drawn, so a line can show something other than what it holds.
    static let bidiControls: Set<Unicode.Scalar> = Set(
        (0x202A...0x202E).compactMap(Unicode.Scalar.init) + (0x2066...0x2069).compactMap(Unicode.Scalar.init)
    )

    private static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        guard scalar != "\t", scalar != "\n" else { return false }
        return scalar.properties.generalCategory == .control
    }

    /// Zero-width and other format characters that do not render.
    private static func isInvisible(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.generalCategory == .format
    }

    private static func isNonASCIISpace(_ scalar: Unicode.Scalar) -> Bool {
        !scalar.isASCII && scalar.properties.isWhitespace
    }

    /// "U+00A0 (no-break space)" style names for messages.
    static func name(_ scalar: Unicode.Scalar) -> String {
        let code = "U+" + String(format: "%04X", scalar.value)
        guard let label = scalar.properties.name?.lowercased() else { return code }
        return "\(code) (\(label))"
    }

    // MARK: - Redirections

    /// The word after a redirection operator starting at `index`, or nil when
    /// this `>` or `<` is not followed by a plain target (`>&2`, `<(...)`, `<<<`).
    private static func redirectionTarget(_ scalars: [Unicode.Scalar], after index: Int) -> String? {
        var i = index + 1
        // Skip the rest of the operator: >>, >|, >&, <>, <<.
        while i < scalars.count, ">|&<".unicodeScalars.contains(scalars[i]) {
            if scalars[i] == "&", i + 1 < scalars.count, scalars[i + 1].properties.numericType != nil { return nil }
            i += 1
        }
        if i < scalars.count, scalars[i] == "(" { return nil }
        while i < scalars.count, scalars[i] == " " || scalars[i] == "\t" { i += 1 }
        var word = ""
        while i < scalars.count {
            let s = scalars[i]
            if s == " " || s == "\t" || s == "\n" || ";|&()<>'\"`$".unicodeScalars.contains(s) { break }
            word.unicodeScalars.append(s)
            i += 1
        }
        return word.isEmpty ? nil : word
    }
}

/// Where a scan is relative to shell quoting. Enough for a one-line command:
/// single quotes, double quotes, `$'...'` and backslash escapes.
private enum QuoteState: Equatable {
    case none, single, double, dollarSingle

    /// The state after the character at `index`, and the index to look at
    /// next. A backslash outside single quotes skips the character it escapes.
    static func step(_ state: QuoteState, _ scalars: [Unicode.Scalar], at index: Int) -> (QuoteState, Int) {
        let scalar = scalars[index]
        switch state {
        case .none:
            if scalar == "\\" { return (.none, index + 2) }
            if scalar == "'" { return (.single, index + 1) }
            if scalar == "\"" { return (.double, index + 1) }
            if scalar == "$", index + 1 < scalars.count, scalars[index + 1] == "'" { return (.dollarSingle, index + 2) }
            return (.none, index + 1)
        case .single:
            return (scalar == "'" ? .none : .single, index + 1)
        case .double:
            if scalar == "\\" { return (.double, index + 2) }
            return (scalar == "\"" ? .none : .double, index + 1)
        case .dollarSingle:
            if scalar == "\\" { return (.dollarSingle, index + 2) }
            return (scalar == "'" ? .none : .dollarSingle, index + 1)
        }
    }
}
