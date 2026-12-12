import Foundation
import Testing
import WindfallKit
@testable import WindfallRisk

/// One row of the rewrite table: a command, what the rewriter must make of it
/// (nil: leave it alone), and the man-page fact or reason behind the row.
struct RewriteCase: CustomTestStringConvertible, Sendable {
    let command: String
    let expected: String?
    let rules: [String]
    let note: String

    init(_ command: String, _ expected: String?, rules: [String] = [], _ note: String) {
        self.command = command
        self.expected = expected
        self.rules = rules
        self.note = note
    }

    var testDescription: String { command }
}

private let staticLinter = CommandLinter(checksSyntax: false, checksExistence: false)

private func bsdErrors(_ command: String) -> [ValidationIssue] {
    staticLinter.staticIssues(command).filter { $0.severity == .error }
}

@Suite("BSD rewrites")
struct BSDRewriterTests {
    static let rewritten: [RewriteCase] = [
        RewriteCase("du --max-depth=1 .", "du -d 1 .", rules: ["du --max-depth"],
                    "man du: -d depth lists entries depth directories deep, as GNU --max-depth does"),
        RewriteCase("du -h --max-depth=1", "du -h -d 1", rules: ["du --max-depth"], "-h is a BSD du option"),
        RewriteCase("du -h --max-depth 2 ~/Downloads", "du -h -d 2 ~/Downloads", rules: ["du --max-depth"],
                    "GNU takes the long option's value as the next word too"),
        RewriteCase("du -h --max-depth=1 | sort -hr", "du -h -d 1 | sort -hr", rules: ["du --max-depth"],
                    "the rest of the pipeline is untouched"),
        RewriteCase("sudo du -h --max-depth=1 /var/log", "sudo du -h -d 1 /var/log", rules: ["du --max-depth"],
                    "wrappers are kept; the rule applies to the command they run"),
        RewriteCase("sed -i 's/foo/bar/g' notes.txt", "sed -i '' 's/foo/bar/g' notes.txt", rules: ["sed -i"],
                    "man sed: -i extension edits in place, each file on its own; an empty extension keeps no backup"),
        RewriteCase("sed -i -e 's/a/b/' f.txt", "sed -i '' -e 's/a/b/' f.txt", rules: ["sed -i"],
                    "BSD getopt would take -e as the backup suffix"),
        RewriteCase("sed -Ei 's/(a)/b/' f.txt", "sed -Ei '' 's/(a)/b/' f.txt", rules: ["sed -i"],
                    "-E is a BSD sed option; the suffix follows the combined word"),
        RewriteCase("sed -ni 's/a/b/p' f.txt", "sed -ni '' 's/a/b/p' f.txt", rules: ["sed -i"], "-n is a BSD sed option"),
        RewriteCase("sed --in-place 's/a/b/' f.txt", "sed -i '' 's/a/b/' f.txt", rules: ["sed --in-place"],
                    "GNU --in-place with no suffix is -i"),
        RewriteCase("sed -i 's/a/b/' *.txt", "sed -i '' 's/a/b/' *.txt", rules: ["sed -i"],
                    "several files are fine: BSD -i treats each file on its own, like GNU -i"),
        RewriteCase("find . -name '*.txt' -exec sed -i 's/a/b/' {} +", "find . -name '*.txt' -exec sed -i '' 's/a/b/' {} +",
                    rules: ["sed -i"], "the command find -exec runs is rewritten in place"),
        RewriteCase("git ls-files | xargs sed -i 's/a/b/'", "git ls-files | xargs sed -i '' 's/a/b/'", rules: ["sed -i"],
                    "under xargs too"),
        RewriteCase("head -n -1 notes.txt", "sed '$d' notes.txt", rules: ["head -n -N"],
                    "man head has no negative count; sed '$d' prints all but the last line, as GNU head -n -1 does"),
        RewriteCase("head -n-1 notes.txt", "sed '$d' notes.txt", rules: ["head -n -N"], "attached count"),
        RewriteCase("cat log.txt | head -n -3", "cat log.txt | sed -e :a -e '$d;N;2,3ba' -e 'P;D'", rules: ["head -n -N"],
                    "matched GNU on 400 random inputs, with and without a final newline"),
        RewriteCase("head --lines=-2 f.txt", "sed -e :a -e '$d;N;2,2ba' -e 'P;D' f.txt", rules: ["head -n -N"], "long form"),
        RewriteCase("du --max-depth=1 . && sed -i 's/a/b/' f.txt", "du -d 1 . && sed -i '' 's/a/b/' f.txt",
                    rules: ["du --max-depth", "sed -i"], "two rewrites in one line, in order"),
    ]

