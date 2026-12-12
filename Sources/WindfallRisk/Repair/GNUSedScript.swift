import Foundation

/// Finds GNU-only syntax in a sed script, so the `sed -i` rewrite can leave
/// such a command alone (roadmap item 14, mechanicalFixes).
///
/// The rewrite only adds BSD's `''` suffix. Before it, BSD sed reads the GNU
/// script as the suffix and fails with no edit. After it, BSD runs the script
/// with its own meaning, and for the forms below that meaning differs. Checked
/// on macOS 27.2.1 by running /usr/bin/sed -i '' on a scratch file:
///
/// - `\U`, `\L`, `\u`, `\l` and `\E` in a replacement: BSD writes the letter
///   (`s/foo/\U&/` writes `Ufoo`), where GNU changes case. The file is changed
///   wrongly, with exit 0.
/// - `\+`, `\?` and `\|`: BSD reads them as literal characters, so a GNU BRE
///   such as `\(foo\)\+` matches nothing. Exit 0, file unchanged.
/// - `\s`, `\S`, `\w`, `\W`, `\b`, `\B`, `\<`, `\>`, `` \` `` and `\'`: BSD reads
///   `\s` as `s` and so on, in BRE and ERE alike. Exit 0, nothing matched.
/// - `\d`, `\o` and `\c` character codes: BSD writes the letter and the digits.
/// - the `0,/re/` address: exit 0, file unchanged.
/// - one-line `a`, `i` and `c` text (`1a hello`): BSD needs `a\` and a newline,
///   and fails with "command a expects \ followed by text".
/// - the commands `e`, `F`, `z`, `W`, `Q`, `R`, `T` and `v`, and the `M` and
///   `e` flags of `s`: BSD fails with "invalid command code" or "bad flag".
///
/// `\n`, `\t`, `\r` and `\x41` work in BSD sed and are not flagged. The checks
/// err on the side of flagging: a false alarm only keeps the linter's error
/// and the model retry, as without mechanicalFixes.
enum GNUSedScript {
    /// Escapes that mean something else, or nothing, to BSD sed.
    static let gnuEscapes = Set<Character>("ULulE+?|sSwWbB<>'`doc")

    /// An address: a line number, `$` or a `/regex/` (with GNU's I or M after it).
    private static let address = #"(?:\d+|\$|/(?:[^/\\\n]|\\.)*/[IM]?)"#
    /// What can stand before a command: the start, `;`, a brace or a newline,
    /// then an optional address or range and an optional `!`.
    private static let commandStart = #"(?:^|[;{}\n])\s*(?:"# + address + #"(?:\s*,\s*"# + address + #")?)?\s*!?\s*"#

    private static let zeroAddress = regex(#"(?:^|[;{}\n])\s*0\s*,"#)
    private static let oneLineText = regex(commandStart + #"[aic](?!\\\n)"#)
    private static let gnuCommand = regex(commandStart + #"[eFzWQRTv](?=[\s;}]|$)"#)
    /// An `s` command and its flags, with any delimiter.
    private static let substitution = regex(#"s([^\\\n])(?:\\.|(?!\1)[^\\])*\1(?:\\.|(?!\1)[^\\])*\1([A-Za-z0-9]*)"#)

    private static func regex(_ pattern: String) -> NSRegularExpression {
        // Constant patterns that the tests compile, so a failure is a programming error.
        try! NSRegularExpression(pattern: pattern)
    }

    /// A short description of the first GNU-only form in `script`, or nil when there is none.
    static func gnuOnlyForm(in script: String) -> String? {
        var chars = script.makeIterator()
        while let c = chars.next() {
            guard c == "\\", let next = chars.next() else { continue }
            if gnuEscapes.contains(next) { return "\\\(next)" }
        }
        let range = NSRange(script.startIndex..., in: script)
        if zeroAddress.firstMatch(in: script, range: range) != nil { return "0, address" }
        if oneLineText.firstMatch(in: script, range: range) != nil { return "one-line a, i or c text" }
        if gnuCommand.firstMatch(in: script, range: range) != nil { return "GNU-only command" }
        for match in substitution.matches(in: script, range: range) {
            guard let flags = Range(match.range(at: 2), in: script) else { continue }
            if script[flags].contains(where: { $0 == "M" || $0 == "m" || $0 == "e" }) { return "GNU-only s flag" }
        }
        return nil
    }
}
