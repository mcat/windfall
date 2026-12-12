import WindfallKit

// Rules for macOS system tools, package managers and process control.

extension RiskRules {
    static func evaluateSystemRule(_ name: String, _ args: [String], _ ctx: inout RiskContext, _ depth: Int) -> Bool {
        let verb = args.first(where: { !$0.hasPrefix("-") }) ?? ""
        switch name {
        case "diskutil":
            diskutil(args, &ctx)
        case "launchctl":
            launchctl(verb, args, &ctx)
        case "defaults":
            switch verb {
            case "read", "read-type", "domains", "find", "help", "":
                ctx.readOnly("defaults \(verb)".trimmingTrailingSpace)
            case "delete", "remove":
                ctx.add(.destructive, "defaults delete removes saved preferences, and there is no undo")
            case "export":
                if args.last == "-" { ctx.readOnly("defaults export") } else { ctx.add(.caution, "defaults export writes a file") }
            default:
                ctx.add(.caution, "defaults \(verb) changes saved preferences")
            }
        case "brew":
            brew(verb, args, &ctx)
        case "docker", "podman":
            docker(name, args, &ctx)
        case "tmutil":
            switch verb {
            case "delete", "deletelocalsnapshots", "thinlocalsnapshots", "removedestination", "deleteinprogress":
                ctx.add(.destructive, "tmutil \(verb) deletes Time Machine backups or snapshots")
            case "listbackups", "latestbackup", "listlocalsnapshots", "listlocalsnapshotdates", "status",
                 "destinationinfo", "version", "machinedirectory", "isexcluded", "compare", "uniquesize":
                ctx.readOnly("tmutil \(verb)")
            default:
                ctx.add(.caution, "tmutil \(verb) changes Time Machine settings")
            }
        case "csrutil":
            if verb == "status" || verb == "report" {
                ctx.readOnly("csrutil \(verb)")
            } else {
                ctx.add(.destructive, "csrutil changes System Integrity Protection, a core security setting")
            }
        case "spctl":
            let scan = ArgumentScanner(args)
            if (scan.has("--status") || scan.has("--assess") || scan.has("a")) && !scan.has("--master-disable")
                && !scan.has("--global-disable") && !scan.has("--add") && !scan.has("--remove") {
                ctx.readOnly("spctl")
            } else {
                ctx.add(.destructive, "spctl changes Gatekeeper, which decides which apps may run")
            }
        case "nvram":
            if args == ["-p"] || args == ["-xp"] || args == ["-x", "-p"] {
                ctx.readOnly("nvram -p")
            } else {
                ctx.add(.destructive, "nvram changes firmware variables, which can stop the Mac from starting")
            }
        case "kill":
            let scan = ArgumentScanner(args, valueLetters: ["s"])
            // `-KILL`, `-SIGKILL` and `-ALRM` hold the letter L, so check the list flag directly.
            let isList = args.first == "-l" || args.first == "-L" || args.first == "--list"
            if isList {
                ctx.readOnly("kill -l")
            } else if sendsKill(args, scan.shortValues["s"]?.first) {
                ctx.add(.destructive, "kill -9 stops the process at once, without letting it save, so unsaved work is lost")
            } else {
                ctx.add(.caution, "kill stops \(list(scan.positionals))")
            }
        case "killall", "pkill":
            let scan = ArgumentScanner(args, valueLetters: Set("sugtUGPFcj"))
            let targets = list(scan.positionals)
            if sendsKill(args, scan.shortValues["s"]?.first) {
                ctx.add(.destructive, "\(name) -9 stops every process that matches \(targets) at once, so unsaved work is lost")
            } else {
                ctx.add(.caution, "\(name) stops every process that matches \(targets)")
            }
        case "crontab":
            let scan = ArgumentScanner(args, valueLetters: ["u"])
            if scan.has("r") {
                ctx.add(.destructive, "crontab -r deletes all your cron jobs without asking")
            } else if scan.has("l") {
                ctx.readOnly("crontab -l")
            } else {
                ctx.add(.caution, "crontab replaces or edits your cron jobs")
            }
        case "osascript":
            osascript(args, &ctx, depth)
        case "networksetup":
            let option = args.first ?? ""
            let readPrefixes = ["-list", "-get", "-print", "-show", "-version", "-help", "-is"]
            if option.isEmpty || readPrefixes.contains(where: option.hasPrefix) {
                ctx.readOnly("networksetup")
            } else {
                ctx.add(.caution, "networksetup \(option) changes network settings")
            }
        case "pmset":
            if args.first == "-g" || args.isEmpty {
                ctx.readOnly("pmset -g")
            } else {
                ctx.add(.caution, "pmset changes power settings")
            }
        case "security":
            security(verb, args, &ctx)
        case "xattr":
            let scan = ArgumentScanner(args)
            if scan.has("c") || scan.has("d") {
                ctx.add(.caution, "xattr -\(scan.has("c") ? "c" : "d") removes extended attributes, such as the quarantine flag")
            } else if scan.has("w") {
                ctx.add(.caution, "xattr -w sets an extended attribute")
            } else {
                ctx.readOnly("xattr")
            }
        case "open":
            open(args, &ctx)
        case "pgrep":
            ctx.readOnly("pgrep")
        case "mount":
            if ArgumentScanner(args, valueLetters: Set("ot")).positionals.isEmpty {
                ctx.readOnly("mount")
            } else {
                ctx.add(.caution, "mount attaches a file system")
            }
        case "caffeinate":
            // Only reached without a wrapped command: it just holds off sleep until it exits.
            ctx.readOnly("caffeinate")
        case "shutdown", "reboot", "halt":
            ctx.add(.destructive, "\(name) restarts or powers off the Mac, and unsaved work in other apps is lost")
        case "fdisk", "gpt", "asr":
            ctx.add(.destructive, "\(name) edits disk partitions or restores disk images, which can erase data")
        case "su":
            ctx.add(.destructive, "su switches to another user, root by default")
        case "softwareupdate":
            let scan = ArgumentScanner(args)
            if scan.has("l") || scan.has("--list") || scan.has("--history") {
                ctx.readOnly("softwareupdate --list")
            } else {
                ctx.add(.caution, "softwareupdate installs or changes system updates")
            }
        case "scutil":
            if args.first == "--set" {
                ctx.add(.caution, "scutil --set changes the computer's name settings")
            } else {
                ctx.readOnly("scutil")
            }
        case "sysctl":
            if args.contains("-w") || args.contains(where: { $0.contains("=") && !$0.hasPrefix("-") }) {
                ctx.add(.caution, "sysctl with a value changes a kernel setting")
            } else {
                ctx.readOnly("sysctl")
            }
        case "hostname":
            if ArgumentScanner(args).positionals.isEmpty {
                ctx.readOnly("hostname")
            } else {
                ctx.add(.caution, "hostname with a name changes the computer's host name")
            }
        case "date":
            let scan = ArgumentScanner(args, valueLetters: Set("frvzI"))
            if !scan.has("j"), scan.positionals.contains(where: { !$0.hasPrefix("+") }) {
                ctx.add(.caution, "date with a time argument sets the system clock")
            } else {
                ctx.readOnly("date")
            }
        case "top":
            if ArgumentScanner(args, valueLetters: Set("lsno")).has("l") {
                ctx.readOnly("top -l")
            } else {
                ctx.add(.caution, "top runs until you quit it; use top -l 1 for a snapshot")
            }
        case "plutil":
            let toStdout = args.firstIndex(of: "-o").map { $0 + 1 < args.count && args[$0 + 1] == "-" } ?? true
            let extractsRaw = args.firstIndex(of: "-extract").map { $0 + 2 < args.count && args[$0 + 2] == "raw" } ?? false
            if ["-p", "-lint", "-help", "-type"].contains(args.first ?? "") || (args.contains("-extract") && (extractsRaw || args.contains("-o")) && toStdout) {
                ctx.readOnly("plutil")
            } else {
                ctx.add(.caution, "plutil can rewrite property list files")
            }
        case "mdutil":
            if args.first == "-s" { ctx.readOnly("mdutil -s") } else { ctx.add(.caution, "mdutil changes Spotlight indexing") }
        case "log":
            if verb == "show" || verb == "stream" || verb == "stats" || verb == "help" {
                ctx.readOnly("log \(verb)")
            } else {
                ctx.add(.caution, "log \(verb) changes logging settings or data")
            }
        default:
            return false
        }
        return true
    }

