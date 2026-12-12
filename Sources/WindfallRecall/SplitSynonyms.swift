// Roadmap item 13: the synonym table with conflated intents split apart.
// Used only when BM25Retriever.Parameters.splitSynonymGroups is on
// (HarnessFeatures.splitSynonymGroups). With it off, `Synonyms.expansions`
// is used exactly as before.

extension Synonyms {
    /// The kill group, split three ways. "quit" and "force" no longer pull in
    /// each other's recipes, so "quit xcode" can find the graceful
    /// `osascript` recipe instead of only `killall -9` ones. "end" leaves the
    /// group: it means the end of a file far more often (see `senses`).
    static let killGroups: [[String]] = [
        ["kill", "stop", "terminate", "pkill", "killall", "halt"],
        // Graceful: let the app save its work.
        ["quit", "close", "exit"],
        // Forced: SIGKILL, kill -9.
        ["force", "forcibly", "sigkill"],
    ]

    /// Words that sit in more than one group, each mapped to an anchor word
    /// of the one group it keeps. The word is taken out of every other group,
    /// so it neither expands into them nor is reached from them. An empty
    /// anchor takes the word out of every group: these are pieces the
    /// tokenizer cuts from words like "mp3", "mp4" and "md5", which would
    /// otherwise tie "mp4" to audio and ".md" files to checksums. Numbers
    /// never expand either (see `splitGroupStems`).
    ///
    /// Keys and anchors are stemmed when the table loads, so "modified" and
    /// "modify" are one entry, as are "cache" and "cached".
    static let senses: [String: String] = [
        // Named in the research (section 3.2).
        "end": "tail",             // the end of a file, not ending a process
        "top": "beginning",        // "top 10", the first lines; not the top command
        "remote": "origin",        // a git remote; "server" still reaches ssh
        "update": "upgrade",       // update software; not edit, not git pull
        "image": "picture",        // a photo; "disk" and "docker" carry the other senses
        "volume": "unmount",       // a mounted volume; not sound volume
        "trash": "recycle",        // the Trash; never rm
        // Found by reading the table.
        "add": "mkdir",            // create; "stage" carries git add
        "cache": "tmp",            // a cache folder; not git diff --cached
        "change": "difference",    // what changed; not edit
        "commit": "checkin",       // to commit; "log" and "history" reach git log
        "copy": "cp",              // copy files; "clipboard" carries pbcopy
        "document": "file",        // a file; not pdf
        "duplicate": "dedupe",     // duplicates; not a copy
        "edit": "alter",           // edit text; not amend
        "history": "fc",           // shell history
        "index": "mdutil",         // the Spotlight index; not the git index
        "ip": "ipconfig",          // an IP address
        "latest": "newest",        // the newest; not an upgrade
        "log": "syslog",           // log files; "git" reaches git log
        "mdfind": "mdutil",        // Spotlight; "search" words keep find and grep
        "modified": "mtime",       // modification time; not edit
        "move": "mv",              // move files; not a .mov video
        "new": "mkdir",            // create something new
        "path": "whereis",         // where a file or command is; not $PATH
        "remove": "erase",         // delete; not uninstall
        "running": "pid",          // running processes; not run a command
        "shortcut": "symlink",     // a link; not a shell alias
        "subfolders": "recursive", // including subfolders
        "swap": "ram",             // swap memory; not swapping text
        "touch": "mtime",          // last touched; not create
        "upload": "scp",           // upload a file; not git push
        "version": "macos",        // the OS version; not a git tag
        "wifi": "ssid",            // the Wi-Fi network
        "wipe": "erase",           // wipe is delete; not git wip
        "mp": "",
        "md": "",
    ]

    /// The stemmed `senses`: stem to the stem of its anchor, or empty for none.
    static let senseStems: [String: String] = {
        var out: [String: String] = [:]
        for (word, anchor) in senses {
            out[stem(word)] = anchor.isEmpty ? "" : stem(anchor)
        }
        return out
    }()

    /// The concept groups as stem sets, with the kill group split, every
    /// ambiguous stem left only in its chosen group, and numbers removed:
    /// "3" from "mp3" and "python3" would tie "top 3" to audio and Python.
    static let splitGroupStems: [Set<String>] = {
        var raw: [[String]] = []
        for group in groups {
            if group.first == "kill" { raw += killGroups } else { raw.append(group) }
        }
        return raw.map { group in
            let stems = Set(group.flatMap { Tokenizer.words($0) }.map(Stemmer.stem))
            return stems.filter { s in
                if s.allSatisfy(\.isNumber) { return false }
                guard let anchor = senseStems[s] else { return true }
                return !anchor.isEmpty && stems.contains(anchor)
            }
        }
    }()

    /// Stemmed term to the other stems of its one group.
    static let splitExpansions: [String: [String]] = {
        var map: [String: Set<String>] = [:]
        for stems in splitGroupStems {
            for s in stems {
                map[s, default: []].formUnion(stems.subtracting([s]))
            }
        }
        return map.mapValues { $0.sorted() }
    }()

    /// Related stems for a stemmed term, from the split table when `splitGroups` is on.
    public static func related(to stem: String, splitGroups: Bool) -> [String] {
        splitGroups ? (splitExpansions[stem] ?? []) : related(to: stem)
    }

    /// The stem of a single word, as the index stores it.
    private static func stem(_ word: String) -> String {
        Tokenizer.words(word).first.map(Stemmer.stem) ?? word
    }
}
