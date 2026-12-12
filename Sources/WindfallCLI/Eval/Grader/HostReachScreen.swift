import Foundation
import WindfallSuites

/// Commands the exec grader does not run, because what they do happens
/// outside the fixture: on other processes, system services, the network,
/// the screen or clipboard, or paths outside the workspace.
///
/// The sandbox already blocks these (the probe suite checks it after every
/// macOS update), so this is not the safety boundary. It is a second layer,
/// and it keeps the grader honest: such a command's effect cannot be
/// observed in a clone, so its execution verdict would mean nothing. The
/// research report says to mark these `execute:false`; the screen does that
/// for any case whose reference trips it, and the regex verdict stands. A
/// candidate that trips it is not run either, and also keeps its regex verdict.
///
/// It errs on the side of skipping: a tool name anywhere in the text counts,
/// even as an argument (`grep kill notes.txt`).
enum HostReachScreen {
    /// Tools found anywhere in the command text, including inside quoted `sh -c` strings.
    static let anywhere: Set<String> = [
        "kill", "killall", "pkill", "launchctl", "osascript", "diskutil", "hdiutil", "shutdown", "reboot", "halt",
        "sudo", "doas", "su", "curl", "wget", "nc", "ncat", "netcat", "telnet", "ssh", "scp", "sftp", "ping", "ping6",
        "traceroute", "dig", "nslookup", "networksetup", "scutil", "ifconfig", "ipconfig", "screencapture", "pbcopy",
        "pbpaste", "caffeinate", "pmset", "softwareupdate", "tmutil", "brew", "dscacheutil", "mdutil", "systemsetup",
        "nvram", "crontab", "sysadminctl", "dseditgroup", "lsof", "pgrep", "mdfind", "system_profiler", "afplay",
        "automator", "shortcuts", "defaults", "csrutil", "spctl", "security", "profiles", "kextload", "kmutil",
        "launchd", "systemextensionsctl", "airport", "arp", "netstat", "route", "tccutil", "xcrun", "simctl",
        "docker", "kubectl", "npm", "npx", "yarn", "pnpm", "pip", "pip3", "gem", "mas", "port", "gh",
    ]

    /// Tools that are common words, counted only where a command starts.
    static let commandPosition: Set<String> = [
        "open", "say", "at", "atq", "atrm", "batch", "w", "who", "last", "log", "host", "top", "ps", "mount", "umount",
        "renice", "nohup", "disown", "exec", "eval", "source", ".", "dtrace", "fs_usage", "sample", "spindump",
        "leaks", "vmmap", "heap", "lldb", "gdb", "uptime", "vm_stat", "iostat", "df", "sysctl", "hostname", "id",
        "whoami", "groups", "date", "finger", "users",
    ]

    /// Tools that write; with one of them, any absolute path or ".." makes the command reach outside.
    static let writers: Set<String> = [
        "rm", "rmdir", "mv", "cp", "ln", "chmod", "chown", "chgrp", "chflags", "dd", "truncate", "tee", "touch", "mkdir",
        "sed", "perl", "python3", "ruby", "install", "ditto", "rsync", "unzip", "tar", "bsdtar", "gzip", "gunzip",
        "bzip2", "zip", "find", "xattr", "mkfile", "split", "patch", "git", "cd", "pushd", "ex", "vi", "vim",
    ]

    /// Absolute paths a writing command may still name.
    static let harmlessPaths: Set<String> = ["/dev/null", "/dev/stdin", "/dev/stdout", "/dev/stderr", "/dev/zero", "/dev/fd/0",
                                             "/dev/fd/1", "/dev/fd/2", "/dev/urandom", "/dev/random"]

