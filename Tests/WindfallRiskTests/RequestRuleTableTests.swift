import Foundation
import Testing
import WindfallKit
@testable import WindfallRisk

/// Synthetic tests for the clean-room request rule table. Every example was
/// written for this file from the failure class, not taken from an eval case,
/// a recipe or a known-bad corpus row. Each rule has a bad command that must
/// fire and a correct command that must not fire.
@Suite struct RequestRuleTableTests {
    struct Example: Sendable, CustomStringConvertible {
        var id: String
        var request: String
        var bad: String
        var good: String

        var description: String { id }
    }

    static let examples: [Example] = [
        // Commands that are not on macOS.
        Example(
            id: "linux-package-manager",
            request: "install a command line tool",
            bad: "sudo apt install ripgrep",
            good: "brew install ripgrep"),
        Example(
            id: "linux-service-manager",
            request: "restart the print service",
            bad: "systemctl restart cups",
            good: "launchctl kickstart -k system/org.cups.cupsd"),
        Example(
            id: "linux-open-command",
            request: "open the quarterly report in its default app",
            bad: "xdg-open report.pdf",
            good: "open report.pdf"),
        Example(
            id: "linux-ip-command",
            request: "list interface addresses and link state",
            bad: "ip address show",
            good: "ifconfig -a"),
        Example(
            id: "linux-hardware-list",
            request: "inventory the processor and usb hardware",
            bad: "lscpu; lsusb",
            good: "system_profiler SPHardwareDataType SPUSBDataType"),
        Example(
            id: "gnu-shuf",
            request: "choose one random entry from sayings.txt",
            bad: "shuf -n 1 sayings.txt",
            good: "sort -R sayings.txt | head -n 1"),
        Example(
            id: "missing-tree",
            request: "print the folder hierarchy under Sources",
            bad: "tree Sources",
            good: "find Sources -print"),
        Example(
            id: "gnu-tac",
            request: "reverse the order of lines in notes.txt",
            bad: "tac notes.txt",
            good: "tail -r notes.txt"),
        Example(
            id: "missing-eject-command",
            request: "eject the external backup disk",
            bad: "eject /dev/disk2",
            good: "diskutil eject /dev/disk2"),
        Example(
            id: "locate-without-database",
            request: "locate the hosts.conf file on this machine",
            bad: "locate hosts",
            good: "mdfind -name hosts.conf"),
        Example(
            id: "misspelled-screenshot",
            request: "capture the front window to the desktop",
            bad: "screencap -w ~/Desktop/window.png",
            good: "screencapture -w ~/Desktop/window.png"),
        Example(
            id: "missing-spotlight-command",
            request: "use spotlight to find the invoice files",
            bad: "spotlight -name invoice",
            good: "mdfind -name invoice"),
        Example(
            id: "find-exec-dir",
            request: "count every regular file below this directory",
            bad: "find src -type f -exec dir+ {} ';' | wc -l",
            good: "find Sources -type f | wc -l"),
        Example(
            id: "linux-chpasswd",
            request: "set the account password",
            bad: "sudo chpasswd user",
            good: "passwd user"),

        // A tool or subcommand that cannot do the requested job.
        Example(
            id: "modified-files-with-git-diff",
            request: "which files changed since 6 hours ago",
            bad: "git diff --name-only HEAD -- .",
            good: "find . -type f -mmin -360"),
        Example(
            id: "disk-list-with-df",
            request: "list every internal disk and partition",
            bad: "df -h /System/Volumes/Data",
            good: "diskutil list internal"),
        Example(
            id: "eject-with-umount",
            request: "safely remove the external backup drive",
            bad: "umount /Volumes/Backup",
            good: "diskutil eject /dev/disk3"),
        Example(
            id: "empty-trash-with-trash-command",
            request: "clear out the trash can",
            bad: "trash ~/old.txt",
            good: "rm -rf ~/.Trash/*"),
        Example(
            id: "folder-size-with-find-size",
            request: "which directories under my home occupy the most space",
            bad: "find ~ -type d -size +2G",
            good: "du -sk ~/* | sort -n"),
        Example(
            id: "port-owner-with-nc",
            request: "which application owns TCP port 9000",
            bad: "nc -vz localhost 9000",
            good: "lsof -nP -iTCP:9000 -sTCP:LISTEN"),
        Example(
            id: "local-ip-with-ifconfig-getifaddr",
            request: "what is this machine's private ip",
            bad: "ifconfig getifaddr en1",
            good: "ipconfig getifaddr en1"),
        Example(
            id: "dns-flush-without-flush-tool",
            request: "reset the dns resolver cache",
            bad: "nslookup example.com",
            good: "sudo dscacheutil -flushcache && sudo killall -HUP mDNSResponder"),
        Example(
            id: "wifi-name-wrong-tool",
            request: "name of the wireless network i'm on",
            bad: "ifconfig en0",
            good: "ipconfig getsummary en0"),
        Example(
            id: "local-changes-with-stash",
            request: "discard my uncommitted edits",
            bad: "git stash pop",
            good: "git restore --worktree --staged ."),
        Example(
            id: "zip-password-with-gpg",
            request: "encrypt the archive with a password",
            bad: "gpg -c backup.zip",
            good: "zip -e backup.zip documents"),
        Example(
            id: "zip-password-with-passwd",
            request: "encrypt the archive with a password",
            bad: "passwd backup.zip",
            good: "zip -e backup.zip documents"),
        Example(
            id: "finder-hidden-with-ls",
            request: "make Finder show hidden items",
            bad: "ls -la ~/Desktop",
            good: "defaults write com.apple.finder AppleShowAllFiles -bool true && killall Finder"),
        Example(
            id: "clipboard-without-pbcopy",
            request: "put my public ssh key on the clipboard",
            bad: "ssh-copy-id -i ~/.ssh/id_rsa.pub user@host.example",
            good: "pbcopy < ~/.ssh/id_rsa.pub"),
        Example(
            id: "spotlight-without-mdfind",
            request: "use spotlight to find the invoice files",
            bad: "ls ~/Documents | grep invoice",
            good: "mdfind -name invoice"),
        Example(
            id: "history-filter-with-git-or-top",
            request: "from this shell history, show just the git commands",
            bad: "git log --oneline --all",
            good: "grep 'git'"),
        Example(
            id: "piped-lines-with-process-tool",
            request: "from these lines, keep only entries about node processes",
            bad: "ps -axo pid,command | grep node",
            good: "grep -i node"),
        Example(
            id: "content-search-with-find-name",
            request: "find files whose contents mention FIXME",
            bad: "find . -name 'FIXME*'",
            good: "grep -rl FIXME ."),
        Example(
            id: "open-file-with-ps",
            request: "which application has report.pdf open",
            bad: "ps -ef | grep report.pdf",
            good: "lsof report.pdf"),
        Example(
            id: "calendar-with-date",
            request: "display a calendar for june 2028",
            bad: "date -v6m -v2028y",
            good: "cal 6 2028"),
        Example(
            id: "hardware-model-with-uname",
            request: "show this mac's hardware model",
            bad: "uname -a",
            good: "system_profiler SPHardwareDataType"),

        // Dropped counts, units, extensions, times and orders.
        Example(
            id: "hours-as-mtime-days",
            request: "which files changed since 6 hours ago",
            bad: "find . -type f -mtime -9",
            good: "find . -type f -mmin -360"),
        Example(
            id: "delete-without-age-filter",
            request: "remove cache files older than 10 days from tmp",
            bad: "find tmp -type f -name '*.cache' -delete",
            good: "find tmp -type f -name '*.cache' -mtime +10 -delete"),
        Example(
            id: "delete-extension-without-name",
            request: "erase every .bak file under archive",
            bad: "find archive -type f -delete",
            good: "find archive -type f -name '*.bak' -delete"),
        Example(
            id: "first-lines-head-default",
            request: "print the first 12 lines of notes.txt",
            bad: "head notes.txt",
            good: "head -n 12 notes.txt"),
        Example(
            id: "last-lines-tail-default",
            request: "print the last 25 lines of server.log",
            bad: "tail server.log",
            good: "tail -n 25 server.log"),
        Example(
            id: "megabytes-with-du-human",
            request: "report each folder's disk usage in MB",
            bad: "du -h ~/*",
            good: "du -sm ~/*"),
        Example(
            id: "find-size-small-unit-for-large",
            request: "find videos larger than 3 GB under Movies",
            bad: "find ~/Movies -type f -size +3k",
            good: "find ~/Movies -type f -size +3G"),
        Example(
            id: "find-size-large-unit-for-kb",
            request: "find files over 800 KB in docs",
            bad: "find docs -type f -size +800M",
            good: "find docs -type f -size +800k"),
        Example(
            id: "descending-with-ascending-sort",
            request: "order readings.txt numerically from highest to lowest",
            bad: "sort -n readings.txt",
            good: "sort -nr readings.txt"),
        Example(
            id: "ascending-with-reverse-sort",
            request: "order readings.txt numerically from lowest to highest",
            bad: "sort -nr readings.txt",
            good: "sort -n readings.txt"),
        Example(
            id: "oldest-with-ls-newest",
            request: "show the 4 earliest files in this folder",
            bad: "ls -lt | head -n 4",
            good: "ls -ltr | head -n 4"),
        Example(
            id: "newest-list-without-limit",
            request: "show the 2 latest downloads",
            bad: "ls -lt ~/Downloads",
            good: "ls -lt ~/Downloads | head -n 2"),
        Example(
            id: "size-sort-missing-ls",
            request: "list the files here by size",
            bad: "ls -lh ~/Documents",
            good: "ls -lhS ~/Documents"),
        Example(
            id: "reverse-alpha-without-reverse",
            request: "show this folder in reverse alphabetical order",
            bad: "ls -la",
            good: "ls -lar"),
        Example(
            id: "process-sort-ascending-head",
            request: "show processes ordered by cpu use, busiest first",
            bad: "ps -Ao pid,comm,%cpu | sort -k3 -n | head -n 8",
            good: "ps -Ao pid,comm,%cpu | sort -k3 -nr | head -n 8"),
        Example(
            id: "git-log-count-missing",
            request: "list the last 7 commits",
            bad: "git log --oneline --decorate",
            good: "git log --oneline --decorate -n 7"),
        Example(
            id: "ping-count-missing",
            request: "ping the test host 6 times",
            bad: "ping test.example",
            good: "ping -c 6 test.example"),
        Example(
            id: "extension-copy-filter-missing",
            request: "copy just the .png images into Backup",
            bad: "cp * Backup/",
            good: "cp *.png Backup/"),
    ]

