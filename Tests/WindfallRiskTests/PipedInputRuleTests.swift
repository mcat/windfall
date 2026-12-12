import Foundation
import Testing
import WindfallKit
@testable import WindfallRisk

/// `stdinLint` of Evals/experiments/stdin-input.md: with piped input, an
/// error when the first simple command reads a file from the listing.
@Suite("Piped-input lint rule")
struct PipedInputRuleTests {
    static let listing = ["README.md", "notes.txt", "output.log", "report v2.csv", "src/", "(3 more)"]

    static func names(_ command: String) -> [String] {
        PipedInputRule.check(command, listing: listing).map(\.message)
    }

    // MARK: what it reports

    @Test(arguments: [
        "grep -v '^$' output.log",
        "grep -v '^$' ./output.log",
        "cat output.log | sort",
        "head -n 5 output.log",
        "awk '{print $1}' output.log",
        "env LC_ALL=C sort output.log",
        "time wc -l output.log",
        "grep -c error output.log && echo done",
    ])
    func reportsAListedFileOperand(_ command: String) throws {
        let issues = PipedInputRule.check(command, listing: Self.listing)
        let issue = try #require(issues.first)
        #expect(issues.count == 1)
        #expect(issue.severity == .error)
        #expect(issue.message.contains("output.log") && issue.message.contains("piped in"))
        #expect(issue.fixHint?.contains("standard input") == true)
    }

    @Test(arguments: ["sort -n < output.log", "< output.log sort -n", "sort -n 0< ./output.log"])
    func reportsARedirectionFromAListedFile(_ command: String) throws {
        let issues = PipedInputRule.check(command, listing: Self.listing)
        let issue = try #require(issues.first)
        #expect(issues.count == 1)
        #expect(issue.severity == .error)
        #expect(issue.message.hasPrefix("< "))
        #expect(issue.fixHint?.contains("standard input") == true)
    }

    @Test func quotedNamesAndEachFileOnce() {
        #expect(Self.names("cut -d, -f1 'report v2.csv'").count == 1)
        #expect(Self.names("cat notes.txt output.log notes.txt").count == 2)
    }

    // MARK: what it leaves alone

    @Test(arguments: [
        "sort -nr",
        "grep -v '^$'",
        "sort -nr 13 5 42 7 100",            // operands, but no listed file
        "grep -r TODO src",                   // a folder
        "grep -r TODO src/",
        "cat > notes.txt",                    // writes a file
        "cat >> notes.txt",
        "tee notes.txt",                      // tee writes its operands
        "patch notes.txt",                    // patch reads the patch on standard input
        "diff - notes.txt",                   // reads the input by name as well
        "cat /dev/stdin notes.txt",
        "grep -f notes.txt",                  // a pattern file
        "grep --file notes.txt",
        "awk -f notes.txt",
        "sort -o notes.txt",                  // output
        "xargs grep x notes.txt",             // the input becomes arguments
        "sort | grep notes.txt",              // not the first simple command
        "sort -n; cat notes.txt",
        "cat missing.txt",                    // not in the listing
        "cat '(3 more)'",                     // the "(N more)" marker is no file
    ])
    func leavesAlone(_ command: String) {
        #expect(Self.names(command).isEmpty)
    }

    @Test func anEmptyListingReportsNothing() {
        #expect(PipedInputRule.check("cat notes.txt", listing: []).isEmpty)
        #expect(PipedInputRule.check("cat notes.txt", listing: ["src/"]).isEmpty)
    }

    // MARK: review of 2026-11-24

    /// A listing with the names the review's probes used.
    static let wide = [
        "README.md", "LICENSE", "Makefile", "TODO", "notes.txt", "my notes.txt", "users.txt", "header.txt",
        "expected.txt", "app.log", "data.csv", "data.json", "parse.py", "process.sh", "app.db", "backup.tgz",
        "out.txt", "src/", "(3 more)",
    ]

    /// The names the rule reports for `command` in `wide`, as the messages write them.
    static func reported(_ command: String) -> [String] {
        PipedInputRule.check(command, listing: wide).map { name(in: $0.message) }
    }

