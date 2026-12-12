import Testing
import WindfallRisk
@testable import WindfallCLI

/// `wf ?` may offer to run a command again only when it is on the read-only
/// allowlist, written as one simple command, and rated safe.
@Suite struct RerunAllowlistTests {
    static let allowed = [
        "ls", "ls -la", "ls -la ~/Downloads", "ls *.log", "pwd", "df -h", "du -sh *", "ps aux", "lsof -i :3000",
        "git status", "git status -sb", "git log --oneline -5", "git diff", "git diff --stat HEAD~1", "git show HEAD",
        "git branch", "git branch -a", "git branch -vv", "git tag", "git tag -l 'v1*'", "git remote -v",
        "git stash list", "cat notes.txt", "head -20 app.log", "tail -n 50 app.log", "wc -l *.swift",
        "find . -name '*.tmp'", "grep -rn TODO Sources", "brew list", "brew outdated",
        "diskutil list", "launchctl list", "defaults read com.apple.dock", "uptime", "whoami", "sw_vers",
    ]

    static let refused = [
        // Not read-only, or not on the list.
        "rm -rf build", "mv a b", "git commit -m x", "git push", "git checkout main", "git branch new-feature",
        "git branch -D old", "git tag v1.0", "git tag -a v1 -m x", "git remote add origin x", "git stash",
        "git stash pop", "git reset --hard", "brew install jq", "npm install", "make", "python3 app.py",
        "defaults write com.apple.dock autohide -bool true", "diskutil eraseDisk JHFS+ x disk2",
        "find . -name '*.tmp' -delete", "find . -exec rm {} ;", "git diff --output=patch.txt", "kill 123",
        // Shell syntax beyond one simple command.
        "ls | head", "ls > files.txt", "ls; rm x", "ls && rm x", "cat $(echo x)", "cat `x`", "echo $HOME",
        "ls\nrm x", "cat 'unclosed", "ls &", "(ls)",
        // Empty.
        "", "   ",
    ]

    @Test(arguments: allowed)
    func allows(_ command: String) {
        #expect(RerunAllowlist.allows(command, classifier: RiskClassifier()), "\(command)")
    }

    @Test(arguments: refused)
    func refuses(_ command: String) {
        #expect(!RerunAllowlist.allows(command, classifier: RiskClassifier()), "\(command)")
    }

    @Test func theClassifierHasTheLastWord() {
        // On the list, but the classifier does not rate npm safe, so it is refused.
        #expect(RiskClassifier().assess("npm ls").level != .safe)
        #expect(!RerunAllowlist.allows("npm ls", classifier: RiskClassifier()))
    }

    @Test func wordsRemoveQuotes() {
        #expect(RerunAllowlist.words("grep -n 'two words' \"x y\" z") == ["grep", "-n", "two words", "x y", "z"])
        #expect(RerunAllowlist.words("cat 'open") == nil)
    }
}