    static let untouched: [RewriteCase] = [
        RewriteCase("du -d 1 .", nil, "already BSD"),
        RewriteCase("du -sh --max-depth=1 .", nil, "BSD du rejects -s with -d (exit 64), where GNU errors differently"),
        RewriteCase("du -a --max-depth=1", nil, "BSD du rejects -a with -d (exit 64); GNU accepts it"),
        RewriteCase("du . --max-depth=1", nil, "BSD getopt stops at the first operand, so -d 1 would be read as files"),
        RewriteCase("du --max-depth=$n .", nil, "the depth is not a number"),
        RewriteCase("du --apparent-size --max-depth=1", nil, "another GNU-only option would still fail"),
        RewriteCase("du -b --max-depth=1", nil, "-b is GNU-only"),
        RewriteCase("du '--max-depth=1' .", nil, "quoted words are never edited"),
        RewriteCase("echo $(du --max-depth=1 .)", nil, "commands inside $(...) are never edited"),
        RewriteCase("echo 'du --max-depth=1'", nil, "not a du command"),
        RewriteCase("sed -i '' 's/a/b/' f.txt", nil, "already BSD"),
        RewriteCase("sed -i.bak 's/a/b/' f.txt", nil, "an attached suffix means the same to both"),
        RewriteCase("sed -i .bak 's/a/b/' f.txt", nil, "BSD style suffix"),
        RewriteCase("sed 's/a/b/' -i f.txt", nil, "BSD sed reads -i after the script as a file"),
        RewriteCase("sed -i -s 's/a/b/' f.txt", nil, "-s is GNU-only"),
        RewriteCase("sed -i -z 's/a/b/' f.txt", nil, "-z is GNU-only"),
        RewriteCase("sed -i --posix 's/a/b/' f.txt", nil, "BSD sed has no long options"),
        RewriteCase("sed -i", nil, "no script"),
        RewriteCase("head -n -1 a.txt b.txt", nil, "GNU prints a header per file"),
        RewriteCase("head -n -1 *.log", nil, "a glob can name several files"),
        RewriteCase("ls *.txt | xargs head -n -1", nil, "xargs can pass several files"),
        RewriteCase("find . -name '*.log' -exec head -n -1 {} +", nil, "find -exec + passes several files"),
        RewriteCase("head -n -0 f.txt", nil, "a zero count prints everything in GNU"),
        RewriteCase("head -c -5 f.txt", nil, "byte counts have no exact rewrite"),
        RewriteCase("head -n 5 f.txt", nil, "already valid"),
        RewriteCase("ls --color", nil, "man ls: --color=when is supported on macOS 27, so there is no error"),
        RewriteCase("ls --color=auto -la", nil, "same"),
        RewriteCase("stat -c %s f.txt", nil, "stat -f uses other format codes, so no rewrite is exact"),
        RewriteCase("grep -P '\\d+' f.txt", nil, "grep -E has no \\d, so no rewrite is exact"),
        RewriteCase("date -d yesterday", nil, "date -v-1d is not the same parser"),
        RewriteCase("du --max-depth=1 . 'unclosed", nil, "unbalanced quotes are left to the syntax check"),
    ]

