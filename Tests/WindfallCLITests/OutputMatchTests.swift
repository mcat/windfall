import Testing
@testable import WindfallCLI

/// Each stdout comparison mode, without the sandbox.
@Suite struct OutputMatchTests {
    func same(_ a: String, _ b: String, _ mode: CompareMode) -> Bool { OutputMatch.mismatch(a, b, mode: mode) == nil }

    @Test func exactTrimsOnlyTheEnd() {
        #expect(same("a b\nc\n\n  ", "a b\nc", .exact))
        #expect(!same("a  b\n", "a b\n", .exact))
        #expect(!same("./a\n", "a\n", .exact))
        #expect(OutputMatch.mismatch("abc", "abd", mode: .exact)?.contains("byte 2") == true)
    }

    @Test func linesKeepOrderAndDropDotSlash() {
        #expect(same("./a.txt\n./b/c.txt  \n", "a.txt\nb/c.txt\n", .lines))
        #expect(same("\n\na\n\n", "a", .lines))
        #expect(same(".\n./x\n", ".\nx\n", .lines))
        #expect(!same("b\na\n", "a\nb\n", .lines))
        #expect(same("apple\t\t\tapple\n       4\n", "apple    apple\n4\n", .lines))
        #expect(same("{\n    \"a\": 1\n}\n", "{\n  \"a\": 1\n}\n", .lines))
        #expect(!same("a b\n", "ab\n", .lines))
        #expect(OutputMatch.mismatch("a\n", "a\nb\n", mode: .lines)?.contains("missing: \"b\"") == true)
        #expect(OutputMatch.mismatch("a\nx\n", "a\nb\n", mode: .lines)?.contains("line 2") == true)
    }

    @Test func fixturePathsReadAsRelative() {
        func same(_ a: String, _ b: String, _ mode: CompareMode) -> Bool {
            OutputMatch.mismatch(a, b, mode: mode, fixture: "~/project") == nil
        }
        #expect(same("~/project/big.log\n~/project/my notes.txt\n", "./big.log\nmy notes.txt\n", .set))
        #expect(same("2.5M ~/project\n2.0M ~/project/big\n", "2.5M\t.\n2.0M\t./big\n", .lines))
        #expect(same("./src/main.swift:1:TODO\n", "src/main.swift:1:TODO\n", .lines))
        #expect(!same("~/project/big.log\n", "big.log\n", .exact))
        #expect(!same("~/other/big.log\n", "big.log\n", .set))
        #expect(OutputMatch.mismatch("~/project/big.log\n", "big.log\n", mode: .set) != nil)
    }

    @Test func setIgnoresOrderAndRepeats() {
        #expect(same("b\na\na\n", "a\nb\n", .set))
        let reason = OutputMatch.mismatch("a\nc\n", "a\nb\n", mode: .set)
        #expect(reason?.contains("missing \"b\"") == true && reason?.contains("extra \"c\"") == true)
    }

    @Test func sortedCountsRepeats() {
        #expect(same("b\na\na\n", "a\na\nb\n", .sorted))
        #expect(!same("b\na\n", "a\na\nb\n", .sorted))
    }

    @Test func containsNeedsEveryReferenceLine() {
        #expect(same("total 8\n-rw-r--r--  1 user  staff  23 todo.txt\n", "todo.txt\n", .contains))
        #expect(same("   4 todo.txt\n", "4 todo.txt", .contains))
        #expect(!same("notes.txt\n", "todo.txt\n", .contains))
        #expect(same("anything", "", .contains))
    }

    /// A reference line must not be found by cutting a word in two: a
    /// bigger size or a longer file name is another fact. A folder in front
    /// is allowed, since `git show` prints paths as a/README.md and b/README.md.
    @Test func containsDoesNotCutWords() {
        #expect(!same("1768 ~/file12.bin\n", "768 ~/file12.bin\n", .contains))
        #expect(!same("4 old-todo.txt\n", "todo.txt\n", .contains))
        #expect(!same("todo.txt.bak\n", "todo.txt\n", .contains))
        #expect(!same("src/login.swift\n", "src\n", .contains))
        #expect(!same("ann@example.com.au\n", "ann@example.com\n", .contains))
        #expect(!same("x.ann@example.com\n", "ann@example.com\n", .contains))
        #expect(same("diff --git a/README.md b/README.md\n+++ b/src/login.swift\n", "README.md\nsrc/login.swift\n", .contains))
        #expect(same("Ann <ann@example.com>\n", "ann@example.com\n", .contains))
        #expect(same(" README.md | 1 +\n src/login.swift | 1 +\n", "README.md\nsrc/login.swift\n", .contains))
        #expect(same("ProductVersion:\t27.2.1\n", "27.2.1", .contains))
        #expect(same("-rw-r--r-- 0 user staff 3 Jan 1 2026 release-1.2/x\n", "release-1.2/x", .contains))
        // An end that is not a word character may touch anything.
        #expect(same("x(HEAD -> main)y\n", "(HEAD -> main)\n", .contains))
        #expect(OutputMatch.containsWords("a b", "a b"))
        #expect(!OutputMatch.containsWords("ab", "abc"))
    }

