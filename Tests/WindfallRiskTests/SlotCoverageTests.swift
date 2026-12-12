import Foundation
import Testing
import WindfallKit
@testable import WindfallRisk

/// The slot check (roadmap item 17, `SlotCoverage`): unit and format
/// equivalences, and the errors for missed slots. Requests and commands are
/// written for the tests, not taken from any eval case.
@Suite struct SlotCoverageTests {
    static func missed(_ request: String, _ command: String) -> [String] {
        SlotCoverage.issues(request: request, command: command).map(\.message)
    }

    // MARK: - Covered

    @Test(arguments: [
        // Time spans.
        ("logs changed in the past 48 hours", "find . -name '*.log' -mtime -2"),
        ("logs changed in the past 48 hours", "find . -name '*.log' -mtime -48h"),
        ("logs changed in the past 48 hours", "find . -name '*.log' -mmin -2880"),
        ("reports older than 60 days", "find ~/reports -type f -mtime +60"),
        ("reports older than 60 days", "find ~/reports -type f -mtime +59"),
        ("my commits from the last week", "git log --since='1 week ago' --oneline"),
        ("my commits from the last week", "git log --since=last.week --oneline"),
        ("stay awake for 3 hours", "caffeinate -t 10800"),
        ("wait 90 seconds then beep", "sleep 90 && afplay /System/Library/Sounds/Ping.aiff"),
        ("wait 2 minutes then say done", "sleep 120 && say done"),
        ("dim the display after 20 minutes", "sudo pmset -a displaysleep 20"),
        ("system log for the past 2 hours", "/usr/bin/log show --last 2h"),
        // Sizes.
        ("videos bigger than 700MB", "find ~/Movies -type f -size +700M"),
        ("videos bigger than 700MB", "find ~/Movies -type f -size +716800k"),
        ("disk images over 4 GB", "find . -name '*.dmg' -size +4G"),
        ("disk images over 4 GB", "find . -name '*.dmg' -size +4096M"),
        ("folders over a gig", "du -d 1 -k ~ | awk '$1 > 1048576'"),
        ("folders over a gig", "du -h -d 1 -t 1G ~"),
        ("cut big.iso into 250M chunks", "split -b 250m big.iso big.iso.part-"),
        ("make a 512 MB blank file", "mkfile 512m blank.img"),
        // Counts.
        ("show the top 7 hosts", "awk '{print $1}' access.log | sort | uniq -c | sort -rn | head -n 7"),
        ("show the top 7 hosts", "awk '{print $1}' access.log | sort | uniq -c | sort -rn | head -7"),
        ("the 4 largest videos", "ls -lS ~/Movies | head -n 5"),
        ("top 10 memory users", "ps -Ao pid,rss,comm -m | head"),
        ("print the last 25 lines", "tail -n 25 notes.txt"),
        ("the 6 most recent commits", "git log -6 --oneline"),
        ("the 6 most recent commits", "git log --max-count=6"),
        ("squash the last 3 commits", "git reset --soft HEAD~3"),
        ("ping the router 3 times", "ping -c 3 192.168.0.1"),
        ("first 5 fields of each row", "cut -d, -f1-5 rows.csv"),
        // Extensions.
        ("remove every .bak in here", "rm -- *.bak"),
        ("merge the csv files", "cat *.csv > all.csv"),
        ("count my python scripts", "find . -name '*.py' | wc -l"),
        ("resize all the jpegs", "sips -Z 800 *.jpg"),
        ("lint the yaml files", "yamllint *.yml"),
        // Orders.
        ("open the newest screenshot", "open \"$(ls -t ~/Desktop/Screenshot* | head -n 1)\""),
        ("which download is the oldest", "ls -tr ~/Downloads | head -n 1"),
        ("the heaviest folders in Library", "du -sh ~/Library/* | sort -h"),
        ("what uses the most memory", "top -l 1 -o mem -n 5"),
        ("what uses the most memory", "ps -Ao pid,%mem,comm -m | head -n 6"),
        ("list photos sorted by size", "ls -lS ~/Pictures"),
        ("print the names in descending order", "sort -r names.txt"),
        ("show them in reverse order", "ls -r"),
        ("files changed most recently", "find . -type f -mtime -1"),
        ("the newest tag", "git describe --tags --abbrev=0"),
        ("the biggest app", "mdfind 'kMDItemContentType == com.apple.application-bundle'"),
    ])
    func covered(_ request: String, _ command: String) {
        #expect(Self.missed(request, command).isEmpty, "\(request) => \(command)")
    }

    // MARK: - Missed