    static func name(in message: String) -> String {
        if let range = message.range(of: " feeds the command") {
            let head = message[..<range.lowerBound]
            return String(head.drop { $0 != " " }.dropFirst())
        }
        let start = message.range(of: "the command reads ")!.upperBound
        let end = message.range(of: " from this folder")!.lowerBound
        return String(message[start..<end])
    }

    /// A pattern, program, script or database is not the input. Each of
    /// these reads standard input, or names no input file at all.
    @Test(arguments: [
        // grep's first operand is its pattern, and -e gives a pattern.
        "grep -v notes.txt", "grep TODO", "grep -n TODO", "grep -Fx README.md", "grep -e notes.txt -e users.txt",
        "grep -q users.txt && echo found", "grep -v Makefile", "grep -v -e README.md -e LICENSE",
        "grep \"my notes.txt\"", "grep -c -e LICENSE", "grep --regexp=TODO", "egrep -v TODO", "fgrep -x LICENSE",
        // awk, sed and jq: the first operand is the program.
        "awk TODO", "sed -n TODO", "jq TODO",
        // An interpreter's script, and a database.
        "python3 parse.py", "python3 parse.py > out.txt", "sh process.sh", "bash ./process.sh", "zsh process.sh",
        "perl parse.py", "ruby parse.py", "node parse.py", "swift parse.py",
        "sqlite3 app.db", "sqlite3 app.db '.import --csv /dev/stdin items'", "sqlite3 -csv app.db 'select 1'",
    ])
    func aProgramOperandIsNotTheInput(_ command: String) {
        #expect(Self.reported(command).isEmpty)
    }

    /// After the pattern or program, the operands are files the command reads.
    static let operandsAfterTheProgramAreInputCases: [(String, [String])] = [
        ("grep TODO notes.txt", ["notes.txt"]),
        ("grep -n TODO notes.txt users.txt", ["notes.txt", "users.txt"]),
        ("grep -e TODO notes.txt", ["notes.txt"]),
        ("grep -f TODO users.txt", ["users.txt"]),
        ("awk -f TODO users.txt", ["users.txt"]),
        ("awk '{print $1}' users.txt", ["users.txt"]),
        ("sed -e s/a/b/ notes.txt", ["notes.txt"]),
        ("sed -f TODO notes.txt", ["notes.txt"]),
        ("jq . data.json", ["data.json"]),
        ("jq -f TODO data.json", ["data.json"]),
        ("python3 parse.py notes.txt", ["notes.txt"]),
        ("python3 -c 'import sys' notes.txt", ["notes.txt"]),
        ("perl -ne print users.txt", ["users.txt"]),
        ("bash -c 'sort \"$1\"' sh users.txt", ["users.txt"]),
    ]

    @Test(arguments: Self.operandsAfterTheProgramAreInputCases)
    func operandsAfterTheProgramAreInput(_ command: String, _ names: [String]) {
        #expect(Self.reported(command) == names)
    }

    /// Standard input named by an option value, `/dev/fd/0` or a process
    /// substitution that reads it: the command reads the input.
    @Test(arguments: [
        "grep -Fxf - users.txt", "grep -vFf /dev/stdin users.txt", "grep --file=- users.txt", "grep -f /dev/fd/0 users.txt",
        "diff <(cat) expected.txt", "diff <(sort) <(sort expected.txt)", "comm -23 <(sort) <(sort users.txt)",
        "diff -u expected.txt /dev/fd/0", "cmp /dev/fd/0 expected.txt",
        "tar -czf backup.tgz --files-from=-", "tar -czf backup.tgz -T -", "tar -xzf -", "tar -tf /dev/stdin",
    ])
    func standardInputByOptionOrSubstitution(_ command: String) {
        #expect(Self.reported(command).isEmpty)
    }