    /// Revealing in Finder or opening a folder only shows something. Opening a
    /// file, app or URL can run code, so it stays caution.
    private static func open(_ args: [String], _ ctx: inout RiskContext) {
        let scan = ArgumentScanner(args, valueLetters: Set("abe"), valueLongs: ["--args", "--env", "--stdin", "--stdout", "--stderr"])
        let folders = scan.positionals.allSatisfy(looksLikePlainFolder)
        if scan.has("R") || (!scan.positionals.isEmpty && folders && !scan.has("a") && !scan.has("b")) {
            ctx.readOnly("open")
        } else {
            ctx.add(.caution, "open launches an app, file or URL")
        }
    }

    /// Text-only test for a folder that `open` would show in Finder: `.`, `..`, `~`, a standard
    /// home folder such as `~/Downloads`, or a path written with a trailing slash whose last
    /// part has no extension. `Foo.app/` launches an app and an extensionless file can be a
    /// program, so neither counts.
    static func looksLikePlainFolder(_ word: String) -> Bool {
        if [".", "..", "~", "~/", "./", "../"].contains(word) { return true }
        let standard = ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public", "Library"]
        if standard.contains(where: { word == "~/" + $0 || word == "$HOME/" + $0 }) { return true }
        guard word.hasSuffix("/") else { return false }
        let last = word.split(separator: "/").last.map(String.init) ?? ""
        return !last.isEmpty && !last.contains(".") && !last.contains("$") && !last.contains("`")
    }

