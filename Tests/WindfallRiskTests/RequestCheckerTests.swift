import Foundation
import Testing
import WindfallKit
@testable import WindfallRisk

/// The request checker of roadmap item 17: its switches, and a set of
/// correct commands it must leave alone. The pairs were written for these
/// tests from general macOS use, not taken from any eval case or corpus.
@Suite struct RequestCheckerTests {
    static func features(rules: Bool, slots: Bool) -> HarnessFeatures {
        var features = HarnessFeatures.baseline
        features.requestRules = rules
        features.slotCoverage = slots
        return features
    }

    /// Fires a rule (descending order wanted) and misses a slot (the count 5).
    static let request = "the 5 heaviest folders, highest to lowest"
    static let command = "du -sk */ | sort -n"

    @Test func bothOffReportsNothing() {
        #expect(RequestChecker().check(request: Self.request, command: Self.command).isEmpty)
        #expect(RequestChecker(features: .production).check(request: Self.request, command: Self.command).isEmpty)
    }

    @Test func eachSwitchRunsOnlyItsPart() {
        let rules = RequestChecker(features: Self.features(rules: true, slots: false)).check(request: Self.request, command: Self.command)
        let slots = RequestChecker(features: Self.features(rules: false, slots: true)).check(request: Self.request, command: Self.command)
        let both = RequestChecker(features: Self.features(rules: true, slots: true)).check(request: Self.request, command: Self.command)
        #expect(rules.map { RequestChecker.source(of: $0) } == [.rule("descending-with-ascending-sort")])
        #expect(slots.map { RequestChecker.source(of: $0) } == [.slot])
        #expect(both == rules + slots)
        #expect(both.allSatisfy { $0.severity == .error && $0.fixHint != nil })
    }

    @Test func otherIssuesHaveNoSource() {
        #expect(RequestChecker.source(of: ValidationIssue(severity: .error, message: "ls is not installed")) == nil)
    }

