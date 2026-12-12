import Foundation
import WindfallKit

// GNU-only options that fail on the macOS BSD userland.
//
// Verified on this machine (macOS 27.2, Darwin 27.2.0) with `man -P cat <cmd>`
// and by running the system binary in /bin or /usr/bin directly:
//   du --max-depth   fails: "unrecognized option"; man lists -d depth.
//   stat -c          fails: "illegal option -- c"; man lists -f format.
//   sed -i SCRIPT    fails: BSD -i takes the next word as the backup suffix.
//   find -printf     fails: "unknown primary or operator".
//   date -d          fails: "illegal option -- d"; man lists -j -f and -v.
//   grep -P          fails: "invalid option -- P" (BSD grep 2.6.0).
//   cp --parents     fails: "illegal option -- -".
//   head -n -N       fails: "illegal line count -- -1".
//   zip              man synopsis puts the zipfile before the file list.
//   top -p N, -b     fail: macOS top uses -pid N, and -l N for batch samples.
//   ps --sort        fails: "illegal option -- -"; BSD ps has no long options.
//   netstat -tulpn   exits 0 but prints nothing useful: -p takes a protocol on BSD.
// Verified as supported, so there is deliberately no rule for them:
//   ls --color, xargs -r, base64 -w, timeout (/usr/bin/timeout), readlink -f, sort -h.

enum BSDCompatibilityRules {
    /// True when the BSD rules apply to `argv`: the binary that would run is in a
    /// system folder, or it is not found (the PATH check reports that), or the
    /// command is zip, whose rule is about Info-ZIP's own argument order. A GNU
    /// tool found first on `searchPath`, such as Homebrew's gnubin `sed`, takes
    /// its GNU options, so the rules would flag a correct command. The linter
    /// asks this only with `flagTable` on (roadmap item 16), which resolves the
    /// binary the same way, so the switch-off path is unchanged.
    static func applies(to argv: [String], searchPath: [String]) -> Bool {
        guard let first = argv.first else { return false }
        if CommandWords.baseName(first) == "zip" { return true }
        guard let binary = ManPageLocator.binary(for: first, searchPath: searchPath) else { return true }
        return ManPageLocator.systemBinaryFolders.contains((binary as NSString).deletingLastPathComponent)
    }

    /// Issues for one unwrapped command, `argv[0]` being the command word.
    static func check(_ argv: [String]) -> [ValidationIssue] {
        guard let first = argv.first else { return [] }
        let name = CommandWords.baseName(first)
        let args = Array(argv.dropFirst())
        switch name {
        case "du": return du(args)
        case "stat": return stat(args)
        case "sed": return sed(args)
        case "find": return find(args)
        case "date": return date(args)
        case "grep", "egrep", "fgrep": return grep(args)
        case "cp": return cp(args)
        case "head": return head(args)
        case "zip": return zip(args)
        case "top": return top(args)
        case "ps": return ps(args)
        case "netstat": return netstat(args)
        default: return []
        }
    }

    private static func error(_ message: String, _ fix: String) -> [ValidationIssue] {
        [ValidationIssue(severity: .error, message: message, fixHint: fix)]
    }

    private static func du(_ args: [String]) -> [ValidationIssue] {
        guard let index = args.firstIndex(where: { $0 == "--max-depth" || $0.hasPrefix("--max-depth=") }) else { return [] }
        let word = args[index]
        var depth = "N"
        if let eq = word.firstIndex(of: "=") {
            depth = String(word[word.index(after: eq)...])
        } else if index + 1 < args.count {
            depth = args[index + 1]
        }
        return error("du on macOS has no --max-depth option", "use du -d \(depth) instead of --max-depth")
    }

    private static func stat(_ args: [String]) -> [ValidationIssue] {
        let scan = ArgumentScanner(args, valueLetters: Set("ft"))
        guard scan.has("c") || scan.has("--format") || scan.has("--printf") else { return [] }
        return error("stat on macOS has no -c or --format option",
                     "use stat -f FORMAT with BSD codes, e.g. stat -f '%z' FILE for size, '%m' for mtime, '%N' for name")
    }

    private static func sed(_ args: [String]) -> [ValidationIssue] {
        if args.contains(where: { $0 == "--in-place" || $0.hasPrefix("--in-place=") }) {
            return error("sed on macOS has no --in-place option", "use sed -i '' 'SCRIPT' FILE")
        }
        var index = 0
        while index < args.count {
            let word = args[index]
            index += 1
            if word == "--" { break }
            guard word.hasPrefix("-"), !word.hasPrefix("--"), word.count > 1 else { continue }
            let letters = Array(word.dropFirst())
            for (offset, letter) in letters.enumerated() {
                if letter == "e" || letter == "f" {
                    if offset == letters.count - 1 { index += 1 }
                    break
                }
                guard letter == "i" else { continue }
                if offset < letters.count - 1 { break } // -i.bak: suffix attached
                let suffix = index < args.count ? args[index] : nil
                if let suffix, suffix.isEmpty || suffix.hasPrefix(".") {
                    index += 1
                    break
                }
                return error("BSD sed -i takes the next word as a backup suffix, so \(suffix.map { "'\($0)'" } ?? "the script") is not run as the script",
                             "use sed -i '' 'SCRIPT' FILE (an empty suffix) on macOS")
            }
        }
        return []
    }

