import Testing
import WindfallKit
@testable import WindfallRisk

struct LintCase: CustomTestStringConvertible, Sendable {
    let command: String
    let fixContains: String?
    init(_ command: String, fix: String? = nil) {
        self.command = command
        self.fixContains = fix
    }
    var testDescription: String { command }
}

/// Static rules only: no subprocess and no PATH lookup, so results do not depend on the machine.
private let staticLinter = CommandLinter(checksSyntax: false, checksExistence: false)

private func errors(_ command: String) -> [ValidationIssue] {
    staticLinter.staticIssues(command).filter { $0.severity == .error }
}

@Suite("BSD compatibility rules")
struct BSDRuleTests {
    static let failing: [LintCase] = [
        LintCase("du -h --max-depth=1 .", fix: "du -d 1"),
        LintCase("du --max-depth 2", fix: "du -d 2"),
        LintCase("top -p 812", fix: "top -pid 812"),
        LintCase("top -b -n 1", fix: "top -l 1"),
        LintCase("ps aux --sort=-%mem", fix: "ps -Ao"),
        LintCase("netstat -tulpn", fix: "lsof -nP"),
        LintCase("netstat -plnt | grep 8080", fix: "lsof -nP"),
        LintCase("stat -c %s file.txt", fix: "stat -f"),
        LintCase("stat --format=%s file.txt", fix: "stat -f"),
        LintCase("sed -i 's/foo/bar/' file.txt", fix: "sed -i ''"),
        LintCase("sed -i -e 's/foo/bar/' file.txt", fix: "sed -i ''"),
        LintCase("sed -Ei 's/a+/b/' file.txt", fix: "sed -i ''"),
        LintCase("sed --in-place 's/a/b/' f", fix: "sed -i ''"),
        LintCase("find . -type f -printf '%s %p\\n'", fix: "stat -f"),
        LintCase("date -d '2024-01-01' +%s", fix: "date -j -f"),
        LintCase("date --date=yesterday", fix: "date -v-1d"),
        LintCase("grep -P '\\d+' log.txt", fix: "grep -E"),
        LintCase("grep -oP 'id=\\K\\d+' log.txt", fix: "grep -E"),
        LintCase("cp --parents src/a.txt dest/", fix: "rsync -R"),
        LintCase("head -n -5 file.txt", fix: "tail -r"),
        LintCase("head -n-1 file.txt", fix: "tail -r"),
        LintCase("zip -r mydir archive.zip", fix: "zip -r archive.zip mydir"),
        LintCase("sudo sed -i 's/a/b/' /etc/hosts", fix: "sed -i ''"),
        LintCase("find . -name '*.txt' | xargs sed -i 's/a/b/'", fix: "sed -i ''"),
        LintCase("find . -name '*.log' -exec grep -P 'x\\d' {} +", fix: "grep -E"),
        LintCase("echo $(du --max-depth=1)", fix: "du -d 1"),
    ]

    static let passing: [String] = [
        "du -h -d 1 .",
        "stat -f %z file.txt",
        "sed -i '' 's/foo/bar/' file.txt",
        "sed -i.bak 's/foo/bar/' file.txt",
        "sed -i .bak 's/foo/bar/' file.txt",
        "sed -e 's/a/b/' -i '' file.txt",
        "sed -n 's/a/b/p' file.txt",
        "find . -type f -print",
        "date -j -f '%Y-%m-%d' '2024-01-01' +%s",
        "date -v-1d +%Y-%m-%d",
        "date +%d",
        "grep -E '[0-9]+' log.txt",
        "grep -e -P log.txt",
        "cp -R src dest",
        "head -n 5 file.txt",
        "head -5 file.txt",
        "zip -r archive.zip mydir",
        "top -pid 812 -l 1",
        "top -l 1 -o cpu",
        "ps -Ao pid,%cpu,comm -r",
        "netstat -an -p tcp",
        "netstat -rn",
        "zip archive.zip a.txt b.txt",
        "ls --color=auto",
        "xargs -r echo",
        "base64 -w 0 file",
        "timeout 5 ls",
        "readlink -f link",
        "sort -h sizes.txt",
        "echo 'du --max-depth=1'",
    ]

    @Test(arguments: failing) func flagsGNUOnlyUsage(_ c: LintCase) {
        let found = errors(c.command)
        #expect(!found.isEmpty, "\(c.command)")
        if let fix = c.fixContains {
            #expect(found.contains(where: { $0.fixHint?.contains(fix) == true }), "\(found)")
        }
    }

    @Test(arguments: passing) func acceptsBSDUsage(_ command: String) {
        #expect(errors(command).isEmpty, "\(command): \(errors(command))")
    }
}

@Suite("Placeholder detection")
struct PlaceholderTests {
    @Test(arguments: [
        "cat <file>",
        "cp /path/to/source .",
        "curl -H 'Authorization: Bearer YOUR_API_KEY' https://api.dev",
        "ping example.com",
        "git clone git@github.com:your-username/repo.git",
    ])
    func warnsOnPlaceholders(_ command: String) {
        let issues = staticLinter.staticIssues(command)
        #expect(issues.contains(where: { $0.severity == .warning && $0.message.contains("placeholder") }), "\(issues)")
    }

    @Test(arguments: ["ls -la", "cat notes.txt > out.txt", "git push origin main"])
    func quietOnRealCommands(_ command: String) {
        #expect(staticLinter.staticIssues(command).isEmpty)
    }
}