    static let correct: [(String, String)] = [
        ("show files bigger than 250MB in Downloads", "find ~/Downloads -type f -size +250M"),
        ("delete .DS_Store files everywhere under here", "find . -name .DS_Store -delete"),
        ("list log files older than 2 weeks", "find . -name '*.log' -mtime +14"),
        ("files edited in the last 3 hours", "find . -type f -mmin -180"),
        ("keep the mac awake for 45 minutes", "caffeinate -t 2700"),
        ("remind me in 10 minutes", "sleep 600 && say 'time is up'"),
        ("show the last 30 lines of install.log", "tail -n 30 install.log"),
        ("first 3 lines of every csv here", "head -n 3 *.csv"),
        ("the 5 biggest files in Movies", "find ~/Movies -type f -exec du -h {} + | sort -rh | head -n 5"),
        ("the 3 newest files in Downloads", "ls -t ~/Downloads | head -n 3"),
        ("the oldest file in Documents", "ls -tr ~/Documents | head -n 1"),
        ("which 5 processes use the most cpu", "ps -Ao pid,%cpu,comm -r | head -n 6"),
        ("top 3 memory hogs", "top -l 1 -o mem -n 3 -stats pid,command,mem"),
        ("commits from the past 2 days", "git log --since='2 days ago' --oneline"),
        ("last 15 commits on main", "git log -n 15 --oneline main"),
        ("ping apple.com 4 times", "ping -c 4 apple.com"),
        ("split movie.mp4 into 1GB parts", "split -b 1g movie.mp4 movie.mp4.part-"),
        ("make a 100MB test file", "mkfile 100m test.bin"),
        ("count the swift files in Sources", "find Sources -name '*.swift' | wc -l"),
        ("zip all the pdfs here", "zip pdfs.zip *.pdf"),
        ("convert every png to jpg", "for f in *.png; do sips -s format jpeg \"$f\" --out \"${f%.png}.jpg\"; done"),
        ("list folders by size, largest first", "du -sh */ | sort -rh"),
        ("sort lines of nums.txt in descending order", "sort -rn nums.txt"),
        ("list files newest first", "ls -lt"),
        ("show hidden files here", "ls -la"),
        ("search all python files for print, ignoring case", "grep -rni --include='*.py' print ."),
        ("find files containing the word invoice", "grep -rlw invoice ."),
        ("count words in story.txt", "wc -w story.txt"),
        ("number of lines in data.csv", "wc -l data.csv"),
        ("show lines in app.log without DEBUG", "grep -v DEBUG app.log"),
        ("follow the system log live", "/usr/bin/log stream"),
        ("copy the output of pwd to the clipboard", "pwd | pbcopy"),
        ("take a screenshot of a selected area", "screencapture -i area.png"),
        ("flush the dns cache", "sudo dscacheutil -flushcache; sudo killall -HUP mDNSResponder"),
        ("eject the external drive", "diskutil eject /Volumes/External"),
        ("what is using port 8000", "lsof -nP -i :8000"),
        ("is port 22 open on myserver.local", "nc -vz myserver.local 22"),
        ("show my public ip", "curl -s https://api.ipify.org"),
        ("rename branch dev to develop", "git branch -m dev develop"),
        ("stash changes including untracked", "git stash push -u"),
        ("undo the last commit but keep the changes staged", "git reset --soft HEAD~1"),
        ("discard local changes to config.yml", "git restore config.yml"),
        ("unstage everything", "git restore --staged ."),
        ("compress the logs folder into a tar.gz", "tar -czf logs.tar.gz logs"),
        ("unzip site.zip to a folder called site", "unzip site.zip -d site"),
        ("gzip big.csv but keep the original", "gzip -k big.csv"),
        ("make a password protected zip of docs", "zip -er docs.zip docs"),
        ("list disk partitions", "diskutil list"),
        ("show a 3 month calendar", "cal -3"),
        ("what mac model is this", "sysctl -n hw.model"),
        ("what macos version do i have", "sw_vers -productVersion"),
        ("which process has report.pdf open", "lsof report.pdf"),
        ("kill the process named Slack", "pkill -x Slack"),
        ("disk usage of this folder in megabytes", "du -sm ."),
        ("show human readable free space", "df -h"),
        ("find empty folders under src", "find src -type d -empty"),
        ("delete empty files in tmp", "find tmp -type f -empty -delete"),
        ("count the folders in this project", "find . -type d | wc -l"),
        ("compare a.txt and b.txt side by side", "diff -y a.txt b.txt"),
        ("show python files changed in the last day", "find . -name '*.py' -mtime -1"),
        ("list files sorted by size, smallest first", "ls -lSr"),
        ("list the 10 largest folders in home", "du -d 1 -h ~ 2>/dev/null | sort -rh | head -n 10"),
        ("what's taking the most space in Library", "du -sh ~/Library/* 2>/dev/null | sort -h | tail -n 10"),
        ("how big is node_modules in megabytes", "du -sm node_modules"),
        ("list processes sorted by memory", "ps aux -m"),
        ("lines 10 to 20 of a.txt", "sed -n '10,20p' a.txt"),
        ("files over 1.5 GB", "find . -type f -size +1536M"),
        ("show only the 2 largest files", "ls -S | head -n 2"),
        ("delete downloads older than a month", "find ~/Downloads -type f -mtime +30 -delete"),
        ("kill everything on port 3000", "lsof -ti tcp:3000 | xargs kill"),
        ("history of the last 50 commands", "fc -l -50"),
        ("battery status every 30 seconds", "while true; do pmset -g batt; sleep 30; done"),
        ("set the display to sleep after 5 min", "sudo pmset -a displaysleep 5"),
        ("copy only the .jpg files to Backup", "cp *.jpg Backup/"),
        ("zip each subfolder separately", "for d in */; do zip -rq \"${d%/}.zip\" \"$d\"; done"),
        ("count lines in all the markdown files", "cat **/*.md | wc -l"),
        ("empty the downloads folder", "find ~/Downloads -mindepth 1 -delete"),
        ("reset to origin/main but keep untracked files", "git fetch origin && git reset --hard origin/main"),
        ("stash only tracked changes, not untracked files", "git stash push"),
        ("follow the steps in setup.txt", "cat setup.txt"),
        ("find error in any case in app.log", "grep '[Ee][Rr][Rr][Oo][Rr]' app.log"),
        ("free space in human readable si units", "df -H"),
        ("run backup.sh once a day at 2am", "(crontab -l; echo '0 2 * * * ~/backup.sh') | crontab -"),
        ("open last year's tax folder", "open ~/Documents/Taxes/2025"),
        ("convert the 4k video to 1080p", "ffmpeg -i in.mov -vf scale=-2:1080 out.mp4"),
        ("last 4 characters of each line", "awk '{print substr($0, length($0)-3)}' codes.txt"),
    ]

    @Test func correctCommandsPassBothParts() {
        let checker = RequestChecker(features: Self.features(rules: true, slots: true))
        var fired: [String] = []
        for (request, command) in Self.correct {
            let issues = checker.check(request: request, command: command)
            if !issues.isEmpty { fired.append("\(request) => \(command): \(issues.map(\.message))") }
        }
        #expect(fired.isEmpty, "\(fired.count): \(fired.prefix(5))")
    }
}
