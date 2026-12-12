import Foundation
import Testing
import WindfallKit
@testable import WindfallRisk

/// The rule on this Mac's own man pages. Skipped where they are missing.
private let hasSystemPages = FileManager.default.fileExists(atPath: "/usr/share/man/man1/ls.1")
private let hasGitPages = ManPageLocator.gitManFolder() != nil
private let systemPath = ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]

private func linter(flagTable: Bool) -> CommandLinter {
    var linter = CommandLinter(searchPath: systemPath, checksSyntax: false, checksExistence: false)
    linter.features.flagTable = flagTable
    return linter
}

private func flagIssues(_ command: String) -> [ValidationIssue] {
    linter(flagTable: true).staticIssues(command).filter { $0.message.hasSuffix(FlagTableRule.messageSuffix) }
}

@Suite("Flag table rule", .enabled(if: hasSystemPages))
struct FlagTableRuleTests {
    @Test(arguments: [
        "ls -1 --files-with-dot", "du -s --max-size=1G ~/", "cp --archive website copy", "mkdir --parents a/b",
        "df -BG /", "date --iso-8601", "hdiutil create -sizex 1g out.dmg", "sudo ls -N", "xargs -0 ls -N",
        "find . -type f -exec ls -N {} +", "git log --since=\"$(date --date-add='last week' +%s)\"",
        "tar -czf a.tgz --exclude-dir=node_modules .", "ls -la | head --bogus", "tail -s 5 app.log",
    ])
    func flagsUndocumentedOptions(_ command: String) {
        let issues = flagIssues(command)
        #expect(issues.count == 1, "\(command): \(issues.map(\.message))")
        #expect(issues.allSatisfy { $0.severity == .error && $0.fixHint != nil })
    }

    @Test(arguments: [
        "ls -la", "ls -1", "du -sh *", "du -h -d 1 .", "ps -axo pid,%cpu,comm", "head -5 file", "tail -n +2 f",
        "chmod -w file", "chmod -R u+w dir", "sort -t, -k2,2nr data", "date -v-1d +%F", "killall -HUP Dock",
        "sed -i '' 's/a/b/' f", "open -a Safari --args --new-window", "sw_vers -b", "echo -e 'x'", "kill -9 123",
        "stty -echo", "tar czf a.tgz dir", "ssh host ls -la", "env -i HOME=/tmp zsh", "nice -n 10 make",
        "xargs -0 -n 1 echo", "softwareupdate -ia", "defaults write com.apple.dock autohide -bool true",
        "/opt/homebrew/bin/gls --group-directories-first", "grep -e -foo file", "ls -- -Z",
    ])
    func leavesValidCommandsAlone(_ command: String) {
        #expect(flagIssues(command).isEmpty, "\(command)")
    }

    /// Correct commands for tools whose man pages list fewer options than the
    /// binary accepts, each checked against the binary's own usage text or by
    /// running it in a scratch folder on macOS 27.2. Their pages have no example
    /// with an option, or are in `FlagQuirks.incompletePages`, so no table is used.
    @Test(arguments: [
        "afplay -v 0.3 song.mp3", "afplay -t 10 song.mp3", "afplay --rate 2 song.mp3", "afplay -q 1 song.mp3",
        "afconvert -f m4af -d aac in.wav out.m4a", "qlmanage -t -s 256 -o thumbs photo.jpg", "qlmanage -p -F 2 photo.jpg",
        "softwareupdate --history", "open --new -a Terminal", "open --hide -a Notes", "open --wait-apps -a TextEdit f.txt",
        "open --fresh -a Safari", "open --reveal f.txt", "open -i in.txt -a TextEdit", "mdfind -attr kMDItemFSSize -name x",
        "mdfind -reprint -live kind:pdf", "mdls -attr kMDItemContentType f", "mdls -plist out.plist f",
        "mdls -n kMDItemContentType f", "nettop -h", "spctl --master-disable", "ditto -rsrc src docs",
        "screencapture -T5 shot.png", "screencapture -tjpg shot.jpg", "screencapture -R10,10,200,200 shot.png",
        "screencapture -D2 shot.png", "screencapture -V10 -v rec.mov", "screencapture -l12345 shot.png",
    ])
    func leavesToolsWithIncompletePagesAlone(_ command: String) {
        #expect(flagIssues(command).isEmpty, "\(command): \(flagIssues(command).map(\.message))")
    }