    @Test func numericComparesWholeNumbersOnly() {
        #expect(same("       4 todo.txt\n", "4\n", .numeric))
        #expect(same("4 report2.csv", "4", .numeric))
        #expect(same("cpu: 12.50%", "12.5", .numeric))
        #expect(!same("5\n", "4\n", .numeric))
        #expect(!same("4 4", "4", .numeric))
        #expect(OutputMatch.numbers("a=1, b=-2.5 (3) 4x") == [1, -2.5, 3])
        #expect(OutputMatch.numbers("1.5M\tnode_modules 2K 3GiB 10B") == [1_572_864, 2048, 3 * 1_073_741_824, 10])
        #expect(same("1.5M\tnode_modules\n", "1.5M node_modules", .numeric))
        #expect(!same("", "1.5M\tnode_modules\n", .numeric))
    }

    @Test func numericCountsLinesInAnyOrderWhenTheReferenceHasSeveral() {
        // Per-file counts and a total, in find's order and in glob order.
        let reference = "       3 ./my pkg/tool.py\n       2 ./app.py\n       1 ./pkg/util.py\n       6 total\n"
        #expect(same("2 app.py\n3 my pkg/tool.py\n1 pkg/util.py\n6 total\n", reference, .numeric))
        // The same numbers spread over other lines, or a line missing or extra, still fail.
        #expect(!same("3 2\n1\n6\n", reference, .numeric))
        #expect(!same("2 app.py\n3 my pkg/tool.py\n6 total\n", reference, .numeric))
        #expect(!same("2 app.py\n3 my pkg/tool.py\n1 pkg/util.py\n6 total\n4 other.py\n", reference, .numeric))
        // One line of numbers keeps its order.
        #expect(!same("2 1\n", "1 2\n", .numeric))
        #expect(same("1\n2\n", "1 2\n", .numeric))
    }

    @Test func containsRejectsTheCaseRejectLines() {
        let reference = "README.md\nsrc/login.swift\n"
        let listing = "README.md\nreport.csv\nsrc/login.swift\nsrc/main.swift\ntodo.txt\n"
        #expect(OutputMatch.mismatch(listing, reference, mode: .contains) == nil)
        let reason = OutputMatch.mismatch(listing, reference, mode: .contains, reject: ["todo.txt"])
        #expect(reason?.contains("todo.txt") == true)
        #expect(OutputMatch.mismatch("README.md | 1 +\nsrc/login.swift | 1 +\n", reference, mode: .contains, reject: ["todo.txt"]) == nil)
        // Whole words only, and paths read as relative, as for reference lines.
        #expect(OutputMatch.mismatch(reference + "old-todo.txt\n", reference, mode: .contains, reject: ["todo.txt"]) == nil)
        #expect(OutputMatch.mismatch(reference + "~/project/todo.txt\n", reference, mode: .contains, fixture: "~/project",
                                     reject: ["./todo.txt"]) != nil)
        #expect(OutputMatch.mismatch(reference + "a/todo.txt\n", reference, mode: .contains, reject: ["todo.txt"]) != nil)
    }

    @Test func linksAreComparedByWhereTheyPoint() {
        let links = LinkPlace(home: "/private/var/folders/x/T/windfall-sandbox-1/home", fixtureName: "project")
        let place = links.place(of: "build-42", linkAt: "latest")
        #expect(place == "~/project/build-42")
        for target in ["./build-42", "build-42/", "../project/build-42", "a/../build-42",
                       "/private/var/folders/x/T/windfall-sandbox-1/home/project/build-42",
                       "/var/folders/x/T/windfall-sandbox-1/home/project/build-42"] {
            #expect(links.place(of: target, linkAt: "latest") == place, "\(target)")
        }
        #expect(links.place(of: "build-41", linkAt: "latest") != place)
        #expect(links.place(of: "../build-42", linkAt: "sub/latest") == place)
        #expect(links.place(of: "project/build-42", linkAt: "~/latest") == place)
        // Outside the fake home the text stays as it is.
        #expect(links.place(of: "/usr/bin/true", linkAt: "t") == "absolute /usr/bin/true")
        #expect(links.place(of: "../../../etc", linkAt: "x") == "outside ../../../etc")
    }

    @Test func noneIgnoresStdout() {
        #expect(same("x", "y", .none))
        #expect(!same("x", "x", .unknown("fuzzy")))
    }
}
