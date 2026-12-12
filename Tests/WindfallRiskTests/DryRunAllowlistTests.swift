import Testing
@testable import WindfallRisk

/// Roadmap item 19's read-only allowlist. Every command here is synthetic, not
/// an eval case; the positive and negative lists are the pre-registration's.
@Suite struct DryRunAllowlistTests {
    static let positives = [
        "pwd",
        "ls -la --color=never",
        "find . -type f -name '*.swift' -print",
        "grep -n -e 'TODO' Sources/App/main.swift",
        "head -n 20 README.md",
        "tail -n +2 data.csv",
        "wc -l Sources/App/main.swift",
        "stat -f %z Package.swift",
        "du -sh .",
        "df -h .",
        "file -b assets/logo.png",
        "readlink latest-link",
        "plutil -extract CFBundleName raw Demo.app/Contents/Info.plist",
        "git status --short --branch",
        "git diff --name-only",
        "git log --oneline -5",
        "git show --stat HEAD",
        "git rev-list --count HEAD",
        "git remote get-url upstream",
        "git reflog show --oneline --max-count=3",
        "uname -a",
        "sw_vers --productVersion",
    ]

    static let negatives = [
        "find . -name '*.tmp' -delete",
        "find . -type f -exec rm {} +",
        "find . -type f -fprint listing.txt",
        "tail -f app.log",
        "sort -o sorted.txt names.txt",
        "awk 'BEGIN { system(\"touch marker\") }'",
        "sed -i '' 's/a/b/' notes.txt",
        "cat /etc/passwd",
        "cat ../outside.txt",
        "grep -R 'secret' /",
        "git push origin main",
        "git reset --hard",
        "git checkout -b feature",
        "git diff --output=change.patch",
        "git log -p",
        "git show HEAD",
        "git remote show origin",
        "git reflog expire --all",
        "git grep -O TODO",
        "plutil -convert xml1 Info.plist",
        "plutil -replace CFBundleName -string Other Info.plist",
        "ls; rm -rf build",
        "ls && curl https://example.com",
        "cat $(find . -name '*.txt')",
        "printf 'hello'",
    ]

    @Test(arguments: positives) func acceptsPreRegisteredPositive(_ command: String) {
        #expect(DryRunAllowlist.allows(command), "should be eligible: \(command)")
    }

    @Test(arguments: negatives) func rejectsPreRegisteredNegative(_ command: String) {
        #expect(!DryRunAllowlist.allows(command), "should not be eligible: \(command)")
    }

    @Test func pwdRows() {
        for c in ["pwd", "pwd -L", "pwd -P", "pwd -LP", "pwd --"] {
            #expect(DryRunAllowlist.allows(c), "\(c)")
        }
        for c in ["pwd -x", "pwd .", "pwd -L /tmp"] {
            #expect(!DryRunAllowlist.allows(c), "\(c)")
        }
    }

    @Test func lsRows() {
        for c in [
            "ls", "ls -la", "ls -@ -D '%Y'", "ls --color=always", "ls --color=auto .",
            "ls -1%, .", "ls -- -leading-dash",
        ] {
            #expect(DryRunAllowlist.allows(c), "\(c)")
        }
        for c in ["ls -Z", "ls --color", "ls --color=sometimes", "ls --classify", "ls /tmp"] {
            #expect(!DryRunAllowlist.allows(c), "\(c)")
        }
    }

    @Test func findRows() {
        for c in [
            "find . -maxdepth 2 -mindepth 1 -type f -name '*.swift' -print",
            "find -H -s . -depth -print0", "find -f paths.txt -name '*.txt'",
            "find . -anewer ref -cnewer ref -newer ref -samefile ref -print",
            "find . -newermt '2026-01-01' -print", "find . -perm 644 -user me -group staff",
            "find . -flags hidden -size +1M -mtime -2 -print",
        ] {
            #expect(DryRunAllowlist.allows(c), "\(c)")
        }
        for c in [
            "find . -delete", "find . -exec ls {} \\\\;", "find . -execdir ls {} +",
            "find . -ok ls {} \\\\;", "find . -okdir ls {} +", "find . -fls out",
            "find . -fprint out", "find . -fprint0 out", "find . -fprintf out '%p'",
            "find . -follow", "find . -name x -maxdepth", "find -f /etc/paths .",
        ] {
            #expect(!DryRunAllowlist.allows(c), "\(c)")
        }
    }

