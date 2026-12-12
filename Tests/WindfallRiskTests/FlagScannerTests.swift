import Testing
@testable import WindfallRisk

/// A getopt table like ls or du, built by hand.
private let getopt: FlagTable = {
    var table = FlagTable(utility: "demo", source: "fixture")
    for letter in "alhR1" { table.add("-" + String(letter)) }
    table.add("-n", FlagSpec(value: .required, valueName: "count"))
    table.add("-I", FlagSpec(value: .optional))
    table.add("--color", FlagSpec(value: .required))
    table.add("--colorize")
    table.add("--args", FlagSpec(value: .required, consumesRest: true))
    return table
}()

/// A table of whole single-dash words, like networksetup or hdiutil.
private let wordTable: FlagTable = {
    var table = FlagTable(utility: "netdemo", source: "fixture")
    table.add("-getinfo", FlagSpec(value: .required))
    table.add("-listall")
    table.add("-setpower", FlagSpec(value: .required))
    table.add("-o", FlagSpec(value: .required))
    return table
}()

private func unknown(_ words: [String], _ table: FlagTable = getopt) -> [String] {
    FlagScanner.scan(words, table: table).unknown.map(\.flag)
}

@Suite("Flag scanner")
struct FlagScannerTests {
    @Test(arguments: [
        ["-la"], ["-l", "-a", "dir"], ["-n5"], ["-n", "5"], ["-n", "-Z"], ["-ln", "-Z"], ["-I"], ["-Ifmt"],
        ["--color=auto"], ["--color", "always"], ["--col"], ["--colorize"], ["-1"], ["-1la"], ["-5"], ["-10"], ["-5d"],
        ["--", "-Z"], ["-"], ["dir", "-Z"], ["-$flag"], ["--$opt"], ["-n$count"], ["-l -Z"], ["--args", "-Z", "--bad"],
        ["-a", "--color=x y"],
    ])
    func acceptsValidOrUncertainWords(_ words: [String]) {
        #expect(unknown(words).isEmpty, "\(words)")
    }

    @Test func reportsUnknownOptions() {
        #expect(unknown(["-lZ"]) == ["-Z"])
        #expect(unknown(["-Z", "dir"]) == ["-Z"])
        #expect(unknown(["--max-depth=1", "dir"]) == ["--max-depth"])
        #expect(unknown(["--colour"]) == ["--colour"])
        #expect(unknown(["-l", "--recurse", "-x"]) == ["--recurse", "-x"])
        // A digit the table lists starts combined letters, as getopt reads it.
        #expect(unknown(["-1d"]) == ["-d"])
    }

    @Test func keepsTheWordAnOptionCameFrom() {
        let found = FlagScanner.scan(["-laZ"], table: getopt).unknown
        #expect(found == [UnknownFlag(flag: "-Z", word: "-laZ")])
    }

    @Test func stopsAtTheFirstOperandUnlessTheTablePermutes() {
        #expect(unknown(["origin", "--bogus"]).isEmpty)
        var permuting = getopt
        permuting.permutes = true
        #expect(unknown(["origin", "main", "--bogus"], permuting) == ["--bogus"])
        #expect(FlagScanner.scan(["foreach", "--bogus"], table: permuting, stop: { $0 == "foreach" }).unknown.isEmpty)
    }

    @Test func verbFirstTablesCheckOptionsAfterTheVerb() {
        var verbs = wordTable
        verbs.verbFirst = true
        #expect(unknown(["create", "-output", "x"], verbs) == ["-output"])
        #expect(unknown(["create", "image", "-output"], verbs).isEmpty)
    }

    @Test func wordTablesReportWholeWords() {
        #expect(unknown(["-getinfo", "Wi-Fi"], wordTable).isEmpty)
        #expect(unknown(["-getairportinfo"], wordTable) == ["-getairportinfo"])
        #expect(unknown(["-output", "x.dmg"], wordTable) == ["-output"])
        #expect(unknown(["-o", "x.dmg"], wordTable).isEmpty)
        // getopt_long_only takes an unambiguous start of a word.
        #expect(unknown(["-list"], wordTable).isEmpty)
    }

    @Test func dashValueTablesAcceptAnyDashWord() {
        var signals = getopt
        signals.acceptsDashValue = true
        #expect(unknown(["-HUP", "1234"], signals).isEmpty)
        #expect(unknown(["--bogus"], signals) == ["--bogus"])
    }

