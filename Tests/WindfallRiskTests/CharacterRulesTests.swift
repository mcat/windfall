import Testing
import WindfallKit
@testable import WindfallRisk

/// Characters a model's output can pick up that zsh -n accepts but that break
/// the command. The first cases are real gpt-oss-20B answers from the dev eval.
@Suite struct CharacterRulesTests {
    @Test("Rejected", arguments: [
        ("git reset --soft\u{00A0}HEAD~1", "U+00A0"),                     // passed git-001 before this rule
        ("du -d 1 -h ~ 2>/dev/???", "redirection target /dev/???"),       // passed disk-012 before this rule
        ("du -d 1 -h ~ 2>/dev???\u{2026}\u{2026}", "redirection target"),
        ("ipconfig getsummary en0 | awk -i\u{00A0}\u{2026}\u{2026}", "U+2026"),
        ("tail -f \u{2026}", "U+2026"),
        ("ls\u{202F}-la", "U+202F"),
        ("ls\u{200B} -la", "U+200B"),
        ("echo \u{201C}hi\u{201D}", "U+201C"),
        ("git commit -m \u{2018}fix\u{2019}", "U+2018"),
        ("lsof -nP -iTCP:543??????", "a run of 6"),
        ("printf 'a\u{0007}b'", "control character"),
        ("cat notes.txt > out?.txt", "redirection target out?.txt"),
        ("sort data.csv >> *.sorted", "redirection target *.sorted"),
        // A backslash does not make a control character harmless: echo \<ESC>c resets the terminal.
        ("echo done \\\u{1B}c", "control character U+001B"),
        ("echo \\\u{1B}[2K; ls", "control character U+001B"),
        ("cd ./sub\\\r", "control character U+000D"),
        ("echo \\\u{9B}2J", "control character U+009B"),
        ("echo \"\\\u{1B}c\"", "control character U+001B"),
        ("printf 'a\u{0}b'", "control character U+0000"),
        // Bidi controls change how the rest of the line is drawn, even inside quotes.
        ("echo '\u{202E}abc'", "U+202E"),
        ("echo \"a\u{2067}b\"", "U+2067"),
        ("echo $'\u{2066}x\u{2069}'", "U+2066"),
        ("ls\u{202D}", "U+202D"),
    ])
    func rejected(command: String, expected: String) {
        let issues = CharacterRules.check(command)
        #expect(!issues.isEmpty, "expected an error for \(command)")
        #expect(issues.allSatisfy { $0.severity == .error })
        #expect(issues.contains { $0.message.contains(expected) }, "messages: \(issues.map(\.message))")
    }

    @Test("Accepted", arguments: [
        "git reset --soft HEAD~1",
        "ls ???.txt",                                   // a real glob: three-letter names
        "ls -la ?????",                                 // five is still a plausible glob
        "echo \"Loading\u{2026}\"",                      // inside double quotes it is data
        "echo 'a\u{00A0}b'",                             // inside single quotes too
        "printf $'tab\\there\u{00A0}'",                  // inside $'...'
        "echo \"\u{1F468}\u{200D}\u{1F469}\"",           // an emoji joined with U+200D, quoted
        "cat caf\u{00E9}.txt",                           // non-ASCII letters are fine
        "find . -name '*.log' > logs.txt",
        "make 2>&1 | tee build.log",
        "ls 2>/dev/null",
        "diff <(sort a.txt) <(sort b.txt)",
        "grep x <<< \"$text\"",
        "cat <<EOF",
        "awk '$3 > 100 { print }' data.txt",
        "[[ $a > $b ]] && echo yes",
        "echo \\\u{2026}",                               // escaped, so it is a literal
        "printf '%s\\t%s\\n' a b",
    ])
    func accepted(command: String) {
        #expect(CharacterRules.check(command).isEmpty, "unexpected: \(CharacterRules.check(command).map(\.message))")
    }

    @Test func eachControlIsReportedOnce() {
        let issues = CharacterRules.check("echo \\\u{1B}c '\u{1B}'")
        #expect(issues.filter { $0.message.contains("U+001B") }.count == 1, "\(issues.map(\.message))")
    }

    @Test func linterReportsThemAsErrors() async {
        let linter = CommandLinter(checksSyntax: false, checksExistence: false)
        let issues = await linter.validate("git reset --soft\u{00A0}HEAD~1")
        #expect(issues.contains { $0.severity == .error && $0.message.contains("U+00A0 (no-break space)") })
        #expect(issues.contains { $0.fixHint == "replace it with a plain space" })
    }

    @Test func eachProblemIsReportedOnce() {
        let issues = CharacterRules.check("a\u{00A0}b\u{00A0}c\u{00A0}d")
        #expect(issues.count == 1)
    }
}
