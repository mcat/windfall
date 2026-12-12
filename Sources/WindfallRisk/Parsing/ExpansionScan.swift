// Finds command substitutions inside text that the shell expands later:
// parameter expansions such as `${x:=$(cmd)}`, arithmetic such as
// `$(( $(cmd) ))`, and the bodies of unquoted here-documents.

enum ExpansionScan {
    /// What a scan found.
    struct Found: Sendable {
        /// Bodies of `$(...)` and backtick substitutions, in order.
        var substitutions: [String] = []
        /// True when a `${(e)...}` flag evaluates text as shell code.
        var evaluatesText = false
    }

    /// Scans `chars[start..<end]`. Single quotes hide substitutions only when
    /// `singleQuotesHide` is true; in here-documents and under the (e) flag they don't.
    static func scan(_ chars: [Character], from start: Int, to end: Int, singleQuotesHide: Bool, into found: inout Found) {
        var j = start
        while j < end {
            let c = chars[j]
            switch c {
            case "\\":
                j += 2
            case "'" where singleQuotesHide:
                guard let close = ShellScan.matchSingle(chars, from: j), close < end else { return }
                j = close + 1
            case "`":
                guard let close = ShellScan.matchBacktick(chars, from: j), close < end else {
                    found.substitutions.append(String(chars[(j + 1)..<end]))
                    return
                }
                found.substitutions.append(String(chars[(j + 1)..<close]))
                j = close + 1
            case "$" where j + 1 < end && chars[j + 1] == "(":
                guard let close = ShellScan.matchParen(chars, from: j + 1), close < end else {
                    found.substitutions.append(String(chars[min(j + 2, end)..<end]))
                    return
                }
                if j + 2 < close, chars[j + 2] == "(" {
                    // Arithmetic: $(( ... )). Substitutions inside it still run.
                    scan(chars, from: j + 3, to: close, singleQuotesHide: singleQuotesHide, into: &found)
                } else {
                    found.substitutions.append(String(chars[(j + 2)..<close]))
                }
                j = close + 1
            case "$" where j + 1 < end && chars[j + 1] == "{":
                guard let close = ShellScan.matchBrace(chars, from: j + 1), close < end else { return }
                parameter(chars, from: j + 2, to: close, singleQuotesHide: singleQuotesHide, into: &found)
                j = close + 1
            case "$" where j + 1 < end && chars[j + 1] == "[":
                var close = j + 2
                var depth = 1
                while close < end {
                    if chars[close] == "[" { depth += 1 }
                    if chars[close] == "]" { depth -= 1; if depth == 0 { break } }
                    close += 1
                }
                scan(chars, from: j + 2, to: close, singleQuotesHide: singleQuotesHide, into: &found)
                j = close + 1
            default:
                j += 1
            }
        }
    }

    /// The inside of `${...}`. A leading `(flags)` group with `e` evaluates the result as code.
    static func parameter(_ chars: [Character], from start: Int, to end: Int, singleQuotesHide: Bool, into found: inout Found) {
        var hide = singleQuotesHide
        if start < end, chars[start] == "(" {
            var close = start + 1
            while close < end, chars[close] != ")" { close += 1 }
            if chars[start..<min(close, end)].contains("e") {
                found.evaluatesText = true
                hide = false
            }
        }
        scan(chars, from: start, to: end, singleQuotesHide: hide, into: &found)
    }
}
