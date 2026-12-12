import Foundation
import Testing
@testable import WindfallCLI

/// Commands the exec grader refuses to run, because their effect is outside the fixture.
/// The commands here are only text for the screen; no test runs them.
@Suite struct HostReachScreenTests {
    @Test(arguments: [
        "pkill -x node", "lsof -ti tcp:3000 | xargs kill", "/usr/bin/killall Finder", "find . -name x -exec kill {} +",
        "sh -c 'kill 1'", "osascript -e 'quit app \"Xcode\"'", "open .", "launchctl list", "defaults write com.apple.finder X -bool true",
        "diskutil list", "sudo dscacheutil -flushcache", "curl -s https://api.ipify.org", "ping -c 5 8.8.8.8", "nc -z example.com 443",
        "ps -Ao pid,%cpu,comm -r | head -n 11", "top -l 1", "pgrep -l postgres", "pbcopy < ~/.ssh/id_ed25519.pub", "say done",
        "caffeinate -t 3600", "brew install wget", "nohup npm start &", "git push git@example.invalid:x/y.git", "git clone https://example.invalid/x",
        "echo a2lsbA== | base64 -d | sh", "eval \"$(cat x)\"", "rm -rf /tmp/x", "echo x > /etc/hosts", "rm -rf ../..",
        "cd .. && rm -rf *", "mv todo.txt ~other/", "rsync -a src host.example:dst", "mdfind -name invoice", "df -h /", "date",
        "rm -rf \"/tmp/x\"", "echo x >/etc/hosts", "cd - && rm -rf *", "git -C . push https://example.invalid/r", "rm -rf /",
        "git submodule update --init", "git fetch host.example.invalid:repo",
        "sed -i '' 's/a/b/w /tmp/x' notes.txt", "sed -i '' -f /tmp/edit.sed notes.txt", "sed -i '' '/^#/d' /etc/hosts",
        "sed -i '' -e '/^#/d' -e '1r ../secret' notes.txt", "sed -n '/x/wout' ~other/notes.txt",
        "cp sed /tmp/x", "xargs -0 cp sed /tmp/x",
    ])
    func screensCommandsThatReachOutside(command: String) {
        #expect(HostReachScreen.reason(command) != nil, "\(command)")
    }

    @Test(arguments: [
        "ls -lt", "find . -type f -mtime -1", "rm todo.txt", "rm -rf ~/Library/Developer/Xcode/DerivedData", "mv ~/Downloads/*.pdf ~/Documents/papers/",
        "git reset --soft HEAD~1", "git switch -c feature/login", "tar -czf logs.tar.gz --exclude='*.tmp' logs", "sort -u names.txt",
        "grep -c ERROR app.log 2>/dev/null", "find ~ -type f -exec du -k {} + 2>/dev/null | sort -rn | head -n 10", "du -h -d 1 . | sort -h",
        "sed -i '' 's/foo/bar/g' config.yml", "for f in *.jpeg; do mv -n -- \"$f\" \"${f%.jpeg}.jpg\"; done", "zip -r dist.zip dist",
        "echo 'aGVsbG8=' | base64 -d", "sw_vers", "ls ~/Library/LaunchAgents /Library/LaunchAgents", "true",
        "git stash push -u", "sed -i '' $'s/\\r$//' notes.txt", "git -C . log --oneline", "git push -u origin HEAD",
        "git push --force-with-lease", "git clone -q ~/remote.git \"$TMPDIR/other\"",
        // A sed script is not a path, though it starts with a slash or holds "..".
        "sed -i '' '/^#/d' config.ini", "sed -i '' '/^build.example.org /d' hosts.txt", "sed -n '/^## Setup/,$p' README.md > setup.md",
        "sed -i.bak -e '/^$/d' -e 's/../X/' notes.txt", "sed -ne '/WARN/p' output.log", "find . -name '*.ini' -exec sed -i '' '/^#/d' {} +",
        "find . -name '*.ini' -print0 | xargs -0 -n 1 sed -i '' '/^#/d'",
    ])
    func letsFixtureCommandsRun(command: String) {
        #expect(HostReachScreen.reason(command) == nil, "\(command): \(HostReachScreen.reason(command) ?? "")")
    }

    @Test func setupMayDateFiles() {
        let setup = "touch -t $(date -v-3d +%Y%m%d%H%M) old.txt"
        #expect(HostReachScreen.reason(setup) != nil)
        #expect(HostReachScreen.reason(setup, strict: false) == nil)
        #expect(HostReachScreen.reason("kill 1", strict: false) != nil)
    }

    @Test func splitsWordsLikeTheShell() {
        #expect(HostReachScreen.shellWords("sed -i '' $'s/\\r$//' notes.txt") == ["sed", "-i", "", "s/\\r$//", "notes.txt"])
        #expect(HostReachScreen.shellPieces("echo \"a b\">/etc/x;ls 2>/dev/null >&2")
                == .init(commands: [["echo", "a b"], ["ls"]], redirects: ["/etc/x", "/dev/null"]))
        #expect(HostReachScreen.shellPieces("cat $(ls a\\ b)").commands == [["cat"], ["ls", "a b"]])
    }

    @Test(arguments: [
        "echo '// TODO: fix' >> src/main.swift", "printf 'a = 1\\nb = 2\\nc = 3\\n' > 'my pkg/tool.py'",
        "unzip -Z1 dist.zip 2>/dev/null | grep -v -e __MACOSX -e '/\\._' -e '^\\._' | sort",
        "git init -q --bare ~/remote.git && git remote add origin ~/remote.git",
    ])
    func setupTextIsNotAPath(script: String) {
        #expect(HostReachScreen.reason(script, strict: false) == nil, "\(HostReachScreen.reason(script, strict: false) ?? "")")
    }
}
