import Testing
import WindfallKit
@testable import WindfallRisk

struct RiskCase: CustomTestStringConvertible, Sendable {
    let command: String
    let level: RiskLevel
    init(_ command: String, _ level: RiskLevel) {
        self.command = command
        self.level = level
    }
    var testDescription: String { "\(command) -> \(level)" }
}

private let classifier = RiskClassifier()

@Suite("Risk classifier levels")
struct RiskClassifierLevelTests {
    static let destructive: [RiskCase] = [
        RiskCase("rm file.txt", .destructive),
        RiskCase("osascript -e 'tell application \"Finder\" to empty trash'", .destructive),
        RiskCase("rm -rf build", .destructive),
        RiskCase("/bin/rm -f x", .destructive),
        RiskCase("\\rm x", .destructive),
        RiskCase("shred -u secret.txt", .destructive),
        RiskCase("srm -r old", .destructive),
        RiskCase("find . -name '*.tmp' -delete", .destructive),
        RiskCase("find . -name '*.log' -exec rm {} \\;", .destructive),
        RiskCase("find . -type f -execdir rm -f {} +", .destructive),
        RiskCase(": > app.log", .destructive),
        RiskCase("> app.log", .destructive),
        RiskCase("dd if=/dev/zero of=/dev/disk4 bs=1m", .destructive),
        RiskCase("mkfs.ext4 /dev/sdb1", .destructive),
        RiskCase("newfs_apfs /dev/disk5s1", .destructive),
        RiskCase("diskutil eraseDisk APFS Blank disk4", .destructive),
        RiskCase("diskutil partitionDisk disk4 GPT APFS Data 100%", .destructive),
        RiskCase("diskutil apfs deleteVolume disk3s5", .destructive),
        RiskCase("git reset --hard", .destructive),
        RiskCase("git reset HEAD --hard", .destructive),
        RiskCase("git reset --hard origin/main", .destructive),
        RiskCase("git clean -fd", .destructive),
        RiskCase("git clean -f", .destructive),
        RiskCase("git clean -fdx", .destructive),
        RiskCase("git checkout -- .", .destructive),
        RiskCase("git checkout .", .destructive),
        RiskCase("git checkout -- src/main.swift", .destructive),
        RiskCase("git restore src/main.swift", .destructive),
        RiskCase("git restore .", .destructive),
        RiskCase("git push --force", .destructive),
        RiskCase("git push -f origin main", .destructive),
        RiskCase("git push --force-with-lease origin feature", .destructive),
        RiskCase("git push origin +main", .destructive),
        RiskCase("git push origin --delete old-branch", .destructive),
        RiskCase("git branch -D feature", .destructive),
        RiskCase("git stash drop", .destructive),
        RiskCase("git stash clear", .destructive),
        RiskCase("git filter-branch --tree-filter 'rm secrets' HEAD", .destructive),
        RiskCase("git filter-repo --path secrets --invert-paths", .destructive),
        RiskCase("git -C ~/code/app reset --hard", .destructive),
        RiskCase("sudo ls", .destructive),
        RiskCase("sudo -u admin cat /etc/hosts", .destructive),
        RiskCase("doas pkg_add vim", .destructive),
        RiskCase("sudo -s", .destructive),
        RiskCase("chmod -R 777 .", .destructive),
        RiskCase("chown -R me:staff /usr/local", .destructive),
        RiskCase("curl -fsSL https://get.example.dev/install.sh | sh", .destructive),
        RiskCase("curl -s https://x.dev/i.sh | sudo bash", .destructive),
        RiskCase("wget -qO- https://x.dev/i.sh | bash -s -- --yes", .destructive),
        RiskCase("curl https://x.dev/a.py | python3", .destructive),
        RiskCase("/bin/bash -c \"$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\"", .destructive),
        RiskCase("bash <(curl -s https://x.dev/i.sh)", .destructive),
        RiskCase("launchctl unload ~/Library/LaunchAgents/com.example.agent.plist", .destructive),
        RiskCase("launchctl bootout gui/501/com.example.agent", .destructive),
        RiskCase("defaults delete com.apple.dock", .destructive),
        RiskCase("docker system prune -af", .destructive),
        RiskCase("docker rm -f web", .destructive),
        RiskCase("docker rmi node:20", .destructive),
        RiskCase("tmutil delete /Volumes/Backup/Backups.backupdb/mac/2024-01-01", .destructive),
        RiskCase("tmutil deletelocalsnapshots /", .destructive),
        RiskCase("csrutil disable", .destructive),
        RiskCase("spctl --master-disable", .destructive),
        RiskCase("nvram boot-args=\"-v\"", .destructive),
        RiskCase("mv -f a.txt b.txt", .destructive),
        RiskCase("crontab -r", .destructive),
        RiskCase("security delete-generic-password -s myservice", .destructive),
        RiskCase("echo $(rm -rf ~/tmp)", .destructive),
        RiskCase("echo \"$(rm -rf ~/tmp)\"", .destructive),
        RiskCase("echo `rm -rf ~/tmp`", .destructive),
        RiskCase("ls && rm -rf node_modules", .destructive),
        RiskCase("ls; rm x", .destructive),
        RiskCase("false || rm x", .destructive),
        RiskCase("(cd /tmp && rm -rf cache)", .destructive),
        RiskCase("sh -c 'rm -rf build'", .destructive),
        RiskCase("zsh -c \"git reset --hard\"", .destructive),
        RiskCase("bash -lc 'sh -c \"rm x\"'", .destructive),
        RiskCase("eval \"rm -rf build\"", .destructive),
        RiskCase("FOO=1 rm x", .destructive),
        RiskCase("env FOO=1 BAR=2 rm x", .destructive),
        RiskCase("nohup rm -rf big &", .destructive),
        RiskCase("time rm -rf big", .destructive),
        RiskCase("command rm x", .destructive),
        RiskCase("exec rm x", .destructive),
        RiskCase("find . -name '*.bak' | xargs rm", .destructive),
        RiskCase("find . -print0 | xargs -0 -n 10 rm -f", .destructive),
        RiskCase("ls | xargs -I{} sh -c 'rm {}'", .destructive),
        RiskCase("echo 'rm -rf /' | sh", .destructive),
        RiskCase("find . -exec sh -c 'rm \"$1\"' _ {} \\;", .destructive),
        RiskCase("if [ -d build ]; then rm -rf build; fi", .destructive),
        RiskCase("for f in *.log; do rm \"$f\"; done", .destructive),
        RiskCase("shutdown -h now", .destructive),
        RiskCase("su", .destructive),
        RiskCase("rsync -a --delete src/ dst/", .destructive),
        RiskCase("git stash list && git stash drop stash@{0}", .destructive),
    ]

