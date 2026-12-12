import Foundation
import Testing
@testable import WindfallRisk

/// Fixture pages, so these tests do not depend on the man pages of the machine.
enum FlagFixtures {
    /// A getopt-style utility in mdoc, with the markup shapes real pages use.
    static let mdoc = #"""
    .\" A comment with .Fl z in it
    .Dd June 1, 2026
    .Dt DEMO 1
    .Os
    .Sh NAME
    .Nm demo ,
    .Nm demo2
    .Nd show the parser what to read
    .Sh SYNOPSIS
    .Nm
    .Bk -words
    .Op Fl -libxo
    .Op Fl abc
    .Op Fl d Ar depth
    .Op Fl H | L | P
    .Op Fl o Ar fmt | Fl O Ar fmt
    .Op Fl -color Ns = Ns Ar when
    .Op Fl I Ns Op Ar FMT
    .Op -w | +w
    .Op Fl Fl args Ar arg1 ...
    .Ek
    .Op Ar
    .Sh DESCRIPTION
    .Bl -tag -width indent
    .It Fl a
    Show all entries.
    .It Fl b
    Brief output.
    .It Fl c
    Count entries.
    .It Fl d Ar depth
    Descend at most
    .Ar depth
    levels below each operand.
    .It Fl e , Fl -extended Ar mode
    Use the extended mode.
    .It Fl x
    Stay on one file system.
    .It Ar -y | --yes
    Answer yes.
    .El
    .Sh EXAMPLES
    .Dl "demo -ad 2 dir"
    .Sh STANDARDS
    The
    .Fl qz
    flags are extensions.
    .Ex -std
    .St -p1003.1-2008
    """#

    /// A utility that takes whole single-dash words, like networksetup.
    static let words = #"""
    .Dd June 1, 2026
    .Dt NETDEMO 8
    .Sh NAME
    .Nm netdemo
    .Sh SYNOPSIS
    .Nm
    .Op Fl listall
    .Op Fl getinfo Ar service
    .Sh DESCRIPTION
    .Bl -tag -width x
    .It Fl listall
    Lists every service.
    .It Fl getinfo Ar service
    Displays the information of a service.
    .It Fl setpower Ar port on | off
    Turns the power on or off.
    .It Fl [no]verify
    Checks the result.
    .El
    """#

    /// A git page in man(7), as git's AsciiDoc build writes it.
    static let git = #"""
    .TH "GIT\-DEMO" "1" "2026\-04\-19" "Git 2\&.54\&.0" "Git Manual"
    .SH "NAME"
    git-demo \- Demo
    .SH "SYNOPSIS"
    .sp
    .nf
    \fBgit\fR \fBdemo\fR [\fB\-\-all\fR] [\fB\-n\fR | \fB\-\-dry\-run\fR] [\fB\-o\fR \fI<string>\fR]
    .fi
    .SH "OPTIONS"
    .PP
    \fB\-\-all\fR
    .RS 4
    Push all branches\&.
    .RE
    .PP
    \fB\-\-[no\-]verify\fR
    .RS 4
    Run the hook\&.
    .RE
    .PP
    \fB\-\-repo=\fR\fI<repository>\fR
    .RS 4
    The repository to push to
    when none is named\&.
    .RE
    .PP
    \fB\-u\fR[\fI<mode>\fR], \fB\-\-untracked\-files\fR[=\fI<mode>\fR]
    .RS 4
    Show untracked files\&.
    .RE
    .SH "EXAMPLES"
    .PP
    \fBgit demo \-\-all \-n\fR
    .RS 4
    Pretend to push everything\&.
    .RE
    """#
}

@Suite("Roff text")
struct RoffTextTests {
    @Test func decodesEscapes() {
        #expect(RoffText.decode(#"\-\-dry\-run"#) == "--dry-run")
        #expect(RoffText.decode(#"\fB\-o\fR \fI<string>\fR"#) == "-o <string>")
        #expect(RoffText.decode(#"1%\&,"#) == "1%,")
        #expect(RoffText.decode(#"\(lqgit push\(rq"#) == "\"git push\"")
        #expect(RoffText.decode(#"text \" comment"#) == "text ")
    }

    @Test func splitsMacroWords() {
        #expect(RoffText.words(#"Op Fl -color Ns = Ns Ar when"#) == ["Op", "Fl", "-color", "Ns", "=", "Ns", "Ar", "when"])
        #expect(RoffText.words(#"Dl "demo -ad 2 dir""#) == ["Dl", "demo -ad 2 dir"])
        #expect(RoffText.words(#"It Fl a \" note"#) == ["It", "Fl", "a"])
    }
}

@Suite("mdoc flag tables")
struct MdocFlagParserTests {
    let table = MdocFlagParser.parse(FlagFixtures.mdoc, utility: "demo", source: "fixture")

    @Test func readsShortOptionsAndValues() throws {
        let table = try #require(table)
        for letter in "abcdxHLPeqz" { #expect(table.shorts[letter] != nil, "missing -\(letter)") }
        #expect(table.shorts["d"]?.value == .required)
        #expect(table.shorts["d"]?.valueName == "depth")
        #expect(table.shorts["o"]?.value == .required)
        #expect(table.shorts["O"]?.value == .required)
        #expect(table.shorts["H"]?.value == FlagSpec.Value.none)
        #expect(table.shorts["I"]?.value == .optional)
    }

    @Test func aliasesOnOneItemShareTheValue() throws {
        let table = try #require(table)
        #expect(table.shorts["e"]?.value == .required)
        #expect(table.longs["--extended"]?.value == .required)
    }

    @Test func readsLongOptions() throws {
        let table = try #require(table)
        #expect(table.longs["--libxo"] != nil)
        #expect(table.longs["--color"]?.value == .required)
        #expect(table.longs["--args"]?.consumesRest == true)
        #expect(table.longs["--yes"] != nil)
        #expect(table.shorts["y"] != nil)
    }

    @Test func bareDashWordsInSynopsisCount() throws {
        #expect(try #require(table).shorts["w"] != nil)
    }

    @Test func formattingAndStandardsMacrosAddNothing() throws {
        let table = try #require(table)
        // `.Bk -words`, `.Bl -tag -width`, `.Ex -std` and `.St -p1003.1` are not options.
        for letter in "kstpgfnmr" { #expect(table.shorts[letter] == nil, "unexpected -\(letter)") }
        #expect(table.words.isEmpty)
    }

    @Test func combinedSynopsisLettersAreSwitches() throws {
        let table = try #require(table)
        #expect(table.words["-abc"] == nil)
        #expect(table.shorts["a"] != nil && table.shorts["b"] != nil && table.shorts["c"] != nil)
    }

    @Test func readsSummaries() throws {
        let table = try #require(table)
        #expect(table.shorts["d"]?.summary == "Descend at most depth levels below each operand")
        #expect(table.shorts["a"]?.summary == "Show all entries")
    }

    @Test func requiresTheUtilityInTheNameSection() {
        #expect(MdocFlagParser.parse(FlagFixtures.mdoc, utility: "demo2", source: "fixture") != nil)
        #expect(MdocFlagParser.parse(FlagFixtures.mdoc, utility: "other", source: "fixture") == nil)
    }

    @Test func rejectsPagesThatAreNotMdoc() {
        #expect(MdocFlagParser.parse(FlagFixtures.git, utility: "git-demo", source: "fixture") == nil)
    }

    @Test func readsWordOptionsAndNegations() throws {
        let table = try #require(MdocFlagParser.parse(FlagFixtures.words, utility: "netdemo", source: "fixture"))
        #expect(table.shorts.isEmpty)
        #expect(Set(table.words.keys) == ["-listall", "-getinfo", "-setpower", "-verify", "-noverify"])
        #expect(table.words["-getinfo"]?.value == .required)
    }

    /// screencapture writes `.It Fl T` and its value on the next line. Only an
    /// `.Ar` line there is a value: du writes `.It Fl h` then `.Dq Human-readable`,
    /// and tmutil `.It Sy addexclusion Op Fl pv` then the verb's `.Ar item`.
    @Test func valueOnTheLineAfterALoneItemOption() throws {
        let page = """
        .Dd June 1, 2026
        .Sh NAME
        .Nm cap
        .Sh DESCRIPTION
        .Bl -tag -width x
        .It Fl T
        .Ar <seconds>
        Wait this long first.
        .It Fl h
        .Dq Human-readable
        output.
        .It Sy exclude Op Fl p
        .Ar item ...
        Leaves an item out.
        .It Fl x
        Stay quiet.
        .El
        """
        let table = try #require(MdocFlagParser.parse(page, utility: "cap", source: "fixture"))
        #expect(table.shorts["T"]?.value == .required)
        #expect(table.shorts["T"]?.valueName == "<seconds>")
        #expect(table.shorts["h"]?.value == FlagSpec.Value.none)
        #expect(table.shorts["p"]?.value == FlagSpec.Value.none)
        #expect(table.shorts["x"]?.value == FlagSpec.Value.none)
        #expect(FlagScanner.scan(["-T5", "shot.png"], table: table).unknown.isEmpty)
        #expect(FlagScanner.scan(["-xT", "5", "shot.png"], table: table).unknown.isEmpty)
        #expect(FlagScanner.scan(["-hZ"], table: table).unknown.map(\.flag) == ["-Z"])
    }

    @Test func dashValueAndVerbFirst() throws {
        let page = """
        .Dd June 1, 2026
        .Sh NAME
        .Nm sig
        .Sh SYNOPSIS
        .Nm
        .Ar verb
        .Op Fl s Ar signal
        .Op Fl Ar signal
        """
        let table = try #require(MdocFlagParser.parse(page, utility: "sig", source: "fixture"))
        #expect(table.acceptsDashValue)
        #expect(table.verbFirst)
    }
}

@Suite("git flag tables")
struct GitManFlagParserTests {
    let table = GitManFlagParser.parse(FlagFixtures.git, utility: "git demo", source: "fixture")

    @Test func readsOptionsAndValues() throws {
        let table = try #require(table)
        #expect(table.longs["--all"] != nil)
        #expect(table.longs["--dry-run"] != nil)
        #expect(table.longs["--verify"] != nil)
        #expect(table.longs["--repo"]?.value == .required)
        #expect(table.longs["--repo"]?.valueName == "repository")
        #expect(table.longs["--untracked-files"]?.value == .optional)
        #expect(table.shorts["o"]?.value == .required)
        #expect(table.shorts["u"]?.value == .optional)
        #expect(table.shorts["n"] != nil)
        #expect(table.shorts["h"] != nil && table.longs["--help"] != nil)
        #expect(table.permutes && table.negatable)
    }

    @Test func negationWorksBothWays() throws {
        let table = try #require(table)
        #expect(table.longSpec("--no-verify") != nil)
        #expect(table.longSpec("--no-all") != nil)
        #expect(table.longSpec("--no-such") == nil)
    }

    @Test func summariesJoinWrappedLines() throws {
        #expect(try #require(table).longs["--repo"]?.summary == "The repository to push to when none is named")
    }

    @Test func examplesAgreeWithTheTable() throws {
        let table = try #require(table)
        let examples = ManPageExamples.git(FlagFixtures.git)
        #expect(examples == ["git demo --all -n"])
        #expect(ManPageExamples.agree(table, examples: examples, utility: "git", subcommand: "demo"))
        #expect(!ManPageExamples.agree(table, examples: ["git demo --bogus"], utility: "git", subcommand: "demo"))
    }

    @Test func delegation() {
        #expect(GitManFlagParser.delegates(#"git stash list [\fI<log\-options>\fR]"#) == ["log"])
        #expect(GitManFlagParser.delegates("nothing to see").isEmpty)
    }
}

@Suite("man page examples")
struct ManPageExamplesTests {
    @Test func mdocExamplesStartWithTheUtility() {
        #expect(ManPageExamples.mdoc(FlagFixtures.mdoc, utility: "demo") == ["demo -ad 2 dir"])
        #expect(ManPageExamples.render(["Nm", "Fl", "Fl", "all", "Ar", "file"], utility: "demo") == "demo --all file")
    }

    /// A page needs an example that runs its utility with an option, or it
    /// cannot vouch for its table; a page known to be incomplete never gives one.
    @Test func storeNeedsExamplesWithOptions() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("flag-fixture-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func write(_ name: String, _ text: String) throws -> String {
            let url = folder.appendingPathComponent(name)
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url.path
        }
        let none = try write("none.1", FlagFixtures.mdoc.replacingOccurrences(of: ".Dl \"demo -ad 2 dir\"", with: ""))
        let bare = try write("bare.1", FlagFixtures.mdoc.replacingOccurrences(of: "demo -ad 2 dir", with: "demo dir"))
        let stub = try write("afplay.1", FlagFixtures.mdoc.replacingOccurrences(of: "demo", with: "afplay"))
        let store = FlagTableStore()
        #expect(MdocFlagParser.parse(try #require(ManPageLocator.read(none)), utility: "demo", source: none) != nil)
        #expect(store.table(page: none, utility: "demo") == nil)
        #expect(store.table(page: bare, utility: "demo") == nil)
        #expect(MdocFlagParser.parse(try #require(ManPageLocator.read(stub)), utility: "afplay", source: stub) != nil)
        #expect(store.table(page: stub, utility: "afplay") == nil)
        let evidence = ManPageExamples.evidence(try #require(MdocFlagParser.parse(FlagFixtures.mdoc, utility: "demo", source: "x")),
                                                examples: ["demo dir", "demo -a dir", "other -Z"], utility: "demo")
        #expect(evidence == ManPageExamples.Evidence(runs: 2, runsWithOptions: 1, contradicts: false))
    }

    @Test func storeDropsATableItsExamplesContradict() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("flag-fixture-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let good = folder.appendingPathComponent("demo.1")
        try FlagFixtures.mdoc.write(to: good, atomically: true, encoding: .utf8)
        let bad = folder.appendingPathComponent("bad.1")
        try FlagFixtures.mdoc.replacingOccurrences(of: "demo -ad 2 dir", with: "demo -K dir")
            .write(to: bad, atomically: true, encoding: .utf8)
        let store = FlagTableStore()
        #expect(store.table(page: good.path, utility: "demo") != nil)
        #expect(store.table(page: bad.path, utility: "demo") == nil)
    }
}