    /// True when the arguments send SIGKILL: -9, -KILL, -SIGKILL or -s KILL.
    static func sendsKill(_ args: [String], _ signalValue: String?) -> Bool {
        if args.contains(where: { ["-9", "-KILL", "-SIGKILL", "-kill", "-sigkill"].contains($0) }) { return true }
        if let signalValue, ["9", "KILL", "SIGKILL"].contains(signalValue.uppercased()) { return true }
        return false
    }

    /// osascript: the shell command inside `do shell script` is checked like any other,
    /// and running it with administrator privileges is treated like sudo.
    private static func osascript(_ args: [String], _ ctx: inout RiskContext, _ depth: Int) {
        let script = args.joined(separator: " ")
        let lower = script.lowercased()
        let pattern = #"do shell script\s+"((?:[^"\\]|\\.)*)""#
        var found = false
        var searchRange = script.startIndex..<script.endIndex
        while let range = script.range(of: pattern, options: [.regularExpression, .caseInsensitive], range: searchRange) {
            found = true
            let match = String(script[range])
            if let open = match.firstIndex(of: "\"") {
                let body = match[match.index(after: open)...].dropLast()
                let unescaped = body.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
                ctx.add(.caution, "osascript runs a shell command with do shell script")
                ctx.classifyScript(unescaped, depth: depth + 1)
            }
            searchRange = range.upperBound..<script.endIndex
        }
        if lower.contains("do shell script") && !found {
            ctx.add(.caution, "osascript runs a shell command windfall can't read")
        }
        if lower.contains("with administrator privileges") {
            ctx.add(.destructive, "osascript runs the command with administrator privileges, like sudo")
        }
        if lower.contains("empty") && lower.contains("trash") {
            ctx.add(.destructive, "emptying the Trash deletes its files for good")
        } else if !found, args.first == "-e", args.count == 2,
                  args[1].lowercased().range(of: #"^\s*display (notification|dialog|alert)\s+"[^"]*"(\s+with title\s+"[^"]*")?(\s+subtitle\s+"[^"]*")?(\s+sound name\s+"[^"]*")?\s*$"#, options: .regularExpression) != nil {
            ctx.readOnly("osascript display notification")
        } else if !found {
            ctx.add(.caution, "osascript can control apps and change system settings")
        }
    }

    private static func diskutil(_ args: [String], _ ctx: inout RiskContext) {
        var words = args.filter { !$0.hasPrefix("-") }[...]
        if words.first == "apfs" || words.first == "cs" || words.first == "appleRAID" { words = words.dropFirst() }
        let verb = words.first ?? ""
        let lower = verb.lowercased()
        let destructiveWords = ["erase", "partition", "reformat", "zero", "random", "secureerase", "delete",
                                "split", "merge", "resize", "removevolume", "deletecontainer"]
        let forced = words.dropFirst().contains(where: { $0.lowercased() == "force" })
        if destructiveWords.contains(where: lower.hasPrefix) {
            ctx.add(.destructive, "diskutil \(verb) erases or repartitions a disk")
        } else if forced, ["unmount", "unmountdisk", "eject", "umount", "umountdisk"].contains(lower) {
            ctx.add(.destructive, "diskutil \(verb) force unmounts even with files open, so unwritten data can be lost")
        } else if ["list", "info", "activity", "listfilesystems", "help", "listsnapshots", "listcryptousers",
                   "listvolumegroups", "listsnapshot", ""].contains(lower) {
            ctx.readOnly("diskutil \(verb)".trimmingTrailingSpace)
        } else {
            ctx.add(.caution, "diskutil \(verb) changes how a disk is mounted or configured")
        }
    }