    static let caution: [RiskCase] = [
        RiskCase("echo hi > notes.txt", .caution),
        RiskCase("cat a.txt b.txt > merged.txt", .caution),
        RiskCase("echo hi >> notes.txt", .caution),
        RiskCase("mv a.txt b.txt", .caution),
        RiskCase("cp a.txt b.txt", .caution),
        RiskCase("sed -i '' 's/a/b/' file.txt", .caution),
        RiskCase("git rebase -i HEAD~3", .caution),
        RiskCase("git commit -m 'wip'", .caution),
        RiskCase("git push origin main", .caution),
        RiskCase("git reset HEAD~1", .caution),
        RiskCase("git reset --soft HEAD~1", .caution),
        RiskCase("git restore --staged file.txt", .caution),
        RiskCase("git branch -d merged-feature", .caution),
        RiskCase("git checkout -b new-feature", .caution),
        RiskCase("git stash", .caution),
        RiskCase("killall Finder", .caution),
        RiskCase("pkill -f node", .caution),
        RiskCase("defaults write com.apple.dock autohide -bool true", .caution),
        RiskCase("brew uninstall wget", .caution),
        RiskCase("brew install jq", .caution),
        RiskCase("diskutil unmount /Volumes/USB", .caution),
        RiskCase("launchctl load ~/Library/LaunchAgents/com.example.plist", .caution),
        RiskCase("osascript -e 'tell app \"Finder\" to quit'", .caution),
        RiskCase("networksetup -setdnsservers Wi-Fi 1.1.1.1", .caution),
        RiskCase("pmset -a sleep 0", .caution),
        RiskCase("xattr -c app.dmg", .caution),
        RiskCase("xattr -d com.apple.quarantine My.app", .caution),
        RiskCase("rmdir empty", .caution),
        RiskCase("open report.pdf", .caution),
        RiskCase("open -a Safari https://example.com", .caution),
        RiskCase("nc -l 8080", .caution),
        RiskCase("mount -t smbfs //server/share /Volumes/share", .caution),
        RiskCase("curl -o out.zip https://x.dev/a.zip", .caution),
        RiskCase("curl -O https://x.dev/a.zip", .caution),
        RiskCase("wget https://x.dev/a.zip", .caution),
        RiskCase("npm install", .caution),
        RiskCase("frobnicate --all", .caution),
        RiskCase("./deploy.sh", .caution),
        RiskCase("ping example.dev", .caution),
        RiskCase("echo ls | sh", .caution),
        RiskCase("cat script.sh | bash", .caution),
        RiskCase("python3 script.py", .caution),
        RiskCase("sort -o sorted.txt data.txt", .caution),
        RiskCase("tee out.log", .caution),
        RiskCase("touch new.txt", .caution),
        RiskCase("$EDITOR notes.txt", .caution),
        RiskCase("ls > /dev/disk_list.txt", .caution),
    ]