    @Test(arguments: [
        ("logs changed in the past 48 hours", "find . -name '*.log' -mtime -48", "the request says 48 hours, and -mtime -48 is 48 days"),
        ("stay awake for 3 hours", "caffeinate -t 300", "the request says 3 hours, and caffeinate -t 300 is 5 minutes"),
        ("pdfs from the last 5 days", "find . -name '*.pdf' -mtime -50", "the request says 5 days, and -mtime -50 is 50 days"),
        ("purge .tmp files older than 14 days", "find /tmp/build -name '*.tmp' -delete", "the request says 14 days, and the command has no time span"),
        ("videos bigger than 700MB", "find ~/Movies -type f -size +700k", "the request says 700MB, and -size +700k is 700 KB"),
        ("videos bigger than 700MB", "find ~/Movies -type f", "the request says 700MB, and the command has no size"),
        ("show the top 7 hosts", "sort hosts.txt | uniq -c | sort -rn | head", "the request asks for top 7, and the command does not keep 7"),
        ("the 4 largest videos", "ls -lS ~/Movies | head -n 20", "the request asks for 4 largest, and head -n 20 shows 20"),
        ("print the first 25 lines", "head notes.txt", "the request asks for first 25, and the command does not keep 25"),
        ("remove every .bak in here", "rm -- *", "the request names .bak, and the command never mentions .bak"),
        ("merge the csv files", "cat * > all.txt", "the request names csv files, and the command never mentions .csv"),
        ("open the newest screenshot", "ls ~/Desktop | head -n 1", "the request asks for newest, and nothing in the command orders by time"),
        ("the heaviest folders in Library", "du -sh ~/Library/*", "the request asks for heaviest, and nothing in the command sorts by size or amount"),
        ("show them in reverse order", "ls -l", "the request asks for in reverse, and nothing in the command changes the order"),
    ])
    func missed(_ request: String, _ command: String, _ message: String) {
        #expect(Self.missed(request, command) == [message], "\(request) => \(command)")
    }

    @Test func everyMissIsAnErrorWithAHintThatNamesTheSlot() {
        let issues = SlotCoverage.issues(request: "the 4 largest .mov files from the past 3 days", command: "ls")
        #expect(issues.count == 4)
        for issue in issues {
            #expect(issue.severity == .error)
            #expect(issue.message.hasPrefix(SlotCoverage.messagePrefix))
            #expect(issue.fixHint != nil)
        }
        #expect(issues.contains { $0.fixHint!.contains("3 days") })
        #expect(issues.contains { $0.fixHint!.contains("head -n 4") })
        #expect(issues.contains { $0.fixHint!.contains("*.mov") })
    }

    @Test func fixHintsGiveTheRightUnit() {
        let mtime = SlotCoverage.issues(request: "files from the past 6 hours", command: "find . -mtime -6")
        #expect(mtime.first?.fixHint?.contains("-mtime -6h") == true)
        let minutes = SlotCoverage.issues(request: "files from the past 45 minutes", command: "find . -mtime -45")
        #expect(minutes.first?.fixHint?.contains("-mmin -45") == true)
        let older = SlotCoverage.issues(request: "files older than 2 weeks", command: "find . -mtime +2")
        #expect(older.first?.fixHint?.contains("-mtime +14") == true)
        let size = SlotCoverage.issues(request: "files over 1.5 GB", command: "find . -size +1k")
        #expect(size.first?.fixHint?.contains("1536M") == true)
        let caffeinate = SlotCoverage.issues(request: "stay awake for 2 hours", command: "caffeinate -t 60")
        #expect(caffeinate.first?.fixHint == "caffeinate -t takes seconds: 2 hours is -t 7200")
    }

    /// Correct pairs the review of the items 16 to 18 experiment found the
    /// check blamed: listings that are already largest or newest first, count
    /// values attached to their option, `sed q` as a first-line filter,
    /// "this month" as a calendar period, and an extension spelled as a
    /// bracket glob. Written for the review, not taken from any eval case.
    @Test(arguments: [
        ("list files sorted by size in descending order", "ls -lS"),
        ("list files by modification time, descending", "ls -lt"),
        ("show processes sorted by memory in descending order", "ps aux -m"),
        ("show processes by cpu, descending", "top -l 1 -o cpu"),
        ("list the 3 biggest files in descending order", "ls -S | head -3"),
        ("ping 1.1.1.1 4 times", "ping -c4 1.1.1.1"),
        ("show the top 5 processes by cpu", "top -l1 -n5 -o cpu"),
        ("show the newest file", "ls -t | sed q"),
        ("the 2 newest files", "ls -t | sed 2q"),
        ("show the calendar for this month", "cal"),
        ("show the calendar for this year", "cal -y"),
        ("find photos named like *.jpg in any case", "find . -name '*.[jJ][pP][gG]'"),
    ])
    func reviewFalsePositivesAreCovered(_ request: String, _ command: String) {
        #expect(Self.missed(request, command).isEmpty, "\(request) => \(command): \(Self.missed(request, command))")
    }

    /// The fixes above stay narrow: ascending still needs a reversal, and a
    /// count or extension that differs is still a miss.
    @Test func reviewFixesStillCatchMisses() {
        #expect(!Self.missed("list files sorted by size in ascending order", "ls -lS").isEmpty)
        #expect(!Self.missed("ping 1.1.1.1 4 times", "ping -c9 1.1.1.1").isEmpty)
        #expect(!Self.missed("the 2 newest files", "ls -t | sed 5q").isEmpty)
        #expect(!Self.missed("find photos named like *.jpg", "find . -name '*.[pP][nN][gG]'").isEmpty)
        #expect(!Self.missed("files from the past month", "ls ~/Downloads").isEmpty)
    }

    @Test func noSlotsNoWork() {
        #expect(SlotCoverage.issues(request: "print the working folder", command: "anything at all").isEmpty)
    }

    /// A stray number in another unit cannot cover a slot by accident.
    @Test func zeroDoesNotCoverAnHour() {
        #expect(!Self.missed("stay awake for an hour", "caffeinate -t 0").isEmpty)
    }
}
