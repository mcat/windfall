import Foundation
import WindfallKit

/// Rewrites GNU-only options into their exact BSD equivalents before lint, so
/// a known mistake costs no model retry (roadmap item 14, mechanicalFixes).
/// The rules and the man-page checks behind them are in BSDRewriteRules.swift.
///
/// A rewrite is applied only when all of these hold:
/// - the linter's BSD rules flag the command, and flag fewer issues after it;
/// - a rule in `BSDRewriteRules` matches a form whose meaning it keeps exactly;
/// - the words to replace appear unquoted in the command text, outside any
///   `$(...)`, and parsing the edited text gives the same commands, operators,
///   assignments, redirections and substitutions, with only the intended
///   words changed.
/// Otherwise the command comes back unchanged and the linter's error stands.
public struct BSDRewriter: CommandRepairing {
    /// The most rewrites applied to one command.
    static let maxFixes = 8

    public init() {}

    public func repair(_ command: String) -> CommandRepair {
        var text = command
        var fixes: [AppliedFix] = []
        while fixes.count < Self.maxFixes, let (next, fix) = Self.applyFirst(text) {
            text = next
            fixes.append(fix)
        }
        return CommandRepair(command: text, fixes: fixes)
    }

    /// The text with the first applicable rewrite made, or nil when none applies.
    static func applyFirst(_ text: String) -> (String, AppliedFix)? {
        let script = ShellParser.parse(text)
        guard script.isBalanced, !script.evaluatesText else { return nil }
        for (p, pipeline) in script.pipelines.enumerated() {
            for (c, command) in pipeline.commands.enumerated() {
                for segment in CommandSegments.of(command) {
                    let before = BSDCompatibilityRules.check(segment.argv).count
                    guard before > 0,
                          let edit = BSDRewriteRules.edit(segment.argv, getsMoreOperands: segment.getsMoreOperands) else { continue }
                    var fixed = segment.argv
                    fixed.replaceSubrange(edit.range, with: edit.replacement.map(\.value))
                    guard BSDCompatibilityRules.check(fixed).count < before else { continue }
                    let words = (segment.offset + edit.range.lowerBound)..<(segment.offset + edit.range.upperBound)
                    guard let rewritten = WordSpanEdit.apply(
                        to: text, parsed: script, pipeline: p, command: c, words: words, replacement: edit.replacement
                    ) else { continue }
                    let fix = AppliedFix(rule: edit.rule, before: command.argv[words].joined(separator: " "),
                                         after: edit.replacement.map(\.raw).joined(separator: " "))
                    return (rewritten, fix)
                }
            }
        }
        return nil
    }
}

/// Replaces a run of words in command text and proves, by parsing again, that
/// nothing else changed.
enum WordSpanEdit {
    /// Characters a word may have to be matched literally in the text. A word
    /// with anything else could be quoted or expanded, so it is never edited.
    static let plainWord = #"^[A-Za-z0-9._/=:,+@%^-]+$"#

    /// The edited text, or nil when the words cannot be found unquoted or the
    /// edit would change anything but those words.
    static func apply(
        to text: String, parsed: ParsedScript, pipeline p: Int, command c: Int,
        words: Range<Int>, replacement: [(raw: String, value: String)]
    ) -> String? {
        let command = parsed.pipelines[p].commands[c]
        let old = Array(command.argv[words])
        guard !old.isEmpty, old.allSatisfy({ $0.range(of: plainWord, options: .regularExpression) != nil }) else { return nil }
        var expected = command.argv
        expected.replaceSubrange(words, with: replacement.map(\.value))
        let pattern = #"(?:^|(?<=[\s;|&(]))"#
            + old.map(NSRegularExpression.escapedPattern(for:)).joined(separator: #"[ \t]+"#)
            + #"(?=$|[\s;|&)<>])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        let raw = replacement.map(\.raw).joined(separator: " ")
        // Try each place the words appear; the parse check picks the one that is the intended command.
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let candidate = ns.replacingCharacters(in: match.range, with: raw)
            if sameExceptEdit(candidate, original: parsed, pipeline: p, command: c, expected: expected) {
                return candidate
            }
        }
        return nil
    }

    /// True when `candidate` parses to `original` with only command `c` of
    /// pipeline `p` changed, and that command's words equal `expected`.
    static func sameExceptEdit(_ candidate: String, original: ParsedScript, pipeline p: Int, command c: Int,
                               expected: [String]) -> Bool {
        let parsed = ShellParser.parse(candidate)
        guard parsed.isBalanced, !parsed.evaluatesText, parsed.substitutions == original.substitutions,
              parsed.functionNames == original.functionNames,
              parsed.pipelines.count == original.pipelines.count else { return false }
        for (pi, (new, old)) in zip(parsed.pipelines, original.pipelines).enumerated() {
            guard new.commands.count == old.commands.count else { return false }
            for (ci, (x, y)) in zip(new.commands, old.commands).enumerated() {
                guard x.assignments == y.assignments, x.redirections == y.redirections,
                      x.argv == (pi == p && ci == c ? expected : y.argv) else { return false }
            }
        }
        return true
    }
}
