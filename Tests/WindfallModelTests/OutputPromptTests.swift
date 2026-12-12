import Foundation
import Testing
import WindfallKit
@testable import WindfallModel

@Suite struct OutputPromptTests {
    static let context = ShellContext(cwd: "/Users/me/app", shell: "zsh", osVersion: "27.0", gitBranch: "main")

    static func builder(budget: Int = 2800) -> PromptBuilder {
        PromptBuilder(counter: CharacterCounter(), budget: budget)
    }

    @Test func outputGoesInThePromptInsideDelimiters() async throws {
        let question = OutputQuestion(command: "ls -la", status: 0, output: "total 8\n<b>tag</b> file.txt", question: "which is biggest?")
        let assembled = try await Self.builder().outputPrompt(for: question, context: Self.context)
        #expect(assembled.instructions == PromptText.outputQuestionRole)
        #expect(!assembled.instructions.contains("file.txt"))
        #expect(assembled.prompt.contains("<shell-data>\ncwd: /Users/me/app\ngit: branch main\ncommand: ls -la\nexit status: 0\noutput:\n"))
        // Angle brackets in the output cannot close the block.
        #expect(assembled.prompt.contains("&lt;b&gt;tag&lt;/b&gt; file.txt"))
        #expect(assembled.prompt.hasSuffix("</shell-data>\n\nQuestion: which is biggest?"))
        #expect(!assembled.outputCut)
    }

    @Test func rolesFollowTheKindOfQuestion() {
        #expect(PromptText.outputRole(for: OutputQuestion(command: "x", status: 0, output: "y")) == PromptText.outputRole(kind: .other))
        #expect(PromptText.outputRole(for: OutputQuestion(command: "make", status: 2, output: "error")).contains("what failed"))
        let listing = "total 8\ndrwxr-xr-x  3 me staff  96 Nov 22 build\n-rw-r--r--  1 me staff  5M Nov 22 big.log\n-rw-r--r--@ 1 me staff 1K Nov 21 notes.md"
        #expect(PromptText.outputRole(for: OutputQuestion(command: "ls -la", status: 0, output: listing)).contains("largest or newest"))
        #expect(!PromptText.outputRole(for: OutputQuestion(command: "git status", status: 128, output: listing)).contains("largest"))
        #expect(PromptText.outputRole(for: OutputQuestion(command: "x", status: 0, output: "y", brief: true)) == PromptText.outputBriefRole)
        #expect(OutputQuestion(command: nil, status: nil, output: nil, brief: true).maxLines == 2)
    }

    @Test func longOutputIsCutToTheBudgetKeepingErrors() async throws {
        var lines = (1...3000).map { "line \($0) ok" }
        lines[1500] = "fatal: could not read from remote repository"
        let question = OutputQuestion(command: "git pull", status: 1, output: lines.joined(separator: "\n"))
        let assembled = try await Self.builder(budget: 2000).outputPrompt(for: question, context: Self.context)
        #expect(assembled.tokenCount <= 2000)
        #expect(assembled.outputCut)
        #expect(assembled.prompt.contains("line 1 ok\n"))
        #expect(assembled.prompt.contains("line 3000 ok"))
        #expect(assembled.prompt.contains("fatal: could not read from remote repository"))
        #expect(assembled.prompt.contains("lines cut; lines with errors from that part:]"))
        #expect(assembled.prompt.contains("output (cut to fit,"))
    }

    @Test func noOutputAsksAboutTheCommand() async throws {
        let question = OutputQuestion(command: "make", status: 2, output: nil)
        let assembled = try await Self.builder().outputPrompt(for: question, context: Self.context)
        #expect(assembled.prompt.contains("output: not available"))
        #expect(assembled.prompt.hasSuffix("Explain what this command does and what its exit status means."))
    }

    @Test func alreadyCutOutputSaysSo() {
        let excerpt = OutputExcerpt.make("short", maxBytes: 100, alreadyCut: true)
        #expect(excerpt.cut)
        #expect(excerpt.note.contains("windfall shell kept only the start and end"))
    }

    @Test func pipedInputHasNoCommand() {
        let text = PromptText.outputPrompt(OutputQuestion(command: nil, status: nil, output: "err"), context: Self.context, excerpt: OutputExcerpt.make("err", maxBytes: 100))
        #expect(text.contains("command: unknown, the output was piped in"))
        #expect(!text.contains("exit status"))
    }
}

@Suite struct ListingFactsTests {
    static let now = ISO8601DateFormatter().date(from: "2026-11-22T18:00:00Z")!

