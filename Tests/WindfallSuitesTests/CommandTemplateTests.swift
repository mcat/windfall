import Testing
@testable import WindfallSuites

@Suite("Command templates")
struct CommandTemplateTests {
    func key(_ command: String) -> String { CommandTemplate(command).key }

    @Test(arguments: [
        ("ls -lhS", "ls -S -h -l"),
        ("du -d 1 -h . | sort -hr | head -n 10", "du -d -h | sort -h -r | head -n"),
        ("sort -k2,2nr data.txt", "sort -k"),
        ("lsof -nP -iTCP:3000 -sTCP:LISTEN", "lsof -P -i -n -s"),
        ("grep -rn --include='*.swift' 'fatalError' .", "grep --include -n -r"),
        ("find . -type f -name '*.log' -mtime +30 -delete", "find -delete -mtime -name -type"),
        ("find . -type f -exec du -h {} + | sort -rh", "find -exec -type + du -h | sort -h -r"),
        ("find . -name '*.py' -print0 | xargs -0 wc -l", "find -name -print0 | xargs -0 + wc -l"),
        ("kill -HUP 4321", "kill -HUP"),
        ("kill -9 $(lsof -t -iTCP:5000 -sTCP:LISTEN)", "kill -9 $(lsof -i -s -t)"),
        ("comm -23 <(sort a.txt) <(sort b.txt)", "comm -23 $(sort) $(sort)"),
        ("dig +short MX gmail.com", "dig +short"),
        ("top -l 1 -o mem -n 10 -stats pid,command,mem", "top -l -n -o -stats"),
    ])
    func normalizesOptions(command: String, expected: String) {
        #expect(key(command) == expected)
    }

    @Test(arguments: [
        ("git -C ~/repo log --oneline -n 10", "git log --oneline -n"),
        ("git stash push -m 'wip'", "git stash push -m"),
        ("git remote -v", "git remote -v"),
        ("brew services restart postgresql@16", "brew services restart"),
        ("diskutil apfs listSnapshots /", "diskutil apfs listSnapshots"),
        ("launchctl print gui/$(id -u)/com.apple.Dock.agent", "launchctl print $(id -u)"),
        ("openssl x509 -noout -dates", "openssl x509 -dates -noout"),
        ("defaults write com.apple.finder AppleShowAllFiles -bool true", "defaults write -bool"),
        ("brew --cache", "brew --cache"),
    ])
    func keepsSubcommands(command: String, expected: String) {
        #expect(key(command) == expected)
    }

    @Test(arguments: [
        ("sudo pmset -a displaysleep 15", "pmset displaysleep -a"),
        ("env -i PATH=/bin ls -la", "ls -a -l"),
        ("LANG=C sort -u names.txt", "sort -u"),
        ("/usr/bin/find . -type d", "find -type"),
        ("command -v rg", "command -v"),
        ("nohup ./backup.sh", "backup.sh"),
    ])
    func dropsWrappersAndPaths(command: String, expected: String) {
        #expect(key(command) == expected)
    }

    @Test(arguments: [
        ("mkdir -p restore && tar -xzf backup.tar.gz -C restore", "mkdir -p ; tar -C -f -x -z"),
        ("(cd dist && zip -r ../site.zip .)", "cd ; zip -r"),
        ("for f in *.jpeg; do mv -n -- \"$f\" \"${f%.jpeg}.jpg\"; done", "for ; mv -n"),
        ("ls 2>/dev/null > out.txt", "ls"),
        ("pbcopy < ~/.ssh/id_ed25519.pub", "pbcopy"),
        ("sh <<'EOF'\nrm -rf build\nEOF", "sh"),
        ("echo hi # comment -x", "echo"),
        ("a | b || c; d", "a | b ; c ; d"),
        ("git status &> /dev/null && echo ok", "git status ; echo"),
    ])
    func handlesListsAndRedirections(command: String, expected: String) {
        #expect(key(command) == expected)
    }

    @Test func valuesAndOperandsDoNotMatter() {
        #expect(key("du -sh ~/Downloads") == key("du -sh node_modules"))
        #expect(key("head -n 20 big.csv") == key("head -n 1 customers.csv"))
        #expect(key("zip -r project.zip project") != key("zip -r -9 logs.zip logs"))
        #expect(key("rsync -avn src/ dst/") != key("rsync -av src/ dst/"))
    }

    @Test func commandKeyDropsOptions() {
        let template = CommandTemplate("du -d 1 -h . | sort -hr | head -n 10")
        #expect(template.commandKey == "du | sort | head")
        #expect(CommandTemplate("find . -exec du -h {} +").commandKey == "find + du")
    }

    @Test func wordSplitterHonorsQuotesAndSubstitutions() {
        let list = ShellWords.split("echo 'a | b' \"$(date +%Y) x\" `whoami`; ls")
        #expect(list.commands.count == 2)
        #expect(list.commands[0].words == ["echo", "a | b", "$(date +%Y) x", "`whoami`"])
        #expect(list.commands[0].substitutions == ["date +%Y", "whoami"])
        #expect(list.joiners == ["", ";"])
    }
}