    @Test func messageAndHintNameTheFix() throws {
        let issue = try #require(flagIssues("du -s --max-depth-x=1 .").first)
        #expect(issue.message == "du has no --max-depth-x option, according to its man page")
        #expect(issue.fixHint?.contains("-d depth") == true)
        let cluster = try #require(flagIssues("ls -lZ9q@ x").first.map(\.message))
        #expect(cluster.contains("(in -lZ9q@)") || cluster.contains("-Z"))
    }

    @Test func doesNotRepeatAnOptionTheBSDRuleReported() {
        let issues = linter(flagTable: true).staticIssues("du -h --max-depth=1 .")
        #expect(issues.count == 1)
        #expect(issues.first?.message == "du on macOS has no --max-depth option")
    }

    @Test(.enabled(if: hasGitPages))
    func checksGitSubcommands() {
        #expect(flagIssues("git push origin main --force-dry-run").count == 1)
        #expect(flagIssues("git branch -B feature").count == 1)
        #expect(flagIssues("git -C ~/repo --bogus status").count == 1)
        for command in [
            "git push --force-with-lease", "git log --onelin", "git -C ~/repo log --oneline -5",
            "git commit -am 'fix'", "git stash list --date=relative", "git submodule foreach git pull --rebase",
            "git bisect run make --keep-going", "git status -sb", "git log -10 --stat", "git myalias --whatever",
        ] {
            #expect(flagIssues(command).isEmpty, "\(command)")
        }
    }

    @Test func offPathRaisesNothingNew() {
        let commands = ["du -s --max-size=1G ~/", "git push --force-dry-run", "ls -1 --files-with-dot", "date --iso-8601"]
        for command in commands {
            let off = linter(flagTable: false).staticIssues(command)
            let plain = CommandLinter(searchPath: systemPath, checksSyntax: false, checksExistence: false).staticIssues(command)
            #expect(off == plain)
            #expect(!off.contains { $0.message.hasSuffix(FlagTableRule.messageSuffix) })
        }
        #expect(HarnessFeatures.baseline.flagTable == false)
        // Kept by the items 16 to 18 experiment, then taken out of production after
        // its review found correct commands it rejected (Evals/experiments/items-16-18-results.md).
        #expect(HarnessFeatures.production.flagTable == false)
    }

    /// A GNU tool first on PATH, such as Homebrew's gnubin, runs with its GNU
    /// options. With the flag table on, neither it nor the BSD rules flag such a
    /// command; with it off the BSD rules still do, as before.
    @Test func gnuToolsFirstOnPathAreNotHeldToBSDRules() throws {
        let gnubin = FileManager.default.temporaryDirectory.appendingPathComponent("gnubin-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: gnubin, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: gnubin) }
        for name in ["sed", "du", "grep", "date", "stat"] {
            let stub = gnubin.appendingPathComponent(name)
            try "#!/bin/sh\nexit 0\n".write(to: stub, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        }
        let path = [gnubin.path] + systemPath
        let commands = ["sed -i 's/a/b/' f", "du --max-depth=1", "grep -P 'a+' f", "date -d yesterday", "stat -c %s f"]
        for command in commands {
            var on = CommandLinter(searchPath: path, checksSyntax: false, checksExistence: false)
            on.features.flagTable = true
            let off = CommandLinter(searchPath: path, checksSyntax: false, checksExistence: false)
            #expect(on.staticIssues(command).filter { $0.severity == .error }.isEmpty, "\(command)")
            #expect(!off.staticIssues(command).filter { $0.severity == .error }.isEmpty, "\(command)")
            // The system binaries are still held to them.
            #expect(!linter(flagTable: true).staticIssues(command).filter { $0.severity == .error }.isEmpty, "\(command)")
        }
    }

    @Test func pagesComeOnlyFromTheBinarysOwnManFolder() {
        #expect(ManPageLocator.systemPage(for: "/opt/homebrew/bin/ls") == nil)
        #expect(ManPageLocator.systemPage(for: "/bin/ls") == "/usr/share/man/man1/ls.1")
        #expect(ManPageLocator.binary(for: "ls", searchPath: systemPath) == "/bin/ls")
    }
}