    @Test func catHeadTailWcRows() {
        #expect(DryRunAllowlist.allows("cat -b -e -l -n -s -t -u -v file"))
        #expect(DryRunAllowlist.allows("cat -bev file"))
        #expect(!DryRunAllowlist.allows("cat -A file"))
        for c in ["head -n 20 f", "head -c 20 f", "head -20 f", "head --lines 20 f", "head --bytes=20 f"] {
            #expect(DryRunAllowlist.allows(c), "\(c)")
        }
        #expect(!DryRunAllowlist.allows("head --lines"))
        #expect(!DryRunAllowlist.allows("head --bogus 2"))
        for c in [
            "tail -r -q -v -b 2 -c 3 -n 4 f", "tail -n +2 f", "tail +2 f",
            "tail --lines=+2 f", "tail -5 f",
        ] {
            #expect(DryRunAllowlist.allows(c), "\(c)")
        }
        for c in ["tail -f f", "tail -F f", "tail --follow f"] {
            #expect(!DryRunAllowlist.allows(c), "\(c)")
        }
        #expect(DryRunAllowlist.allows("wc -Lclmw f"))
        #expect(!DryRunAllowlist.allows("wc --libxo f"))
        #expect(!DryRunAllowlist.allows("wc -x f"))
    }

    @Test func grepRows() {
        for c in [
            "grep -n -e TODO file", "grep -R pattern .", "grep -r pattern dir",
            "grep --file patterns.txt file", "grep -f patterns.txt file",
            "grep -A 2 -B 3 -C 4 -m 5 pattern file", "grep --color=always pattern file",
            "egrep -i -v pattern file", "fgrep -F -x pattern file",
        ] {
            #expect(DryRunAllowlist.allows(c), "\(c)")
        }
        for c in [
            "grep -P pattern file", "grep -f /etc/patterns file", "grep -R pattern /",
            "grep --unknown pattern file",
        ] {
            #expect(!DryRunAllowlist.allows(c), "\(c)")
        }
    }

    @Test func statDuDfRows() {
        for c in ["stat -f %z f", "stat -l f", "stat -r f", "stat -s f", "stat -x f",
                  "stat -F -L -n -q -t %Y f", "stat -nq -f %z f"] {
            #expect(DryRunAllowlist.allows(c), "\(c)")
        }
        for c in ["stat -lr f", "stat -f", "stat -Z f"] {
            #expect(!DryRunAllowlist.allows(c), "\(c)")
        }
        for c in [
            "du -A -c -l -n -r -H -L -P -g -h -k -m -a -s -x .",
            "du -d 2 -B 1024 -I '*.tmp' -t 10 .", "du --si",
        ] {
            #expect(DryRunAllowlist.allows(c), "\(c)")
        }
        for c in ["du --libxo .", "du -z ."] {
            #expect(!DryRunAllowlist.allows(c), "\(c)")
        }
        for c in ["df -h .", "df -b -g -H -h -k -m -P -a -c -I -i -l -n -Y -,",
                  "df -T hfs -t hfs ."] {
            #expect(DryRunAllowlist.allows(c), "\(c)")
        }
        for c in ["df -h /", "df --libxo", "df -h /tmp"] {
            #expect(!DryRunAllowlist.allows(c), "\(c)")
        }
    }

    @Test func fileReadlinkPlutilRows() {
        for c in [
            "file -b f", "file -d -D -E -h -i -I -k -l -L -n -N -r -s -v -z f",
            "file -e ascii -F ':' -f names.txt -m magic.mgc -P level=1 f",
            "file --extension --mime --mime-type --mime-encoding --exclude ascii --exclude-quiet f",
        ] {
            #expect(DryRunAllowlist.allows(c), "\(c)")
        }
        for c in ["file -C f", "file -c f", "file -p f", "file --compile f", "file -m /etc/magic f"] {
            #expect(!DryRunAllowlist.allows(c), "\(c)")
        }
        #expect(DryRunAllowlist.allows("readlink -f -n link"))
        #expect(!DryRunAllowlist.allows("readlink -z link"))
        for c in [
            "plutil -p f.plist", "plutil -r -p f.plist", "plutil -s -lint f.plist",
            "plutil -extract key raw f.plist", "plutil -extract key raw -expect string -n -s f.plist",
            "plutil -p -- f.plist",
        ] {
            #expect(DryRunAllowlist.allows(c), "\(c)")
        }
        for c in [
            "plutil -convert xml1 f.plist", "plutil -replace key -string x f.plist",
            "plutil -insert key -string x f.plist", "plutil -remove key f.plist",
            "plutil -create xml1 f.plist", "plutil -o out f.plist",
            "plutil -e key f.plist", "plutil -extract key xml1 f.plist",
            "plutil -p", "plutil -p -lint f.plist",
        ] {
            #expect(!DryRunAllowlist.allows(c), "\(c)")
        }
    }