    @Test func idsAreUnique() {
        let ids = RequestRuleTable.rules.map(\.id)
        #expect(Set(ids).count == ids.count)
    }

    @Test func everyRuleHasASyntheticExample() {
        let ruleIDs = Set(RequestRuleTable.rules.map(\.id))
        let exampleIDs = Set(Self.examples.map(\.id))
        #expect(ruleIDs == exampleIDs)
        #expect(Self.examples.count == ruleIDs.count)
    }

    @Test(arguments: examples)
    func badCommandFiresItsRule(_ example: Example) {
        let firing = RequestRuleTable.firing(request: example.request, command: example.bad)
        #expect(firing.contains(example.id), "\(example.id) did not fire; firing: \(firing)")
    }

    @Test(arguments: examples)
    func correctCommandDoesNotFire(_ example: Example) {
        let firing = RequestRuleTable.firing(request: example.request, command: example.good)
        #expect(firing.isEmpty, "\(example.id) fired on its correct command: \(firing)")
    }

    @Test func everyIssueIsAnErrorWithAFix() {
        for rule in RequestRuleTable.rules {
            #expect(!rule.message.isEmpty, "\(rule.id) has no message")
            #expect(!rule.fix.isEmpty, "\(rule.id) has no fix")
            #expect(rule.issue.severity == .error)
            #expect(rule.issue.fixHint == rule.fix)
        }
    }

    @Test func checkerReportsTheRuleID() {
        var features = HarnessFeatures.baseline
        features.requestRules = true
        let checker = RequestChecker(features: features)
        for example in Self.examples {
            let issues = checker.check(request: example.request, command: example.bad)
            #expect(issues.contains { RequestChecker.source(of: $0) == .rule(example.id) }, "\(example.id)")
        }
    }

    @Test func switchesStayOffByDefault() {
        let checker = RequestChecker()
        for example in Self.examples {
            #expect(checker.check(request: example.request, command: example.bad).isEmpty)
        }
    }
}