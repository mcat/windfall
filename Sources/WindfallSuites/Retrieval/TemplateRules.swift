// Per-command knowledge the template normalizer needs: which tools have
// subcommands, which take single-dash long options, and which short options
// take a value (so `-k2,2nr` is `-k` and not `-k -n -r`).

enum TemplateRules {
    /// Wrappers that are dropped, so `sudo pmset ...` has the template of `pmset ...`.
    /// The value letters are options of the wrapper that take the next word.
    static let wrappers: [String: Set<Character>] = [
        "sudo": Set("ugpCrtUDRTh"), "doas": Set("uC"), "env": Set("uPS"), "command": [], "builtin": [],
        "nohup": [], "exec": Set("a"), "noglob": [], "nocorrect": [], "time": [], "nice": Set("n"),
    ]

    /// Tools whose first operand is a subcommand that is part of the template.
    static let subcommandTools: Set<String> = [
        "git", "brew", "docker", "podman", "launchctl", "diskutil", "tmutil", "defaults", "security", "xcrun",
        "swift", "npm", "pnpm", "yarn", "pip", "pip3", "cargo", "go", "gh", "kubectl", "hdiutil", "fdesetup",
        "csrutil", "ipconfig", "route", "log", "openssl", "simctl", "port", "mdutil", "pmset",
    ]

    /// Subcommands with their own verbs, e.g. `git stash pop` or `brew services list`.
    static let twoLevel: [String: Set<String>] = [
        "git": ["stash", "remote", "worktree", "submodule", "reflog", "notes", "bisect"],
        "brew": ["services"],
        "docker": ["compose", "container", "image", "volume", "network", "system", "builder"],
        "podman": ["compose", "container", "image", "volume", "network", "system"],
        "diskutil": ["apfs", "image", "cs", "appleRAID"],
        "xcrun": ["simctl", "devicectl"],
    ]

    /// Options before the subcommand that take the next word.
    static let globalValueOptions: [String: Set<String>] = [
        "git": ["-C", "-c", "--git-dir", "--work-tree", "--namespace", "--config-env"],
        "xcrun": ["--sdk", "-sdk", "--toolchain", "-toolchain"],
        "docker": ["--context", "-c", "-H", "--host", "--config", "-l", "--log-level"],
    ]

    /// Tools whose options are words after a single dash, kept whole: `find -name`, `top -stats`.
    static let singleDashLong: Set<String> = [
        "find", "mdfind", "mdls", "sips", "plutil", "networksetup", "textutil", "openssl", "top", "osascript",
        "dscacheutil", "security", "hdiutil", "pkgutil", "systemsetup", "lipo", "otool", "xcodebuild",
        "ffmpeg", "java", "tmutil", "scutil", "screencapture", "qlmanage", "installer", "defaults",
    ]

    /// Tools that take options starting with `+`, such as `dig +short` and `lsof +D`.
    static let plusOptions: Set<String> = ["dig", "lsof"]

    /// Tools whose `-NAME` words are signal names, such as `kill -HUP`.
    static let signalTools: Set<String> = ["kill", "killall", "pkill"]

    /// Short options that take a value; the rest of a cluster after one of these is the value.
    static let valueLetters: [String: Set<Character>] = [
        "sort": Set("kotST"), "cut": Set("bcdf"), "head": Set("nc"), "tail": Set("nc"),
        "grep": Set("efmABCDd"), "egrep": Set("efmABCDd"), "fgrep": Set("efmABCDd"), "du": Set("dtBI"),
        "lsof": Set("cdgipsu"), "ps": Set("oOpUugtGM"), "awk": Set("Fvf"), "tar": Set("fCbIsTX"),
        "xargs": Set("EIJLnPRSs"), "ssh-keygen": Set("abCDEfFIJjKmNnOPrSstVwYzZ"),
        "ssh": Set("bcDEeFIiJLlmOopQRSWw"), "scp": Set("cFiJloPS"), "rsync": Set("eT"),
        "curl": Set("oXdFTHAeEKmruUwxyYzbcDQ"), "nc": Set("GipswX"), "ping": Set("ciSWtmpIgGhlT"),
        "traceroute": Set("mwqpfs"), "zip": Set("bnOPst"), "unzip": Set("dx"), "split": Set("bl"),
        "shasum": Set("a"), "md5": Set("s"), "sed": Set("ef"), "jq": Set("f"), "column": Set("sc"),
        "diff": Set("CDFILSUWXx"), "stat": Set("ft"), "date": Set("frvzI"), "kill": Set("s"),
        "killall": Set("sugtUGPFcj"), "pkill": Set("sugtUGPFcj"), "pgrep": Set("sugtUGPFcj"),
        "caffeinate": Set("tw"), "say": Set("voafr"), "mkdir": Set("m"), "gzip": Set("S"), "gunzip": Set("S"),
        "base64": Set("iob"), "uniq": Set("fs"), "fd": Set("edtEjxXS"), "rg": Set("gtTABCmMjrfe"),
        "git": Set("mFSGLOC"), "find": [], "comm": [], "xattr": Set("w"), "ditto": [],
    ]
}