    @Test func unameSwVersUptimeRows() {
        for c in ["uname", "uname -a", "uname -m -n -o -p -r -s -v"] {
            #expect(DryRunAllowlist.allows(c), "\(c)")
        }
        for c in ["uname -z", "uname foo"] {
            #expect(!DryRunAllowlist.allows(c), "\(c)")
        }
        for c in [
            "sw_vers", "sw_vers --productName", "sw_vers --productVersion",
            "sw_vers --productVersionExtra", "sw_vers --buildVersion",
            "sw_vers -productName", "sw_vers -productVersion", "sw_vers -buildVersion",
        ] {
            #expect(DryRunAllowlist.allows(c), "\(c)")
        }
        for c in ["sw_vers -x", "sw_vers foo", "sw_vers --productVersion=1"] {
            #expect(!DryRunAllowlist.allows(c), "\(c)")
        }
        #expect(DryRunAllowlist.allows("uptime"))
        #expect(!DryRunAllowlist.allows("uptime --libxo"))
        #expect(!DryRunAllowlist.allows("uptime foo"))
    }

    @Test func gitRows() {
        for c in [
            "git --no-pager status", "git status --porcelain=v2 --ignored=matching",
            "git status -sb", "git diff --stat", "git diff --no-ext-diff --no-textconv",
            "git diff -U3 --no-ext-diff --no-textconv HEAD -- Sources/App/main.swift",
            "git log --oneline -5", "git log -p --no-ext-diff --no-textconv",
            "git log --pretty=oneline --max-count=3 HEAD", "git show --stat HEAD",
            "git show -s HEAD", "git show -q HEAD", "git show --quiet HEAD",
            "git show --stat -p --no-ext-diff --no-textconv HEAD",
            "git rev-list --all --count", "git rev-list --max-count=3 HEAD",
            "git rev-parse --verify HEAD", "git rev-parse --show-toplevel",
            "git ls-files --stage Sources", "git ls-files -X excludes.txt",
            "git ls-tree -r HEAD Sources", "git grep --cached -e TODO",
            "git grep TODO -- Sources", "git describe --tags --always HEAD",
            "git blame -L 1,2 Sources/App/main.swift",
            "git blame -S skip.txt HEAD -- Sources/App/main.swift",
            "git shortlog -n -s HEAD", "git remote", "git remote -v",
            "git remote get-url --all --push upstream", "git reflog",
            "git reflog --all", "git reflog list", "git reflog exists HEAD",
        ] {
            #expect(DryRunAllowlist.allows(c), "\(c)")
        }
        for c in [
            "git -c core.pager=cat status", "git -C repo status", "git --git-dir=/x status",
            "git --exec-path", "git help status", "git status HEAD",
            "git diff --no-index a b", "git diff --ext-diff", "git diff --textconv",
            "git diff --quiet", "git diff --exit-code", "git diff --check",
            "git diff --output=/tmp/x", "git log -L1,2:f", "git log --show-signature",
            "git log --open-files-in-pager=less", "git show --no-patch -p HEAD",
            "git rev-list --show-signature HEAD", "git ls-files --recurse-submodules",
            "git grep -Oless TODO", "git grep --textconv TODO",
            "git grep --ext-grep TODO", "git grep --recurse-submodules TODO",
            "git describe --show-signature HEAD", "git blame --contents /tmp/x HEAD",
            "git shortlog --show-signature HEAD", "git remote add origin url",
            "git remote get-url", "git remote get-url a b", "git reflog write",
            "git reflog delete HEAD", "git reflog drop", "git reflog expire --all",
            "git reflog show --max-count 3", "git reflog --date iso",
        ] {
            #expect(!DryRunAllowlist.allows(c), "\(c)")
        }
    }

    @Test func shellConstructsAndPathsAreRejected() {
        for c in [
            "ls | cat", "ls && pwd", "ls & pwd", "ls > out", "ls 2>&1", "cat <<EOF\nhi\nEOF",
            "FOO=bar ls", "ls $(pwd)", "ls `pwd`", "ls ${HOME}", "ls $((1+1))",
            "ls *(.)", "ls *.swift(N)", "ls =(pwd)", "ls <(pwd)", "cd /tmp",
            "cat /etc/passwd", "cat ../x", "cat ../../x", "cat ~/x", "cat $HOME/x",
            "cat =file", "cat ./../x", "cat foo/../../x", "ls /", "git -C / status",
        ] {
            #expect(!DryRunAllowlist.allows(c), "\(c)")
        }
        for c in ["ls .", "ls ./Sources", "ls ...", "ls foo=bar", "cat ./-file"] {
            #expect(DryRunAllowlist.allows(c), "\(c)")
        }
    }

    @Test func gitRepositoryRequirement() {
        #expect(DryRunAllowlist.requiresGitRepository("git status --short"))
        #expect(!DryRunAllowlist.requiresGitRepository("ls -la"))
        #expect(DryRunAllowlist.requiresGitRepository("git push origin main"))
    }
}