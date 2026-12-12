// Concept groups for query expansion. A query term pulls in the other
// members of every group it belongs to, at reduced weight.

/// Synonym and concept expansion for macOS terminal vocabulary.
public enum Synonyms {
    /// Multi-word phrases rewritten to a single concept word before tokenizing.
    static let phrases: [(String, String)] = [
        ("how many", " count "),
        ("how much space", " size disk "),
        ("how big", " size "),
        ("take up", " size "),
        ("taking up", " size "),
        ("listening on", " listen "),
        ("ip address", " ip "),
        ("wi-fi", " wifi "),
        ("wi fi", " wifi "),
        ("hard drive", " disk "),
        ("free space", " df disk free "),
        ("space left", " df disk free "),
        ("disk usage", " du disk usage "),
        ("disk space", " disk space df "),
        ("last commit", " last commit "),
        ("dot files", " dotfiles "),
        ("dot-files", " dotfiles "),
        ("home brew", " homebrew "),
        ("line count", " count line "),
        ("word count", " count word "),
        ("set up", " setup "),
        ("log in", " login "),
        ("sign in", " login "),
        ("shut down", " shutdown "),
        ("clean up", " clean "),
        ("look for", " search "),
        ("look up", " lookup "),
        ("find out", " show "),
        ("ram usage", " memory "),
        ("cpu usage", " cpu "),
    ]

    /// Concept groups. Words are stemmed when the table loads, so any
    /// inflection may be listed.
    static let groups: [[String]] = [
        // Size and amount
        ["big", "large", "huge", "size", "bigger", "larger", "heavy", "giant", "massive", "fat"],
        ["small", "tiny", "little", "smaller", "minimal"],
        ["count", "number", "total", "tally", "wc", "amount"],
        ["empty", "blank", "zero"],
        // File operations
        ["delete", "remove", "erase", "rm", "clean", "purge", "wipe", "unlink", "rmdir", "trash", "del"],
        ["compress", "zip", "archive", "tar", "gzip", "gz", "bzip2", "xz", "pack", "tarball"],
        ["extract", "unzip", "untar", "decompress", "unpack", "unarchive", "expand"],
        ["rename", "move", "mv", "relocate"],
        ["copy", "cp", "duplicate", "clone", "ditto"],
        ["file", "document", "files"],
        ["folder", "directory", "dir", "subfolder", "subdirectory", "folders"],
        ["create", "make", "new", "mkdir", "touch", "add"],
        ["edit", "modify", "alter", "change", "update"],
        ["replace", "substitute", "sed", "swap"],
        ["hidden", "dotfile", "dotfiles", "invisible", "dot"],
        ["extension", "suffix", "ext", "type", "kind"],
        ["tree", "recursive", "recursively", "nested", "subfolders"],
        ["symlink", "link", "ln", "symbolic", "shortcut"],
        ["temp", "tmp", "temporary", "cache", "scratch"],
        ["permission", "chmod", "executable", "perm", "mode", "access", "rights", "readonly"],
        ["owner", "chown", "ownership", "group"],
        ["quarantine", "xattr", "attribute", "gatekeeper"],
        ["trash", "bin", "recycle"],
        ["timestamp", "mtime", "modified", "touch"],
        // Searching and showing
        ["search", "find", "locate", "grep", "look", "lookup", "seek", "rg", "mdfind"],
        ["show", "list", "display", "print", "view", "see", "ls", "output", "cat"],
        ["text", "string", "word", "content", "contain", "pattern", "match"],
        ["sort", "order", "rank", "arrange"],
        ["unique", "distinct", "dedupe", "uniq", "duplicate"],
        ["head", "first", "top", "beginning"],
        ["tail", "last", "end", "bottom"],
        ["line", "lines", "row"],
        ["newest", "recent", "latest", "modified", "new", "recently"],
        ["oldest", "old", "stale", "ancient"],
        ["date", "time", "today", "yesterday", "day", "week", "month", "hour", "minute", "ago"],
        ["watch", "monitor", "live", "realtime", "follow", "stream"],
        ["spotlight", "mdfind", "mdutil", "index"],
        // Processes
        ["process", "pid", "program", "app", "application", "running", "proc", "task", "daemon", "ps"],
        ["kill", "stop", "terminate", "quit", "end", "pkill", "killall", "halt", "force"],
        ["open", "launch", "start", "run", "execute"],
        ["port", "listen", "socket", "bound", "lsof", "bind"],
        ["memory", "ram", "mem", "swap"],
        ["cpu", "processor", "load", "core"],
        ["top", "htop", "activity", "busy", "hog"],
        ["battery", "power", "charge", "pmset"],
        ["sleep", "caffeinate", "awake", "insomnia"],
        ["cron", "schedule", "launchd", "periodic", "recurring", "launchctl"],
        // Disk
        ["disk", "space", "usage", "storage", "du", "df", "capacity", "free"],
        ["mount", "volume", "drive", "unmount", "eject", "diskutil", "usb"],
        // Network
        ["network", "wifi", "ip", "internet", "ethernet", "connection", "online", "lan", "networking"],
        ["ip", "address", "ipconfig", "ifconfig", "localip", "public"],
        ["dns", "resolve", "nslookup", "dig", "host", "domain"],
        ["ping", "reachable", "latency", "reach"],
        ["wifi", "airport", "ssid", "wireless", "networksetup"],
        ["download", "fetch", "curl", "wget", "grab", "retrieve"],
        ["upload", "transfer", "scp", "rsync", "send"],
        ["ssh", "remote", "server", "connect", "login"],
        ["http", "request", "api", "endpoint", "header", "url"],
        ["hostname", "computer", "machine", "name"],
        ["proxy", "vpn", "tunnel"],
        // Clipboard and media
        ["clipboard", "copy", "paste", "pbcopy", "pbpaste"],
        ["image", "picture", "photo", "png", "jpg", "jpeg", "heic", "sips"],
        ["video", "movie", "mp4", "mov", "ffmpeg"],
        ["audio", "sound", "mp3", "volume"],
        ["screenshot", "screencapture", "capture", "screen"],
        ["speak", "say", "voice"],
        ["pdf", "document"],
        // Shell and system
        ["environment", "env", "variable", "var", "export", "path"],
        ["path", "which", "location", "where", "whereis"],
        ["install", "brew", "homebrew", "package", "formula", "cask"],
        ["uninstall", "remove"],
        ["update", "upgrade", "outdated", "latest"],
        ["user", "whoami", "account", "username"],
        ["sudo", "admin", "root", "superuser"],
        ["alias", "shortcut", "function"],
        ["shell", "zsh", "bash", "terminal", "zshrc", "profile"],
        ["history", "previous", "earlier", "fc"],
        ["mac", "macos", "osx", "system", "os", "version", "sw_vers"],
        ["defaults", "preference", "setting", "config", "configuration", "plist"],
        ["finder", "reveal"],
        ["log", "logs", "syslog", "console", "journal"],
        ["error", "fail", "failure", "crash", "bug", "broken"],
        ["hash", "checksum", "md5", "sha", "shasum", "sha256", "digest"],
        ["encrypt", "decrypt", "password", "secret", "openssl", "gpg", "key"],
        ["base64", "encode", "decode"],
        ["json", "jq", "parse", "pretty"],
        ["csv", "column", "field", "awk", "cut"],
        ["restart", "reboot", "shutdown"],
        // Languages and tools
        ["python", "pip", "python3", "venv", "virtualenv"],
        ["node", "npm", "javascript", "yarn", "pnpm", "npx"],
        ["docker", "container", "image", "compose"],
        // Git
        ["git", "repo", "repository"],
        ["undo", "revert", "reset", "rollback", "restore", "uncommit", "back"],
        ["commit", "checkin", "save", "snapshot"],
        ["branch", "checkout", "switch"],
        ["stash", "shelve", "park", "wip"],
        ["remote", "origin", "upstream"],
        ["push", "publish", "upload"],
        ["pull", "sync", "update"],
        ["merge", "combine", "integrate"],
        ["rebase", "replay", "squash"],
        ["log", "history", "commits", "graph"],
        ["diff", "difference", "change", "compare", "changes"],
        ["status", "state", "dirty"],
        ["tag", "release", "version"],
        ["ignore", "gitignore", "exclude", "skip", "except"],
        ["blame", "author", "contributor", "annotate"],
        ["keep", "preserve", "retain", "soft"],
        ["discard", "throw", "drop", "abandon", "hard"],
        ["stage", "staged", "index", "add", "cached"],
        ["untracked", "unstaged", "uncommitted"],
        ["amend", "fix", "edit", "reword"],
        ["cherry", "pick", "cherrypick"],
    ]