    private static func launchctl(_ verb: String, _ args: [String], _ ctx: inout RiskContext) {
        switch verb {
        case "list", "print", "print-disabled", "print-cache", "blame", "version", "help", "error", "hostinfo",
             "managername", "manageruid", "managerpid", "getenv", "examine", "dumpstate":
            ctx.readOnly("launchctl \(verb)")
        case "bootout" where userDomainBootout(args):
            ctx.add(.caution, "launchctl bootout stops your own background job; launchctl bootstrap starts it again")
        case "unload", "bootout", "remove":
            // Destructive: these stop a running service and take it out of launchd. For system
            // daemons that can break networking, login or the window server until a restart,
            // and `unload -w` also disables the job for later boots.
            ctx.add(.destructive, "launchctl \(verb) stops a service and removes it from launchd; for system services this can break the Mac until a restart")
        default:
            ctx.add(.caution, "launchctl \(verb) changes background services")
        }
    }

    /// `launchctl bootout gui/UID` or `user/UID` with only paths under ~/Library/LaunchAgents.
    private static func userDomainBootout(_ args: [String]) -> Bool {
        let operands = args.filter { !$0.hasPrefix("-") }.dropFirst()
        guard let domain = operands.first, domain.hasPrefix("gui/") || domain.hasPrefix("user/") else { return false }
        let paths = operands.dropFirst()
        return !paths.isEmpty && paths.allSatisfy { $0.hasPrefix("~/Library/LaunchAgents/") || $0.hasPrefix("$HOME/Library/LaunchAgents/") }
    }

    private static func brew(_ verb: String, _ args: [String], _ ctx: inout RiskContext) {
        let readOnly: Set<String> = [
            "list", "ls", "info", "abv", "search", "outdated", "deps", "uses", "leaves", "config", "doctor", "dr",
            "desc", "home", "homepage", "log", "cat", "commands", "tap-info", "missing", "options", "formulae",
            "casks", "which-formula", "--version", "--prefix", "--cellar", "--repository", "--cache", "--env", "",
        ]
        if args.first?.hasPrefix("--") == true, readOnly.contains(args[0]) {
            ctx.readOnly("brew \(args[0])")
        } else if readOnly.contains(verb) {
            ctx.readOnly("brew \(verb)".trimmingTrailingSpace)
        } else if verb == "services", args.dropFirst().first == "list" || args.count == 1 {
            ctx.readOnly("brew services list")
        } else if ["uninstall", "remove", "rm", "untap", "autoremove", "cleanup"].contains(verb) {
            ctx.add(.caution, "brew \(verb) removes installed packages or files")
        } else {
            ctx.add(.caution, "brew \(verb) installs or changes packages")
        }
    }

    private static func docker(_ name: String, _ args: [String], _ ctx: inout RiskContext) {
        let words = args.filter { !$0.hasPrefix("-") }
        let first = words.first ?? ""
        let second = words.dropFirst().first ?? ""
        let pair = first + " " + second
        let destructivePairs: Set<String> = [
            "system prune", "container prune", "image prune", "volume prune", "network prune", "builder prune",
            "container rm", "image rm", "volume rm", "network rm",
        ]
        if first == "rm" || first == "rmi" || destructivePairs.contains(pair) {
            ctx.add(.destructive, "\(name) \(first == "rm" || first == "rmi" ? first : pair) deletes containers, images or volumes")
        } else if first == "compose", second == "down", args.contains("-v") || args.contains("--volumes") {
            ctx.add(.destructive, "\(name) compose down -v deletes the project's volumes and their data")
        } else if ["ps", "images", "inspect", "logs", "version", "info", "stats", "top", "history", "search", "port", "diff"].contains(first)
                    || ["volume ls", "network ls", "image ls", "container ls", "compose ps", "compose logs",
                        "volume inspect", "network inspect", "image inspect", "container inspect"].contains(pair) {
            ctx.readOnly("\(name) \(first)")
        } else {
            ctx.add(.caution, "\(name) \(first) changes containers or images")
        }
    }

    private static func security(_ verb: String, _ args: [String], _ ctx: inout RiskContext) {
        if verb.hasPrefix("delete-") || verb == "remove-trusted-cert" {
            ctx.add(.destructive, "security \(verb) deletes keychain items or certificates")
        } else if ["list-keychains", "show-keychain-info", "find-certificate", "find-identity", "default-keychain",
                   "login-keychain", "verify-cert", "help"].contains(verb) && args.count <= 3 {
            ctx.readOnly("security \(verb)")
        } else if verb.hasPrefix("find-") || verb.hasPrefix("dump-") {
            ctx.add(.caution, "security \(verb) can print stored passwords or secrets")
        } else {
            ctx.add(.caution, "security \(verb) changes the keychain")
        }
    }
}

extension String {
    var trimmingTrailingSpace: String {
        var copy = self
        while copy.hasSuffix(" ") { copy.removeLast() }
        return copy
    }
}