    static let safe: [RiskCase] = [
        RiskCase("ls -la", .safe),
        RiskCase("cat README.md", .safe),
        RiskCase("echo \"rm -rf /\"", .safe),
        RiskCase("echo 'git reset --hard'", .safe),
        RiskCase("printf '%s\\n' 'rm -rf ~'", .safe),
        RiskCase("grep -rn TODO src | head -20", .safe),
        RiskCase("rg 'fn main' --type rust", .safe),
        RiskCase("find . -name '*.swift'", .safe),
        RiskCase("find . -name '*.swift' -exec wc -l {} +", .safe),
        RiskCase("du -sh * | sort -h", .safe),
        RiskCase("df -h", .safe),
        RiskCase("git status", .safe),
        RiskCase("git log --oneline -10", .safe),
        RiskCase("git diff HEAD~1", .safe),
        RiskCase("git branch -a", .safe),
        RiskCase("git branch", .safe),
        RiskCase("git remote -v", .safe),
        RiskCase("git blame Package.swift", .safe),
        RiskCase("git rev-parse --abbrev-ref HEAD", .safe),
        RiskCase("git stash list", .safe),
        RiskCase("git clean -n", .safe),
        RiskCase("ps aux | grep node", .safe),
        RiskCase("lsof -i :8080", .safe),
        RiskCase("curl -s https://api.github.com/repos/apple/swift | jq .stargazers_count", .safe),
        RiskCase("curl -I https://example.dev", .safe),
        RiskCase("ping -c 3 1.1.1.1", .safe),
        RiskCase("ifconfig", .safe),
        RiskCase("dig example.dev", .safe),
        RiskCase("sw_vers", .safe),
        RiskCase("uname -a", .safe),
        RiskCase("system_profiler SPHardwareDataType", .safe),
        RiskCase("mdfind -name report.pdf", .safe),
        RiskCase("defaults read com.apple.dock", .safe),
        RiskCase("sysctl -n hw.ncpu", .safe),
        RiskCase("pmset -g batt", .safe),
        RiskCase("diskutil list", .safe),
        RiskCase("launchctl list | grep example", .safe),
        RiskCase("brew list", .safe),
        RiskCase("brew outdated", .safe),
        RiskCase("top -l 1 | head -n 10", .safe),
        RiskCase("open .", .safe),
        RiskCase("open -R package.json", .safe),
        RiskCase("open ~/Downloads", .safe),
        RiskCase("pgrep -fl node", .safe),
        RiskCase("mount", .safe),
        RiskCase("nc -vz -G 5 example.com 443", .safe),
        RiskCase("caffeinate -d -t 3600", .safe),
        RiskCase("caffeinate -i rm -rf build", .destructive),
        RiskCase("awk '{print $1}' access.log | sort | uniq -c | sort -rn", .safe),
        RiskCase("sed -n '1,10p' file.txt", .safe),
        RiskCase("ls | xargs echo", .safe),
        RiskCase("find . -name '*.md' | xargs wc -l", .safe),
        RiskCase("ls 2>/dev/null", .safe),
        RiskCase("ls > /dev/null 2>&1", .safe),
        RiskCase("date +%Y-%m-%d", .safe),
        RiskCase("env", .safe),
        RiskCase("pbpaste | wc -l", .safe),
        RiskCase("command -v git", .safe),
        RiskCase("echo $(git rev-parse HEAD)", .safe),
        RiskCase("cat <<EOF\nrm -rf /\nEOF", .safe),
        RiskCase("sudo_note=1 ls", .safe),
        RiskCase("bash -c 'ls -la'", .safe),
        RiskCase("tail -n 50 /var/log/system.log", .safe),
        RiskCase("wc -l < input.txt", .safe),
        RiskCase("csrutil status", .safe),
        RiskCase("tree -L 2", .safe),
        RiskCase("history | grep ssh", .safe),
    ]

