import WindfallKit

/// A small recipe library for retrieval tests. Ids are the first word of
/// `notes` so tests can name the recipe they expect.
enum Fixture {
    static func r(_ id: String, _ request: String, _ command: String, _ tags: [String], _ risk: RiskLevel = .safe) -> Recipe {
        Recipe(request: request, command: command, tags: tags, risk: risk, notes: id)
    }

    static let recipes: [Recipe] = [
        r("bigfiles", "find files bigger than 100MB in this directory", "find . -type f -size +100M", ["files", "size", "find"]),
        r("dirsizes", "show the size of each folder here", "du -sh -- */ | sort -h", ["disk", "du", "folders"]),
        r("diskfree", "how much free space is left on my disk", "df -h /", ["disk", "free", "df"]),
        r("port", "what process is using port 8080", "lsof -nP -iTCP:8080 -sTCP:LISTEN", ["port", "lsof", "network"]),
        r("killport", "kill whatever is running on port 3000", "lsof -ti tcp:3000 | xargs kill", ["port", "kill"], .destructive),
        r("killname", "kill all processes named node", "pkill -x node", ["process", "kill"], .destructive),
        r("topcpu", "show the processes using the most CPU", "ps -Ao pid,pcpu,comm -r | head -n 11", ["process", "cpu"]),
        r("topmem", "which apps are using the most memory", "ps -Ao pid,rss,comm -m | head -n 11", ["process", "memory", "ram"]),
        r("targz", "compress a folder into a tar.gz archive", "tar -czf logs.tar.gz logs/", ["compress", "tar", "archive"], .caution),
        r("unzip", "extract a zip file", "unzip archive.zip -d archive", ["extract", "zip"], .caution),
        r("untar", "unpack a tar.gz file", "tar -xzf archive.tar.gz", ["extract", "tar"], .caution),
        r("softreset", "undo the last commit but keep the changes", "git reset --soft HEAD~1", ["git", "undo", "commit"], .caution),
        r("discard", "throw away all uncommitted changes", "git reset --hard HEAD", ["git", "discard"], .destructive),
        r("newbranch", "create a new branch and switch to it", "git switch -c feature", ["git", "branch"], .caution),
        r("stash", "stash my current changes", "git stash push", ["git", "stash"], .caution),
        r("stashpop", "bring back the stashed changes", "git stash pop", ["git", "stash"], .caution),
        r("gitlog", "show the last 10 commits as a graph", "git log --oneline --graph -n 10", ["git", "log", "history"]),
        r("push", "push the current branch to origin", "git push -u origin HEAD", ["git", "push", "remote"], .caution),
        r("grep", "search for a string in all files recursively", "grep -rn 'TODO' .", ["search", "grep", "text"]),
        r("countlines", "count lines in all swift files", "find . -name '*.swift' -print0 | xargs -0 wc -l", ["count", "lines", "wc"]),
        r("countfiles", "count the files in this directory", "find . -type f | wc -l", ["count", "files"]),
        r("recent", "list the most recently modified files", "ls -lt | head -n 20", ["files", "recent", "ls"]),
        r("hidden", "show hidden files", "ls -la", ["files", "hidden", "ls"]),
        r("dsstore", "delete all .DS_Store files recursively", "find . -name .DS_Store -type f -delete", ["delete", "clean"], .destructive),
        r("localip", "what is my local ip address", "ipconfig getifaddr en0", ["network", "ip"]),
        r("publicip", "show my public ip", "curl -s https://ifconfig.me", ["network", "ip", "internet"]),
        r("pbcopy", "copy the contents of a file to the clipboard", "pbcopy < file.txt", ["clipboard", "copy"]),
        r("download", "download a file from a url", "curl -LO https://example.com/file.zip", ["download", "curl"], .caution),
        r("chmodx", "make a script executable", "chmod +x script.sh", ["permission", "chmod"], .caution),
        r("flushdns", "flush the dns cache", "sudo dscacheutil -flushcache; sudo killall -HUP mDNSResponder", ["dns", "network", "cache"], .caution),
        r("wifiname", "show the name of the wifi network I am on", "ipconfig getsummary en0 | awk -F ' SSID : ' '/ SSID : / {print $2}'", ["wifi", "network"]),
        r("brewup", "update all homebrew packages", "brew update && brew upgrade", ["brew", "update", "install"], .caution),
    ]
}

extension Recipe {
    /// Fixture id stored in `notes`.
    var id: String { notes ?? "" }
}