    /// Stemmed term to the stemmed members of every group it belongs to.
    static let expansions: [String: [String]] = {
        var map: [String: Set<String>] = [:]
        for group in groups {
            let stems = Set(group.flatMap { Tokenizer.words($0) }.map(Stemmer.stem))
            for s in stems {
                map[s, default: []].formUnion(stems.subtracting([s]))
            }
        }
        return map.mapValues { $0.sorted() }
    }()

    /// Number of concept groups in the table.
    public static var groupCount: Int { groups.count }

    /// Related stems for a stemmed term, excluding the term itself.
    public static func related(to stem: String) -> [String] {
        expansions[stem] ?? []
    }

    /// Phrases split into words, keyed by their first word.
    static let phraseIndex: [String: [(words: [String], replacement: [String])]] = {
        var index: [String: [(words: [String], replacement: [String])]] = [:]
        for (phrase, replacement) in phrases {
            let w = Tokenizer.words(phrase)
            guard let first = w.first else { continue }
            index[first, default: []].append((w, Tokenizer.words(replacement)))
        }
        // Longest phrase first so "how much space" wins over shorter ones.
        return index.mapValues { $0.sorted { $0.words.count > $1.words.count } }
    }()

    /// Replaces known multi-word phrases in a word list with concept words.
    static func rewritePhrases(_ words: [String]) -> [String] {
        var out: [String] = []
        out.reserveCapacity(words.count)
        var i = 0
        outer: while i < words.count {
            if let candidates = phraseIndex[words[i]] {
                for c in candidates where i + c.words.count <= words.count
                    && words[i..<(i + c.words.count)].elementsEqual(c.words) {
                    out.append(contentsOf: c.replacement)
                    i += c.words.count
                    continue outer
                }
            }
            out.append(words[i])
            i += 1
        }
        return out
    }
}