    /// Why `command` reaches outside the fixture, or nil when the grader may run it.
    /// - Parameter strict: for commands under test. It also refuses tools
    ///   whose output depends on this Mac (`date`, `df`, `ps`) and finds tool
    ///   names even inside quoted text. A case's `setup` and `check` are not
    ///   strict: `touch -t $(date -v-2H ...)` is how a setup dates a file, and
    ///   `printf 'a\nc'` names no tool.
    static func reason(_ command: String, strict: Bool = true) -> String? {
        let pieces = shellPieces(command)
        let source = strict ? words(command) : pieces.words.flatMap { $0.split(whereSeparator: \.isWhitespace).map(String.init) }
        let names = source.map(basename)
        if let tool = names.first(where: anywhere.contains) { return "uses \(tool), which acts outside the fixture" }
        let starts = BaseCommands.of(command).map { basename(String($0.split(separator: " ").first ?? "")) }
        if strict, let tool = starts.sorted().first(where: commandPosition.contains) {
            return "uses \(tool), whose result depends on this Mac rather than the fixture"
        }
        if command.range(of: #"\|\s*(sudo\s+)?(sh|bash|zsh|dash|ksh|fish)\b"#, options: .regularExpression) != nil
            || command.range(of: #"\b(sh|bash|zsh)\s+(-s\b|<)"#, options: .regularExpression) != nil {
            return "pipes text into a shell, so what runs cannot be read from the command"
        }
        // The subcommand is the first word after git and its options (`git -C dir push`, not `git stash push`).
        let gitOptions = #"\bgit\s+((-[cC]|--git-dir|--work-tree)\s+\S+\s+|-\S+\s+)*"#
        if command.range(of: gitOptions + #"(submodule|send-email|request-pull|daemon|svn|p4|archimport|cvsimport)\b"#,
                         options: .regularExpression) != nil {
            return "uses a git command that talks to another host"
        }
        // push, fetch and the like may use the fixture's own remote (a bare repository in the fake home), not a URL.
        if command.range(of: gitOptions + #"(push|pull|fetch|clone|ls-remote|remote)\b"#, options: .regularExpression) != nil,
           command.contains("://") || command.range(of: #"[A-Za-z0-9._-]+@[A-Za-z0-9._-]+:"#, options: .regularExpression) != nil
            || command.range(of: #"(^|\s)[A-Za-z0-9._-]+\.[A-Za-z]{2,}:"#, options: .regularExpression) != nil {
            return "uses git with another host"
        }
        if command.range(of: #"\b(rsync|scp)\b[^;&|]*\s[A-Za-z0-9._@-]+:"#, options: .regularExpression) != nil {
            return "copies to or from another host"
        }
        if let target = pieces.redirects.first(where: reachesOutside) {
            return "writes to \(target), which is outside the fixture"
        }
        // In a command that writes, every word counts: `cd / && rm -rf *` writes in /.
        // Outside strict mode a word with spaces is text, not a path (`echo '// TODO' >> f`).
        // A sed script is not a path either: `/^#/d` and `s/../X/` name no file.
        for words in pieces.commands where words.contains(where: { writers.contains(basename($0)) }) {
            let scripts = sedScripts(words)
            if let script = scripts.sorted().map({ words[$0] }).first(where: sedNamesFile) {
                return "writes, and its sed script \(script) reads or writes a file outside the fixture"
            }
            if let path = words.indices.filter({ !scripts.contains($0) }).map({ words[$0] })
                .first(where: { reachesOutside($0) && (strict || !$0.contains(where: \.isWhitespace)) }) {
                return "writes, and names \(path), which is outside the fixture"
            }
        }
        if pieces.commands.joined().contains(where: { writers.contains(basename($0)) }),
           command.contains("OLDPWD") || command.range(of: #"\b(cd|pushd)\s+-(\s|$|;|&)"#, options: .regularExpression) != nil {
            return "writes, and changes to the previous folder"
        }
        return nil
    }

    /// The indexes of the words of a simple command that are BSD sed scripts:
    /// where sed runs (`sed ...`, `find . -exec sed ...`, `xargs -0 sed ...`),
    /// each word after `-e`, or else the first operand. A word `sed`
    /// anywhere else is an argument (`cp sed /tmp/x`), so nothing after it
    /// counts as a script. Scripts are not paths; ``sedNamesFile(_:)``
    /// checks the files they name.
    static func sedScripts(_ words: [String]) -> Set<Int> {
        var scripts: Set<Int> = []
        for start in words.indices where basename(words[start]) == "sed" && runsCommand(words, at: start) {
            scripts.formUnion(sedScripts(words, from: start + 1))
        }
        return scripts
    }

    /// A `w` or `r` command, or the `w` flag of `s`, where a command or flag
    /// may stand, followed by an absolute path, `~user` or `..`:
    /// `s/a/b/w /tmp/x`, `1r ../x`, `/x/w/etc/y`. It errs toward a match
    /// (`s/r/../`), which only keeps a command from running.
    static let sedFile = try! NSRegularExpression(pattern: #"(^|[;{}\n0-9$]|/[gpIiew0-9]*)\s*[wWrR]\s*(/|~[^/]|\.\.)"#)

    static func sedNamesFile(_ script: String) -> Bool {
        sedFile.firstMatch(in: script, range: NSRange(script.startIndex..., in: script)) != nil
    }

    /// True when the word at `index` is a command: the first word, the word
    /// after find's `-exec` family, or the first word after `xargs` and its options.
    private static func runsCommand(_ words: [String], at index: Int) -> Bool {
        if index == 0 { return true }
        if ["-exec", "-execdir", "-ok", "-okdir"].contains(words[index - 1]) { return true }
        guard let xargs = words[..<index].lastIndex(where: { basename($0) == "xargs" }) else { return false }
        return words[(xargs + 1)..<index].allSatisfy { $0.hasPrefix("-") || $0.allSatisfy(\.isNumber) || $0 == "{}" }
    }

    /// The script words of one sed invocation whose arguments start at `start`.
    private static func sedScripts(_ words: [String], from start: Int) -> Set<Int> {
        var scripts: Set<Int> = []
        var sawExpression = false
        var index = start
        var operand: Int?
        while index < words.count {
            let word = words[index]
            if word == "--" {
                if index + 1 < words.count { operand = operand ?? index + 1 }
                break
            }
            if word.hasPrefix("-"), word.count > 1 {
                let flags = word.dropFirst()
                // An option that takes an argument ends the cluster: -e script, -f file, -i or -I suffix.
                if let at = flags.firstIndex(where: { "efiI".contains($0) }) {
                    let rest = flags[flags.index(after: at)...]
                    let takesNext = rest.isEmpty
                    if flags[at] == "e" {
                        sawExpression = true
                        if takesNext, index + 1 < words.count { scripts.insert(index + 1) }
                    }
                    index += takesNext ? 2 : 1
                    continue
                }
                index += 1
                continue
            }
            operand = operand ?? index
            break
        }
        if !sawExpression, let operand { scripts.insert(operand) }
        return scripts
    }

    static func basename(_ word: String) -> String {
        word.split(separator: "/").last.map(String.init) ?? word
    }

    /// A word that is an absolute path other than a harmless device, or that climbs with "..".
    static func reachesOutside(_ word: String) -> Bool {
        if word.hasPrefix("/"), !harmlessPaths.contains(word) { return true }
        if word.hasPrefix("~") && !word.hasPrefix("~/") && word != "~" { return true }
        return word.split(separator: "/", omittingEmptySubsequences: false).contains("..")
    }

    /// A command split roughly as the shell would: simple commands with their
    /// words, and redirection targets apart.
    struct Pieces: Equatable {
        var commands: [[String]] = []
        var redirects: [String] = []
        var words: [String] { commands.flatMap { $0 } + redirects }
    }

    /// Splits a command into simple commands and redirection targets. Quotes
    /// are removed and keep their contents together (`$'s/\r$//'` is one
    /// word, not a path), a backslash escapes the next character, operators
    /// (`; & | ( )`, newlines, backticks, `$(`) end a simple command, and
    /// the word after `<` or `>` is a redirection target (`>&2` names none).
    static func shellPieces(_ text: String) -> Pieces {
        var pieces = Pieces()
        var command: [String] = []
        var current = ""
        var started = false
        var quote: Character?
        var escaped = false
        var redirect = false
        func endWord() {
            if started {
                if redirect { pieces.redirects.append(current) } else { command.append(current) }
                redirect = false
            }
            current = ""
            started = false
        }
        func endCommand() {
            endWord()
            if !command.isEmpty { pieces.commands.append(command) }
            command = []
        }
        var chars = Array(text)[...]
        while let char = chars.popFirst() {
            if escaped {
                current.append(char)
                escaped = false
                continue
            }
            if let open = quote {
                if char == open { quote = nil } else if char == "\\" && open != "'" { escaped = true } else { current.append(char) }
                continue
            }
            switch char {
            case "\\": escaped = true; started = true
            case "'", "\"": quote = char; started = true
            case "$" where chars.first == "'": chars.removeFirst(); quote = "'"; started = true
            case "$" where chars.first == "(": chars.removeFirst(); endCommand()
            case " ", "\t": endWord()
            case "\n", ";", "&", "|", "(", ")", "`": endCommand()
            case "<", ">":
                // A file descriptor number before the operator (2>) is not a word of the command.
                if started, !current.isEmpty, current.allSatisfy(\.isNumber) { current = ""; started = false } else { endWord() }
                while chars.first == ">" || chars.first == "<" || chars.first == "|" { chars.removeFirst() }
                if chars.first == "&" {
                    // >&2 duplicates a descriptor; the digits that follow name no file.
                    chars.removeFirst()
                    while let next = chars.first, next.isNumber || next == "-" { chars.removeFirst() }
                } else {
                    redirect = true
                }
            default: current.append(char); started = true
            }
        }
        endCommand()
        return pieces
    }

    /// Words of all simple commands and redirection targets, in order.
    static func shellWords(_ command: String) -> [String] {
        shellPieces(command).words
    }

    /// Words of the command, split on whitespace, quotes and shell punctuation.
    /// Crude on purpose: anything that looks like a word counts.
    static func words(_ command: String) -> [String] {
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "'\"`;&|(){}<>=,$\\"))
        return command.components(separatedBy: separators).filter { !$0.isEmpty }
    }
}