    @Test func readsLsLong() throws {
        let output = """
            total 11424
            drwxr-xr-x@ 7 me  staff      224 Nov 22 17:49 .
            drwx------@ 7 me  staff      224 Nov 22 17:49 ..
            -rw-r--r--@ 1 me  staff    40000 Nov 22 17:40 app.swift
            -rw-r--r--@ 1 me  staff  5000000 Nov 21 09:12 big.log
            drwxr-xr-x  2 me  staff       64 Nov 22 17:49 build
            lrwxr-xr-x  1 me  staff        8 Mar  3  2024 link -> big.log
            """
        let facts = try #require(ListingFacts.read(output, now: Self.now))
        #expect(facts.entries == 4)
        #expect(facts.folders == 1)
        #expect(facts.largest?.name == "big.log")
        #expect(facts.largest?.size == "4.8 MB")
        #expect(facts.newest?.name == "build")
        #expect(facts.sentence == "4 entries, 1 folder. Largest file: big.log (4.8 MB). Newest: build (Nov 22 17:49).")
    }

    @Test func readsHumanSizesAndDu() throws {
        let ls = "-rw-r--r--  1 me  staff   1.5K Nov 22 10:00 a\n-rw-r--r--  1 me  staff   2.0M Nov 20 10:00 b"
        #expect(try #require(ListingFacts.read(ls, now: Self.now)).largest?.name == "b")
        let du = "4.8M\tbig.log\n 12K\tnotes\n1.1G\tcache"
        let facts = try #require(ListingFacts.read(du, now: Self.now))
        #expect(facts.largest?.name == "cache")
        #expect(facts.largest?.size == "1.1G")
    }

    @Test func otherOutputHasNoFacts() {
        #expect(ListingFacts.read("fatal: not a git repository", now: Self.now) == nil)
        #expect(ListingFacts.read("hello\nworld", now: Self.now) == nil)
    }

    @Test func factsGoInThePromptOutsideTheData() async throws {
        let output = "-rw-r--r--  1 me  staff  10 Nov 22 10:00 small\n-rw-r--r--  1 me  staff  99999 Nov 22 11:00 <big>"
        let question = OutputQuestion(command: "ls -l", status: 0, output: output)
        let assembled = try await PromptBuilder(counter: CharacterCounter(), budget: 2800).outputPrompt(for: question, context: OutputPromptTests.context)
        #expect(assembled.prompt.contains("</shell-data>\n\nFacts windfall counted from the whole output: 2 entries. Largest file: &lt;big&gt; (97.7 KB)."))
    }
}

@Suite struct MatchFactsTests {
    @Test func countsGrepLinesPerFile() throws {
        let output = """
            ./tests/test_app.py:1:# TODO: test main
            ./src/store.py:1:# TODO: write to disk
            ./src/app.py:2:# TODO: parse arguments
            ./src/app.py:3:# TODO: load config
            """
        let facts = try #require(MatchFacts.read(output))
        #expect(facts.matches == 4)
        #expect(facts.files.map(\.path) == ["./src/app.py", "./tests/test_app.py", "./src/store.py"])
        #expect(facts.sentence == "4 matching lines in 3 files. Most: ./src/app.py (2), ./tests/test_app.py (1), ./src/store.py (1).")
    }

    @Test func readsGrepCountsAndPlainMatches() throws {
        let counts = try #require(MatchFacts.read("src/a.py:3\nsrc/b.py:0\nREADME.md:1"))
        #expect(counts.matches == 4)
        #expect(counts.files.map(\.path) == ["src/a.py", "README.md"])
        // An empty matching line (grep -n '^$') is one line, not a count of 12.
        let plain = try #require(MatchFacts.read("notes.txt:buy milk\nnotes.txt:2024 plans\nsrc/a.py:12:"))
        #expect(plain.files.map(\.count) == [2, 1])
        #expect(MatchFacts.read("src/a.py:1:x\nsrc/a.py:2:y")?.sentence == "2 matching lines in 1 file: src/a.py.")
    }

    @Test func otherOutputHasNoFacts() {
        #expect(MatchFacts.read("grep: scr: No such file or directory") == nil)
        #expect(MatchFacts.read("total 16\ndrwxr-xr-x@ 6 me  staff  192 Nov 22 18:20 .\n-rw-r--r--  1 me  staff  29 Nov 22 18:20 a.toml") == nil)
        #expect(MatchFacts.read("2026-11-22 12:00:01 INFO started\n2026-11-22 12:00:02 INFO ready") == nil)
        #expect(MatchFacts.read("see https://example.com/a\nand http://b.org:8080/x") == nil)
        let build = (1...10).map { "[\($0)/10] compiling src/m\($0).c" } + ["src/config.c:42:10: error: use of undeclared identifier"]
        #expect(MatchFacts.read(build.joined(separator: "\n")) == nil)
    }

    @Test func factsGoInThePrompt() async throws {
        let question = OutputQuestion(command: "grep -rn TODO .", status: 0, output: "src/a.py:1:# TODO\nsrc/a.py:4:# TODO\nb.py:2:# TODO")
        let assembled = try await PromptBuilder(counter: CharacterCounter(), budget: 2800).outputPrompt(for: question, context: OutputPromptTests.context)
        #expect(assembled.prompt.contains("Facts windfall counted from the whole output: 3 matching lines in 2 files. Most: src/a.py (2), b.py (1)."))
    }
}