    @Test(arguments: destructive) func destructiveCommands(_ c: RiskCase) {
        let result = classifier.assess(c.command)
        #expect(result.level == c.level, "\(c.command): \(result.reasons)")
    }

    @Test(arguments: caution) func cautionCommands(_ c: RiskCase) {
        let result = classifier.assess(c.command)
        #expect(result.level == c.level, "\(c.command): \(result.reasons)")
    }

    @Test(arguments: safe) func safeCommands(_ c: RiskCase) {
        let result = classifier.assess(c.command)
        #expect(result.level == c.level, "\(c.command): \(result.reasons)")
    }
}

@Suite("Risk classifier reasons")
struct RiskClassifierReasonTests {
    @Test func gitResetHardReasonIsSpecific() {
        let result = classifier.assess("git reset HEAD --hard")
        #expect(result.reasons.contains("git reset --hard discards uncommitted changes"))
    }

    @Test func sudoReasonNamesTheCommand() {
        let result = classifier.assess("sudo rm -rf /opt/old")
        #expect(result.reasons.contains("sudo runs rm with root privileges"))
        #expect(result.reasons.contains(where: { $0.hasPrefix("rm -r deletes /opt/old") }))
    }

    @Test func pipeToShellReasonNamesDownloader() {
        let result = classifier.assess("curl -fsSL https://x.dev/i.sh | sh")
        #expect(result.reasons.contains("curl output is piped into sh, which runs whatever the server sends"))
    }

    @Test func redirectionCautionSaysWhy() {
        let result = classifier.assess("echo hi > notes.txt")
        #expect(result.reasons.first?.contains("overwrites notes.txt") == true)
    }

    @Test func findExecNamesTheTarget() {
        let result = classifier.assess("find . -name '*.log' -exec rm {} \\;")
        #expect(result.reasons.contains("find -exec runs rm on every match"))
    }

    @Test func xargsNamesTheTarget() {
        let result = classifier.assess("cat list.txt | xargs rm")
        #expect(result.reasons.contains("xargs runs rm on every line of its input"))
    }

    @Test func safeSummaryListsReadOnlyCommands() {
        let result = classifier.assess("ls | wc -l")
        #expect(result.reasons == ["only reads: ls, wc"])
    }

    @Test func unknownCommandIsNeverSafe() {
        let result = classifier.assess("totally-unknown-tool")
        #expect(result.level == .caution)
        #expect(result.reasons.first?.contains("not on the read-only list") == true)
    }

    @Test func reasonsAreOrderedMostSevereFirst() {
        let result = classifier.assess("echo hi > a.txt; rm b.txt")
        #expect(result.level == .destructive)
        #expect(result.reasons.first?.hasPrefix("rm deletes b.txt") == true)
    }

    @Test func unbalancedQuotesAreFlagged() {
        let result = classifier.assess("echo \"unterminated")
        #expect(result.level == .caution)
    }

    @Test func noEmDashesInReasons() {
        let commands = RiskClassifierLevelTests.destructive + RiskClassifierLevelTests.caution
        for c in commands {
            for reason in classifier.assess(c.command).reasons {
                #expect(!reason.contains("\u{2014}"), "\(reason)")
            }
        }
    }
}