    @Test func chmodModesAreOperands() {
        var chmod = FlagTable(utility: "chmod", source: "fixture")
        for letter in "Rfhv" { chmod.add("-" + String(letter)) }
        #expect(FlagScanner.scan(["-w", "file"], table: chmod).unknown.isEmpty)
        #expect(FlagScanner.scan(["-R", "-x", "dir"], table: chmod).unknown.isEmpty)
        #expect(FlagScanner.scan(["-Z", "644", "file"], table: chmod).unknown.map(\.flag) == ["-Z"])
    }

    @Test func gitStyleNegationAndAbbreviation() {
        var git = FlagTable(utility: "git demo", source: "fixture")
        git.add("--verify")
        git.add("--force-with-lease", FlagSpec(value: .optional))
        git.negatable = true
        git.permutes = true
        #expect(FlagScanner.scan(["--no-verify", "--force-with"], table: git).unknown.isEmpty)
        #expect(FlagScanner.scan(["--force-with-checks"], table: git).unknown.map(\.flag) == ["--force-with-checks"])
    }
}

@Suite("Flag hints")
struct FlagHintsTests {
    private var du: FlagTable {
        var table = FlagTable(utility: "du", source: "fixture")
        table.add("-d", FlagSpec(value: .required, valueName: "depth", summary: "Display an entry for all files depth directories deep"))
        table.add("-s", FlagSpec(summary: "Display an entry for each specified file"))
        table.add("-h", FlagSpec(summary: "Human-readable output"))
        table.add("-A", FlagSpec(summary: "Display the apparent size instead of the disk usage"))
        return table
    }

    @Test func findsOptionsByTheWordsOfTheirDescriptions() {
        let close = FlagHints.closest(to: "--max-depth", in: du, limit: 3).map(\.flag)
        #expect(close.first == "-d")
        #expect(FlagHints.closest(to: "--apparent-size", in: du, limit: 3).first?.flag == "-A")
    }

    @Test func findsOptionsBySpelling() {
        var table = FlagTable(utility: "netdemo", source: "fixture")
        table.add("-getairportnetwork")
        table.add("-getairportpower")
        table.add("-listallhardwareports")
        let close = FlagHints.closest(to: "-getairportinfo", in: table, limit: 3).map(\.flag)
        #expect(close.prefix(2).sorted() == ["-getairportnetwork", "-getairportpower"])
    }

    @Test func hintTextNamesTheValue() {
        let hint = FlagHints.hint(for: UnknownFlag(flag: "--max-depth", word: "--max-depth=1"), table: du)
        #expect(hint.hasPrefix("options du does have that may fit: -d depth (Display an entry"))
    }

    @Test func smallTablesAreListed() {
        var mkdir = FlagTable(utility: "mkdir", source: "fixture")
        mkdir.add("-m", FlagSpec(value: .required))
        mkdir.add("-p")
        mkdir.add("-v")
        #expect(FlagHints.hint(for: UnknownFlag(flag: "--parents", word: "--parents"), table: mkdir)
            == "the mkdir man page lists these options: -m -p -v")
    }

    /// A hint says what the page lists, never what the utility takes, since a
    /// page can list fewer options than its binary accepts.
    @Test func hintsNeverClaimTheUtilityTakesOnlyTheListedOptions() {
        var small = FlagTable(utility: "demo", source: "fixture")
        small.add("-h")
        var letters = FlagTable(utility: "letters", source: "fixture")
        for letter in "abcdefghijklmnopqrstu" { letters.add("-" + String(letter)) }
        let hints = [
            FlagHints.hint(for: UnknownFlag(flag: "-v", word: "-v"), table: small),
            FlagHints.hint(for: UnknownFlag(flag: "--volume", word: "--volume"), table: letters),
            FlagHints.hint(for: UnknownFlag(flag: "-Z", word: "-Z"), table: letters),
        ]
        #expect(hints[0] == "the demo man page lists these options: -h")
        #expect(hints[1].hasPrefix("the letters man page lists no long options; its single-letter options are -a -b"))
        #expect(hints[2].hasPrefix("the letters man page lists these single-letter options: -a -b"))
        for hint in hints {
            #expect(!hint.contains("takes"), "\(hint)")
            #expect(!hint.contains(" only "), "\(hint)")
        }
    }

    @Test func editDistance() {
        #expect(FlagHints.distance("kitten", "sitting") == 3)
        #expect(FlagHints.distance("", "abc") == 3)
        #expect(FlagHints.clip("one two three four", 9) == "one two...")
    }
}
