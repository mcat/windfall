import Foundation
import Testing
import WindfallKit
@testable import WindfallRisk

/// The advisor reads the linter's messages, so these run the real linter.
@Suite("Retry advisor")
struct LintRetryAdvisorTests {
    let advisor = LintRetryAdvisor()
    /// No syntax subprocess; the PATH lookup searches only an empty folder, so every bare name is missing.
    let linter = CommandLinter(searchPath: ["/var/empty"], checksSyntax: false)

    func warnings(_ command: String) async -> [ValidationIssue] {
        await linter.validate(command).filter { $0.severity == .warning }
    }

    @Test func leftoverPlaceholderIsRetryable() async {
        let issues = await warnings("cat <file>")
        #expect(issues.count == 1)
        #expect(issues.allSatisfy { advisor.isRetryableWarning($0, request: "show the readme") })
    }

    @Test func placeholderFromTheRequestIsNot() async {
        let issues = await warnings("dig +short api.example.com")
        #expect(issues.count == 1)
        #expect(!advisor.isRetryableWarning(issues[0], request: "check if api.example.com resolves"))
        #expect(advisor.isRetryableWarning(issues[0], request: "check if my server resolves"))
    }

    @Test func casingOfTheRequestDoesNotMatter() async {
        let issues = await warnings("curl -LO https://example.com/data.csv")
        #expect(!advisor.isRetryableWarning(issues[0], request: "download https://EXAMPLE.com/data.csv"))
    }

    @Test func missingRelativePathIsRetryable() async {
        let issues = await warnings("./no-such-folder/setup.sh")
        #expect(issues.count == 1)
        #expect(advisor.isRetryableWarning(issues[0], request: "run the setup script"))
    }

    @Test func missingAbsolutePathIsNot() async {
        let issues = await warnings("/opt/no-such-tool/bin/run")
        #expect(issues.count == 1)
        #expect(!advisor.isRetryableWarning(issues[0], request: "run it"))
    }

    @Test func errorsAreNeverRetryableWarnings() async {
        let issues = await linter.validate("du --max-depth=1 .")
        #expect(issues.contains { $0.severity == .error })
        #expect(!issues.contains { advisor.isRetryableWarning($0, request: "sizes") })
    }

    @Test func unknownCommandGetsAGeneralHint() async {
        let issues = await linter.validate("find . -exec dir {} +")
        let missing = issues.first { $0.message == "dir is not installed" }
        #expect(missing?.fixHint == nil)
        let fixed = missing.map(advisor.remediated)
        #expect(fixed?.fixHint == "dir is not installed or not a command; use a tool that ships with macOS instead")
        #expect(fixed?.message == missing?.message)
        #expect(fixed?.severity == .error)
    }

    @Test func knownHintsAreKept() async {
        let issues = await linter.validate("tree src")
        let missing = issues.first { $0.message == "tree is not installed" }
        #expect(missing?.fixHint == "not installed; try brew install tree")
        #expect(missing.map(advisor.remediated) == missing)
    }

    @Test func otherIssuesAreUnchanged() {
        let issues = [
            ValidationIssue(severity: .error, message: "du on macOS has no --max-depth option", fixHint: nil),
            ValidationIssue(severity: .warning, message: "x is not installed", fixHint: nil),
            ValidationIssue(severity: .error, message: " is not installed", fixHint: nil),
        ]
        #expect(issues.map(advisor.remediated) == issues)
    }
}
