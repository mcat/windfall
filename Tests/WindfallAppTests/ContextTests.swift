import Testing
import WindfallKit
@testable import WindfallApp

@Suite struct ContextTests {
    func collector(env: [String: String] = [:], git: ContextCollector.GitState? = nil,
                   entries: [String] = [], stdin: String? = nil) -> ContextCollector {
        ContextCollector(environment: env, gitProbe: { _ in git }, listDirectory: { _ in entries }, readStdin: { stdin })
    }

    @Test func readsEnvironmentAndGit() {
        let ctx = collector(
            env: ["SHELL": "/bin/zsh", "WINDFALL_LAST_COMMAND": "make", "WINDFALL_LAST_STATUS": "2"],
            git: .init(branch: "main", dirty: true)
        ).collect(cwd: "/repo")
        #expect(ctx.cwd == "/repo")
        #expect(ctx.shell == "/bin/zsh")
        #expect(ctx.gitBranch == "main")
        #expect(ctx.gitDirty == true)
        #expect(ctx.lastCommand == "make")
        #expect(ctx.lastExitStatus == 2)
        #expect(ctx.osVersion.hasPrefix("macOS "))
    }

    @Test func absentValuesStayNil() {
        let ctx = collector(env: ["WINDFALL_LAST_COMMAND": "", "WINDFALL_LAST_STATUS": "x"]).collect(cwd: "/")
        #expect(ctx.gitBranch == nil)
        #expect(ctx.gitDirty == nil)
        #expect(ctx.lastCommand == nil)
        #expect(ctx.lastExitStatus == nil)
        #expect(ctx.stdinExcerpt == nil)
    }

    @Test func stdinSkippedInWidgetMode() {
        let c = collector(stdin: "error: oops")
        #expect(c.collect(cwd: "/").stdinExcerpt == "error: oops")
        #expect(c.collect(cwd: "/", includeStdin: false).stdinExcerpt == nil)
    }

    @Test func listingTruncatesWithMarker() {
        let entries = (1...30).map { "file\($0)" } + [".git/", ".env"]
        let listing = ContextCollector.summarizeListing(entries)
        #expect(listing.count == 21)
        #expect(listing.first == "file1")
        #expect(listing[19] == "file20")
        #expect(listing.last == "(10 more)")
        #expect(!listing.contains(".env"))
    }

    @Test func hiddenEntriesShownWhenFew() {
        let listing = ContextCollector.summarizeListing(["src/", ".gitignore", "README.md"])
        #expect(listing == [".gitignore", "README.md", "src/"])
    }

    @Test func listingUsedByCollect() {
        let ctx = collector(entries: (1...25).map { "f\($0)" }).collect(cwd: "/")
        #expect(ctx.dirListing.count == 21)
    }

    @Test func realGitProbeIsNilOutsideRepo() {
        #expect(ContextCollector.probeGit("/") == nil)
    }
}

@Suite struct StdinExcerptTests {
    @Test func shortInputIsKept() {
        #expect(StdinExcerpt.make("a\nb\n") == "a\nb")
    }

    @Test func emptyInputIsNil() {
        #expect(StdinExcerpt.make("") == nil)
        #expect(StdinExcerpt.make(" \n\n") == nil)
    }

    @Test func keepsHeadAndTail() throws {
        let text = (1...200).map { "line \($0)" }.joined(separator: "\n")
        let out = try #require(StdinExcerpt.make(text))
        let lines = out.split(separator: "\n").map(String.init)
        #expect(lines.first == "line 1")
        #expect(lines[39] == "line 40")
        #expect(lines[40] == "... (120 lines omitted) ...")
        #expect(lines[41] == "line 161")
        #expect(lines.last == "line 200")
        #expect(lines.count == 81)
    }

    @Test func capsBytes() throws {
        let long = String(repeating: "x", count: 500)
        let text = (1...100).map { "\($0) \(long)" }.joined(separator: "\n")
        let out = try #require(StdinExcerpt.make(text))
        #expect(out.utf8.count <= 6144)
        #expect(out.hasPrefix("1 xxx"))
        #expect(out.hasSuffix(long))
        #expect(out.contains("cut to fit"))
    }

    @Test func capsBytesOnOneHugeLine() throws {
        let out = try #require(StdinExcerpt.make(String(repeating: "é", count: 10_000), maxBytes: 100))
        #expect(out.utf8.count <= 100)
        #expect(out.hasPrefix("é"))
        #expect(out.hasSuffix("é"))
    }
}