    /// A `-` that is an option's value is not standard input, unless the
    /// option names a file the command reads.
    static let aDashOptionValueIsNotStandardInputCases: [(String, [String])] = [
        ("cut -d '-' -f 1 notes.txt", ["notes.txt"]),
        ("awk -F '-' '{print $1}' notes.txt", ["notes.txt"]),
        ("sort -t - -k 2 users.txt", ["users.txt"]),
        ("cut -d - -f 2 data.csv", ["data.csv"]),
        ("grep -e - app.log", ["app.log"]),
        ("paste -d - notes.txt users.txt", ["notes.txt", "users.txt"]),
        ("tar -czf - notes.txt", ["notes.txt"]),
        ("diff <(sort users.txt) expected.txt", ["expected.txt"]),
    ]

    @Test(arguments: Self.aDashOptionValueIsNotStandardInputCases)
    func aDashOptionValueIsNotStandardInput(_ command: String, _ names: [String]) {
        #expect(Self.reported(command) == names)
    }

    /// With the value table, the usual spellings still report the file.
    static let valuesThenTheFileCases: [(String, [String])] = [
        ("tail -n +2 users.txt", ["users.txt"]),
        ("head -5 notes.txt", ["notes.txt"]),
        ("column -t -s, data.csv", ["data.csv"]),
        ("jq -r .name data.json", ["data.json"]),
        ("cut -c1-10 notes.txt", ["notes.txt"]),
        ("sort -rn -k2 users.txt", ["users.txt"]),
        ("awk -v n=2 'NR > n' notes.txt", ["notes.txt"]),
        ("tar czf backup.tgz notes.txt", ["notes.txt"]),
    ]

    @Test(arguments: Self.valuesThenTheFileCases)
    func valuesThenTheFile(_ command: String, _ names: [String]) {
        #expect(Self.reported(command) == names)
    }

    /// Option values that are not the input: an output file, a variable's file, a field.
    @Test(arguments: [
        "base64 -d -o out.txt", "jq --arg f data.json '.x'", "jq --slurpfile ref data.json '.x'",
        "jq -n --argjson v data.json '$v'", "jq --rawfile t notes.txt .",
        "sort -k1,1 -o out.txt", "head -n 5", "uniq -f 1",
    ])
    func optionValuesThatAreNotInput(_ command: String) {
        #expect(Self.reported(command).isEmpty)
    }

    /// A first command that does not read standard input, or a file read
    /// before a later command reads standard input.
    @Test(arguments: [
        "[ -f notes.txt ] && cat >> notes.txt", "touch notes.txt && cat >> notes.txt",
        "cp notes.txt notes.bak && cat > notes.txt", "test -s notes.txt || cat > notes.txt",
        "if [[ -s notes.txt ]]; then cat >> notes.txt; else cat > notes.txt; fi",
        "{ cat header.txt; cat; }", "(cat header.txt; cat) > out.txt", "cat header.txt; sort",
        "echo notes.txt", "mv notes.txt notes.bak && cat > notes.txt",
        "while IFS= read -r line; do printf '%s\\n' \"$line\"; done",
    ])
    func theFirstCommandDoesNotReadTheInputInstead(_ command: String) {
        #expect(Self.reported(command).isEmpty)
    }

    static let aLaterCommandMustReadStandardInputCases: [(String, [String])] = [
        ("cat header.txt | sort", ["header.txt"]),
        ("cat header.txt; echo done", ["header.txt"]),
        ("cat header.txt && ls", ["header.txt"]),
    ]

    @Test(arguments: Self.aLaterCommandMustReadStandardInputCases)
    func aLaterCommandMustReadStandardInput(_ command: String, _ names: [String]) {
        #expect(Self.reported(command) == names)
    }

    /// An input redirection on the loop or group the line starts with, and `<>`.
    static let redirectionsIntoTheFirstCompoundCases: [(String, [String])] = [
        ("while read -r line; do echo \"$line\"; done < notes.txt", ["notes.txt"]),
        ("while read -r line; do echo \"$line\"; done < notes.txt | sort", ["notes.txt"]),
        ("{ sort; } < users.txt", ["users.txt"]),
        ("if true; then sort; fi < users.txt", ["users.txt"]),
        ("while read -r a; do while read -r b; do echo; done < header.txt; done < notes.txt", ["notes.txt"]),
        ("sort <> users.txt", ["users.txt"]),
    ]