    private static func find(_ args: [String]) -> [ValidationIssue] {
        guard args.contains(where: { $0 == "-printf" || $0 == "-fprintf" }) else { return [] }
        return error("find on macOS has no -printf",
                     "use find ... -exec stat -f '%N %z' {} + (stat -f takes the format) or -print0 | xargs -0 stat -f FORMAT")
    }

    private static func date(_ args: [String]) -> [ValidationIssue] {
        let usesD = args.contains(where: { $0 == "--date" || $0.hasPrefix("--date=") })
            || args.contains(where: { $0.range(of: #"^-[jnRu]*d"#, options: .regularExpression) != nil })
        guard usesD else { return [] }
        return error("date on macOS has no -d option for parsing dates",
                     "use date -j -f '%Y-%m-%d' '2024-01-31' '+%s' to parse a date, or date -v-1d for relative dates")
    }

    private static func grep(_ args: [String]) -> [ValidationIssue] {
        let scan = ArgumentScanner(args, valueLetters: Set("efmABCdD"),
                                   valueLongs: ["--regexp", "--file", "--max-count", "--context"],
                                   stopAtFirstPositional: true)
        guard scan.has("P") || scan.has("--perl-regexp") else { return [] }
        return error("grep on macOS has no -P (Perl regex) option",
                     "use grep -E and write \\d as [0-9] and \\s as [[:space:]]; lookarounds are not supported")
    }

    private static func cp(_ args: [String]) -> [ValidationIssue] {
        guard args.contains("--parents") else { return [] }
        return error("cp on macOS has no --parents option", "use rsync -R SRC DEST to keep the source path")
    }

    private static func head(_ args: [String]) -> [ValidationIssue] {
        let scan = ArgumentScanner(args, valueLetters: Set("nc"), valueLongs: ["--lines", "--bytes"])
        let counts = (scan.shortValues["n"] ?? []) + (scan.shortValues["c"] ?? [])
            + (scan.longValues["--lines"] ?? []) + (scan.longValues["--bytes"] ?? [])
        guard counts.contains(where: { $0.hasPrefix("-") }) else { return [] }
        return error("head on macOS does not take a negative count",
                     "to drop the last N lines use tail -r FILE | tail -n +(N+1) | tail -r, e.g. N=1: sed '$d' FILE")
    }

    private static func zip(_ args: [String]) -> [ValidationIssue] {
        var positionals: [String] = []
        var index = 0
        while index < args.count {
            let word = args[index]
            index += 1
            if word == "-x" || word == "-i" || word == "-x@" || word == "-i@" { break }
            if ["-b", "-n", "-t", "-tt", "-O", "--out", "-P", "--password", "-s", "--split-size", "-Z",
                "--compression-method"].contains(word) { index += 1; continue }
            if word.hasPrefix("-"), word != "-" { continue }
            positionals.append(word)
        }
        guard let archive = positionals.first, positionals.count >= 2, !archive.lowercased().hasSuffix(".zip"),
              let named = positionals.dropFirst().first(where: { $0.lowercased().hasSuffix(".zip") }) else { return [] }
        return error("zip takes the archive name first, then the files to add",
                     "use zip -r \(named) \(archive)")
    }

    private static func top(_ args: [String]) -> [ValidationIssue] {
        if let index = args.firstIndex(of: "-p") {
            let pid = index + 1 < args.count ? args[index + 1] : "PID"
            return error("top on macOS has no -p option", "use top -pid \(pid) -l 1 -stats pid,cpu,mem,command, or -s 2 to refresh every 2 seconds")
        }
        if args.contains(where: { $0 == "-b" || $0 == "-bn1" || $0.hasPrefix("-bn") }) {
            return error("top on macOS has no -b batch mode", "use top -l 1 for one snapshot")
        }
        return []
    }

    private static func ps(_ args: [String]) -> [ValidationIssue] {
        guard let long = args.first(where: { $0.hasPrefix("--") && $0.count > 2 }) else { return [] }
        let option = long.split(separator: "=").first.map(String.init) ?? long
        return error("ps on macOS has no long options such as \(option)",
                     "use ps -Ao pid,%cpu,%mem,comm -r to sort by CPU, or -m to sort by memory")
    }

    private static func netstat(_ args: [String]) -> [ValidationIssue] {
        let protocols: Set<String> = ["tcp", "udp", "ip", "icmp", "igmp", "ipv6", "icmp6", "unix", "divert"]
        for (index, word) in args.enumerated() where word.hasPrefix("-") && !word.hasPrefix("--") {
            let letters = Set(word.dropFirst())
            let next = index + 1 < args.count ? args[index + 1] : ""
            let linuxStyle = (letters.contains("p") && !protocols.contains(next.lowercased()) && word.last == "p")
                || (letters.contains("p") && word.last != "p")
                || (letters.contains("l") && (letters.contains("t") || letters.contains("u")))
            if linuxStyle {
                return error("netstat on macOS does not take Linux flags like -tulpn",
                             "use lsof -nP -iTCP -sTCP:LISTEN to list listening ports with their processes")
            }
        }
        return []
    }
}