@Suite("Command existence")
struct ExistenceTests {
    let linter = CommandLinter(searchPath: ["/bin", "/usr/bin"], checksSyntax: false)

    @Test func missingCommandIsAnErrorWithBrewHint() {
        let issues = linter.staticIssues("rg TODO src")
        #expect(issues.contains(ValidationIssue(severity: .error, message: "rg is not installed",
                                                fixHint: "not installed; try brew install ripgrep")))
    }

    @Test func linuxOnlyCommandGetsMacHint() {
        let issues = linter.staticIssues("apt-get install jq")
        #expect(issues.first?.fixHint?.contains("brew") == true)
    }

    @Test func builtinsKeywordsAndFunctionsAreSkipped() {
        let issues = linter.staticIssues("if true; then cd /tmp; fi; greet() { echo hi; }; greet; export A=1")
        #expect(issues.isEmpty, "\(issues)")
    }

    @Test func checksCommandsBehindWrappers() {
        let issues = linter.staticIssues("sudo nosuchtool-xyz --flag")
        #expect(issues.contains(where: { $0.message == "nosuchtool-xyz is not installed" }))
    }

    @Test func checksSubstitutionsAndPipelines() {
        let issues = linter.staticIssues("ls | nosuchtool-abc && echo $(nosuchtool-def)")
        let names = issues.map(\.message)
        #expect(names.contains("nosuchtool-abc is not installed"))
        #expect(names.contains("nosuchtool-def is not installed"))
    }

    @Test func installedCommandsPass() {
        #expect(linter.staticIssues("ls -la | grep x | wc -l").isEmpty)
    }
}

@Suite("Full validation")
struct ValidationTests {
    @Test func syntaxErrorComesFromZsh() async {
        let issues = await CommandLinter().validate("if true; then echo hi")
        #expect(issues.first?.severity == .error)
        #expect(issues.first?.message.hasPrefix("zsh can't parse this") == true, "\(issues)")
    }

    @Test func unmatchedQuoteIsASyntaxError() async {
        let issues = await CommandLinter().validate("echo \"hi")
        #expect(issues.contains(where: { $0.message.contains("unmatched") }), "\(issues)")
    }

    @Test func commandIsNotExecutedDuringTheCheck() async {
        let marker = "/tmp/windfall-lint-marker-\(UInt32.random(in: 0...UInt32.max))"
        _ = await CommandLinter().validate("touch \(marker)")
        #expect(!FileManagerProbe.exists(marker))
    }

    @Test func validCommandHasNoIssues() async {
        let issues = await CommandLinter().validate("ls -la | wc -l")
        #expect(issues.isEmpty, "\(issues)")
    }

    @Test func errorsComeBeforeWarnings() async {
        let issues = await CommandLinter(checksSyntax: false).validate("du --max-depth=1 /path/to/dir")
        #expect(issues.map(\.severity) == [.error, .warning], "\(issues)")
    }

    /// zsh -n cannot be given a NUL: Process raised an uncaught exception
    /// and windfall crashed before the panel showed.
    @Test func aNulIsAnErrorNotACrash() async {
        let issues = await CommandLinter().validate("echo 'a\u{0}b'")
        #expect(issues.contains { $0.severity == .error && $0.message.contains("U+0000") }, "\(issues)")
        #expect(!issues.contains { $0.message.hasPrefix("zsh can't parse this") }, "\(issues)")
        #expect(ZshSyntaxChecker.isCheckable("echo hi"))
        #expect(!ZshSyntaxChecker.isCheckable("echo a\u{0}b"))
    }

    @Test func emptyCommandIsAnError() async {
        let issues = await CommandLinter().validate("   ")
        #expect(issues.first?.severity == .error)
    }
}

import Foundation

enum FileManagerProbe {
    static func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }
}

/// xcrun finds tools such as simctl in the developer folder, not on PATH.
@Suite("Tools run by xcrun")
struct XcrunLookupTests {
    @Test func developerFoldersComeFirstFromDeveloperDir() {
        let path = DeveloperTools.searchPath(environment: ["DEVELOPER_DIR": "/tmp/dev"])
        #expect(path.prefix(2) == ["/tmp/dev/usr/bin", "/tmp/dev/Toolchains/XcodeDefault.xctoolchain/usr/bin"])
        #expect(path.contains("/Library/Developer/CommandLineTools/usr/bin"))
    }

    @Test func missingXcrunToolIsStillAnError() {
        let linter = CommandLinter(searchPath: ["/usr/bin"], checksSyntax: false)
        let issues = linter.staticIssues("xcrun no-such-tool-xyz list")
        #expect(issues.contains { $0.message == "no-such-tool-xyz is not installed" })
    }

    @Test(.enabled(if: DeveloperTools.searchPath().contains { FileManager.default.isExecutableFile(atPath: $0 + "/simctl") },
                   "no simctl in a developer folder"))
    func simctlIsFoundThroughXcrun() {
        let linter = CommandLinter(searchPath: ["/usr/bin"], checksSyntax: false)
        #expect(!linter.staticIssues("xcrun simctl delete unavailable").contains { $0.message.contains("not installed") })
        // Without xcrun, simctl is looked up on PATH as before.
        #expect(linter.staticIssues("simctl list").contains { $0.message == "simctl is not installed" })
    }
}
