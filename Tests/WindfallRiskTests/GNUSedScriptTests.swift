import Foundation
import Testing
@testable import WindfallRisk

/// The `sed -i` and `du --max-depth` rewrites leave alone the commands whose
/// meaning BSD would change once the rewrite made them lint clean (review of
/// roadmap item 14, mechanicalFixes).
@Suite("GNU-only sed scripts and du -B")
struct GNUSedScriptTests {
    static let untouched: [RewriteCase] = [
        RewriteCase(#"sed -i 's/foo/\U&/g' f.txt"#, nil, "BSD writes Ufoo where GNU writes FOO"),
        RewriteCase(#"sed -i 's/foo/\L&/' f.txt"#, nil, "no \\L in BSD sed"),
        RewriteCase(#"sed -i 's/\(foo\)\+/X/g' f.txt"#, nil, "BSD reads \\+ as a plus sign and matches nothing"),
        RewriteCase(#"sed -i 's/fo\?o/X/' f.txt"#, nil, "no \\? in a BSD BRE"),
        RewriteCase(#"sed -i 's/foo\|bar/X/g' f.txt"#, nil, "no \\| in a BSD BRE"),
        RewriteCase(#"sed -i 's/\s\+$//' f.txt"#, nil, "BSD reads \\s as s"),
        RewriteCase(#"sed -i 's/\bfoo\b/X/g' f.txt"#, nil, "no word boundary in BSD sed"),
        RewriteCase("sed -i '0,/foo/s//bar/' f.txt", nil, "BSD has no 0, address; exit 0 and no edit"),
        RewriteCase("sed -i '1a hello' f.txt", nil, "BSD needs a\\ and a newline before the text"),
        RewriteCase("sed -i '$a footer' f.txt", nil, "the same after an address"),
        RewriteCase("sed -i 's/a/b/M' f.txt", nil, "BSD has no M flag"),
        RewriteCase("sed -i '1e date' f.txt", nil, "BSD has no e command"),
        RewriteCase(#"sed -i -e 's/a/b/' -e 's/x/\U&/' f.txt"#, nil, "every -e script is checked"),
        RewriteCase(#"sed -i -e's/x/\U&/' f.txt"#, nil, "an attached -e script too"),
        RewriteCase("sed -i -f fix.sed f.txt", nil, "a script read from a file cannot be checked"),
        RewriteCase("du -B 1M --max-depth=1 .", nil, "BSD -B rounds each file up to the block size and still prints 512-byte blocks"),
        RewriteCase("du -BM --max-depth=1 .", nil, "BSD rejects -BM with exit 64"),
        RewriteCase("du -h -B 1024 --max-depth=1", nil, "any -B"),
    ]

    static let rewritten: [RewriteCase] = [
        RewriteCase(#"sed -i 's/a\tb/x/' f.txt"#, #"sed -i '' 's/a\tb/x/' f.txt"#, rules: ["sed -i"], "BSD sed reads \\t as a tab"),
        RewriteCase("sed -i 's/foo/X/I' f.txt", "sed -i '' 's/foo/X/I' f.txt", rules: ["sed -i"], "BSD sed has the I flag"),
        RewriteCase(#"sed -i 's/\./,/g' f.txt"#, #"sed -i '' 's/\./,/g' f.txt"#, rules: ["sed -i"], "an escaped dot is the same in both"),
        RewriteCase(#"sed -i 's/a\\U/b/' f.txt"#, #"sed -i '' 's/a\\U/b/' f.txt"#, rules: ["sed -i"], "an escaped backslash before U is not \\U"),
        RewriteCase("sed -i '/^#/d' f.txt", "sed -i '' '/^#/d' f.txt", rules: ["sed -i"], "an address and d"),
        RewriteCase("sed -i '1 d' f.txt", "sed -i '' '1 d' f.txt", rules: ["sed -i"], "a line number and d"),
        RewriteCase("du -k --max-depth=1 .", "du -k -d 1 .", rules: ["du --max-depth"], "-k means the same to both"),
    ]

    @Test(arguments: untouched)
    func leavesAlone(_ row: RewriteCase) {
        let repair = BSDRewriter().repair(row.command)
        #expect(repair.command == row.command, "\(row.note)")
        #expect(repair.fixes.isEmpty)
    }

    @Test(arguments: rewritten)
    func stillRewrites(_ row: RewriteCase) {
        let repair = BSDRewriter().repair(row.command)
        #expect(repair.command == row.expected, "\(row.note)")
        #expect(repair.fixes.map(\.rule) == row.rules)
    }

    @Test func scriptsBSDSedRunsTheSameAreNotFlagged() {
        for script in ["s/a/b/g", #"s/\//_/g"#, "1a\\\nhello", #"s/x/\n/"#, #"s/\x41/B/"#, "/foo/d", "s|a|b|", "y/abc/xyz/", "$d", "s/[[:space:]]*$//"] {
            #expect(GNUSedScript.gnuOnlyForm(in: script) == nil, "\(script)")
        }
    }

    /// The facts behind the rule, from the real /usr/bin/sed: with the suffix
    /// these GNU scripts exit 0 and leave the file other than GNU would.
    @Test func bsdSedRunsGNUScriptsWithAnotherMeaning() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("windfall-sed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("f.txt")
        let input = "foo foofoo\nbar baz\n"
        let rows: [(script: String, gnu: String)] = [
            (#"s/foo/\U&/g"#, "FOO FOOFOO\nbar baz\n"),
            (#"s/\(foo\)\+/X/g"#, "X X\nbar baz\n"),
            (#"s/\s/_/g"#, "foo_foofoo\nbar_baz\n"),
            ("0,/foo/s//X/", "X foofoo\nbar baz\n"),
        ]
        for row in rows {
            try Data(input.utf8).write(to: file)
            #expect(GNUSedScript.gnuOnlyForm(in: row.script) != nil, "\(row.script)")
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/sed")
            process.arguments = ["-i", "", row.script, file.path]
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            let output = try String(contentsOf: file, encoding: .utf8)
            #expect(process.terminationStatus == 0, "\(row.script)")
            #expect(output != row.gnu, "BSD sed now matches GNU for \(row.script); the rule can be relaxed")
        }
    }
}
