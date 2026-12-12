import Foundation
import WindfallKit

/// The commands `wf ?` may offer to run again to read their output, when
/// windfall did not capture it: a short list of read-only commands, written
/// as one simple command, that the risk classifier also rates safe.
///
/// Anything with shell syntax beyond words and quotes (pipes, redirects,
/// `;`, `&&`, `$(...)`, variables) is refused, and so are the forms of an
/// allowed command that change something (`git branch NAME`, `find -delete`).
enum RerunAllowlist {
    /// Commands that only read, whatever their arguments, apart from `refusedArguments`.
    static let readers: Set<String> = [
        "ls", "pwd", "df", "du", "ps", "lsof", "uptime", "whoami", "id", "uname", "sw_vers", "date",
        "which", "whereis", "file", "stat", "wc", "head", "tail", "cat", "tree", "find", "grep", "rg",
        "ifconfig", "netstat", "mdfind", "mdls", "groups", "last", "w", "who", "vm_stat", "iostat",
    ]

    /// git subcommands that only read. `branch`, `tag`, `remote`, `stash` and
    /// `reflog` are allowed only in their listing forms, see `gitListingOnly`.
    static let gitReaders: Set<String> = [
        "status", "log", "diff", "show", "branch", "tag", "remote", "stash", "describe", "rev-parse",
        "blame", "shortlog", "ls-files", "reflog", "worktree",
    ]

    /// Other tools, with the subcommands that only read.
    static let subcommandReaders: [String: Set<String>] = [
        "brew": ["list", "ls", "info", "outdated", "deps", "leaves", "config"],
        "npm": ["ls", "list", "outdated", "view", "config"],
        "pip": ["list", "show", "freeze"],
        "pip3": ["list", "show", "freeze"],
        "diskutil": ["list", "info"],
        "launchctl": ["list", "print"],
        "defaults": ["read"],
        "pmset": ["-g"],
        "docker": ["ps", "images", "logs", "inspect", "version"],
    ]

    /// Arguments that make an allowed command write or run something.
    static let refusedArguments: Set<String> = [
        "-delete", "-exec", "-execdir", "-ok", "-okdir", "-fprint", "-fprint0", "-fprintf", "-fls",
    ]

    /// Characters that mean more than one simple command, a redirect or an expansion.
    static let shellSyntax = CharacterSet(charactersIn: ";&|<>$`(){}!\n\r\\")

    /// True when `command` may be run again without changing anything.
    static func allows(_ command: String, classifier: any RiskClassifying) -> Bool {
        let trimmed = command.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.rangeOfCharacter(from: shellSyntax) == nil,
              let words = words(trimmed), let first = words.first else { return false }
        guard words.allSatisfy({ !refusedArguments.contains($0) && !$0.hasPrefix("--output") }) else { return false }
        let rest = Array(words.dropFirst())
        guard !keepsRunning(first, rest) else { return false }
        let shapeIsReadOnly: Bool
        if first == "git" {
            shapeIsReadOnly = gitReadOnly(rest)
        } else if let subcommands = subcommandReaders[first] {
            shapeIsReadOnly = rest.first.map(subcommands.contains) ?? false
        } else {
            shapeIsReadOnly = readers.contains(first)
        }
        return shapeIsReadOnly && classifier.assess(trimmed).level == .safe
    }

    /// True for the forms that keep printing until stopped, which a rerun
    /// would only cut off at its time limit: `tail -f`, `docker logs -f`, and
    /// an interval for `iostat`, `vm_stat`, `netstat -w` or `lsof -r`.
    static func keepsRunning(_ command: String, _ args: [String]) -> Bool {
        let shortFlags = args.filter { $0.hasPrefix("-") && !$0.hasPrefix("--") }.map { $0.dropFirst() }
        let interval = args.contains { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
        switch command {
        case "tail":
            return args.contains("--follow") || args.contains { $0.hasPrefix("--follow=") }
                || shortFlags.contains { $0.contains("f") || $0.contains("F") }
        case "docker":
            guard args.first == "logs" else { return false }
            return args.contains("--follow") || shortFlags.contains { $0.contains("f") }
        case "iostat", "vm_stat":
            return interval || args.contains("-w")
        case "netstat":
            return args.contains("-w") || interval
        case "lsof":
            return args.contains { $0.hasPrefix("-r") || $0.hasPrefix("+r") }
        default:
            return false
        }
    }

    /// True for a read-only git command line (the words after `git`).
    static func gitReadOnly(_ words: [String]) -> Bool {
        guard let sub = words.first, gitReaders.contains(sub) else { return false }
        let args = Array(words.dropFirst())
        switch sub {
        case "branch":
            let changing: Set<String> = ["-d", "-D", "-m", "-M", "-c", "-C", "-f", "--delete", "--move", "--copy",
                                         "--force", "--edit-description", "-u", "--set-upstream-to", "--unset-upstream", "-t", "--track"]
            // Listing only: flags and no names, or `--list PATTERN`.
            return args.first == "--list" || args.first == "-l"
                || args.allSatisfy { $0.hasPrefix("-") && !changing.contains($0) }
        case "tag":
            return args.isEmpty || ["-l", "--list", "-n"].contains(args[0])
        case "remote":
            return args.isEmpty || args == ["-v"] || args == ["--verbose"]
        case "stash":
            return args.first == "list" || args.first == "show"
        case "reflog":
            return args.isEmpty || args.first == "show" || args.allSatisfy { $0.hasPrefix("-") }
        case "worktree":
            return args.first == "list"
        default:
            return true
        }
    }

    /// The words of a simple command line, with quotes removed. Nil when a quote is not closed.
    static func words(_ line: String) -> [String]? {
        var words: [String] = []
        var current = ""
        var quote: Character?
        var inWord = false
        for character in line.unicodeScalars.map(Character.init) {
            if let open = quote {
                if character == open { quote = nil } else { current.append(character) }
            } else if character == "'" || character == "\"" {
                quote = character
                inWord = true
            } else if character == " " || character == "\t" {
                if inWord { words.append(current) }
                current = ""
                inWord = false
            } else {
                current.append(character)
                inWord = true
            }
        }
        guard quote == nil else { return nil }
        if inWord { words.append(current) }
        return words
    }
}