    @Test(arguments: rewritten)
    func rewrites(_ row: RewriteCase) throws {
        let repair = BSDRewriter().repair(row.command)
        #expect(repair.command == row.expected, "\(row.note)")
        #expect(repair.fixes.map(\.rule) == row.rules)
        // The linter's BSD errors are gone, and nothing else was flagged instead.
        #expect(!bsdErrors(row.command).isEmpty)
        #expect(bsdErrors(repair.command).isEmpty)
    }

    @Test(arguments: untouched)
    func leavesAlone(_ row: RewriteCase) {
        let repair = BSDRewriter().repair(row.command)
        #expect(repair.command == row.command, "\(row.note)")
        #expect(repair.fixes.isEmpty)
    }

    @Test func recordsWhatChanged() {
        let repair = BSDRewriter().repair("du -h --max-depth=1 | sed -i 's/a/b/' f.txt")
        #expect(repair.fixes == [
            AppliedFix(rule: "du --max-depth", before: "--max-depth=1", after: "-d 1"),
            AppliedFix(rule: "sed -i", before: "-i", after: "-i ''"),
        ])
    }

    /// A rewrite never lowers the risk level the classifier gives.
    @Test(arguments: rewritten)
    func riskNeverDrops(_ row: RewriteCase) {
        let classifier = RiskClassifier()
        let fixed = BSDRewriter().repair(row.command).command
        #expect(classifier.assess(fixed).level >= classifier.assess(row.command).level)
    }

    /// Every rewritten head command gives GNU's output for `head -n -N`, run with the real sed.
    @Test func headRewritesMatchGNUOutput() throws {
        let inputs = ["", "a\n", "a", "a\nb\nc\n", "a\nb\nc", "1\n2\n3\n4\n5\n", "\n\n\nx\n\n"]
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("windfall-head-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("in.txt")
        for input in inputs {
            try Data(input.utf8).write(to: file)
            for count in 1...6 {
                let fixed = BSDRewriter().repair("head -n -\(count) \(file.path)").command
                #expect(fixed.hasPrefix("sed "))
                let output = try Self.zsh(fixed)
                #expect(output == Self.gnuHead(input, dropping: count), "input \(input.debugDescription), count \(count)")
            }
        }
    }

    /// What GNU `head -n -N` prints: every line but the last N, where a last line
    /// without a newline still counts as a line.
    static func gnuHead(_ input: String, dropping count: Int) -> String {
        var lines: [Substring] = []
        var rest = input[...]
        while let newline = rest.firstIndex(of: "\n") {
            lines.append(rest[...newline])
            rest = rest[rest.index(after: newline)...]
        }
        if !rest.isEmpty { lines.append(rest) }
        return lines.dropLast(count).joined()
    }

    /// Runs a command with /bin/zsh -f and returns its standard output.
    static func zsh(_ command: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-f", "-c", command]
        process.environment = ["PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}

/// The rewriter must leave every command that lints clean alone: the recipe
/// library and the eval references, read from the source tree.
@Suite("BSD rewrites on known-good commands")
struct BSDRewriterLibraryTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static func recipeCommands() throws -> [String] {
        let folder = root.appendingPathComponent("Sources/WindfallRecall/Recipes")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        return try files.flatMap { file -> [String] in
            let recipes = try JSONDecoder().decode([Recipe].self, from: Data(contentsOf: file))
            return recipes.map(\.command)
        }
    }

    static func referenceCommands() throws -> [String] {
        try ["Evals/dev.jsonl", "Evals/test.jsonl"].flatMap { path -> [String] in
            let text = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
            return try text.split(separator: "\n").compactMap { line in
                let object = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
                return object?["reference"] as? String
            }
        }
    }

    @Test func recipesAndReferencesAreUntouched() throws {
        let recipes = try Self.recipeCommands()
        let references = try Self.referenceCommands()
        #expect(recipes.count > 400)
        #expect(references.count > 280)
        let changed = (recipes + references).filter { BSDRewriter().repair($0).command != $0 }
        #expect(changed.isEmpty, "\(changed)")
    }
}