    @Test(arguments: Self.redirectionsIntoTheFirstCompoundCases)
    func redirectionsIntoTheFirstCompound(_ command: String, _ names: [String]) {
        #expect(Self.reported(command) == names)
    }

    @Test(arguments: [
        "sort; while read -r l; do echo \"$l\"; done < notes.txt",
        "while read -r line; do echo \"$line\"; done",
        "{ sort; } > users.txt",
    ])
    func redirectionsOutsideTheFirstCompound(_ command: String) {
        #expect(Self.reported(command).isEmpty)
    }

    /// Names as the file system resolves them: in any case, after $PWD, and through a glob.
    static let namesAsTheFileSystemResolvesThemCases: [(String, [String])] = [
        ("grep ERROR *.log", ["*.log"]),
        ("cat ./*.csv", ["./*.csv"]),
        ("grep -i error App.log", ["App.log"]),
        ("wc -l NOTES.TXT", ["NOTES.TXT"]),
        ("sort -u \"$PWD/users.txt\"", ["$PWD/users.txt"]),
        ("sort -k1,1 \"${PWD}/data.csv\"", ["${PWD}/data.csv"]),
    ]

    @Test(arguments: Self.namesAsTheFileSystemResolvesThemCases)
    func namesAsTheFileSystemResolvesThem(_ command: String, _ names: [String]) {
        #expect(Self.reported(command) == names)
    }

    @Test(arguments: ["grep ERROR '*.log'", "grep ERROR *.zip", "grep ERROR \"*.log\"", "ls src/*.log"])
    func quotedOrUnmatchedGlobs(_ command: String) {
        #expect(Self.reported(command).isEmpty)
    }

    @Test func theFolderPathPrefix() async {
        let context = ShellContext(cwd: "~/p", shell: "/bin/zsh", osVersion: "macOS", dirListing: Self.wide,
                                   stdinExcerpt: "b\na", stdinIsPiped: true)
        let issues = await Self.linter(true).validate("sort ~/p/users.txt", context: context)
        #expect(issues.contains { $0.message.contains("~/p/users.txt") && $0.message.hasSuffix("piped in") })
        let elsewhere = await Self.linter(true).validate("sort ~/q/users.txt", context: context)
        #expect(!elsewhere.contains { $0.message.hasSuffix("piped in") })
    }

    // MARK: the linter

    static func context(piped: Bool, excerpt: String? = "3\n1\n2") -> ShellContext {
        ShellContext(cwd: "~/p", shell: "/bin/zsh", osVersion: "macOS", dirListing: listing, stdinExcerpt: excerpt, stdinIsPiped: piped)
    }

    static func linter(_ on: Bool) -> CommandLinter {
        var linter = CommandLinter(checksSyntax: false)
        linter.features.stdinLint = on
        return linter
    }

    @Test func theLinterReportsItOnlyWithTheSwitchAndPipedInput() async {
        let command = "grep -v '^$' output.log"
        let plain = await Self.linter(false).validate(command)
        #expect(await Self.linter(true).validate(command, context: Self.context(piped: true)).count == plain.count + 1)
        #expect(await Self.linter(false).validate(command, context: Self.context(piped: true)) == plain)
        // A Ctrl-G fix: the excerpt is a failed command's output.
        #expect(await Self.linter(true).validate(command, context: Self.context(piped: false)) == plain)
        #expect(await Self.linter(true).validate(command, context: Self.context(piped: true, excerpt: nil)) == plain)
        // No context, as in the suites and the lint dump.
        #expect(await Self.linter(true).validate(command) == plain)
    }

    @Test func errorsComeBeforeWarnings() async throws {
        // A path that does not exist is a warning; the listed operand is the error.
        let issues = await Self.linter(true).validate("./no-such-tool output.log", context: Self.context(piped: true))
        let severities = issues.map(\.severity)
        let firstWarning = try #require(severities.firstIndex(of: .warning))
        #expect(severities[firstWarning...].allSatisfy { $0 == .warning })
        #expect(issues.first?.message.contains("piped in") == true)
    }
}
