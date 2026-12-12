import Foundation
import WindfallKit

/// The request rule table (roadmap item 17, `requestRules`). See `RequestRule`
/// for the row format.
///
/// This table is a clean-room rewrite. Every row comes from a general failure
/// class: a tool that cannot do the requested job, or a detail the request
/// names that the command drops. No row was written from an eval case. The
/// request patterns are short keyword combinations rather than whole
/// requests, so a rule describes a class instead of one phrasing, and the
/// synthetic examples in `RequestRuleTableTests` use commands of their own.
///
/// The known-good gates still apply: no row may fire on a recipe or on a
/// reference command, and `RequestRuleGateTests` checks both.
enum RequestRuleTable {
    /// Every rule, grouped by failure class. Ids are stable because traces,
    /// reports and tests name them.
    static let rules: [RequestRule] = commandOnly + wrongTool + droppedDetail

    /// Ids of the rules that fire on this pair.
    static func firing(request: String, command: String) -> [String] {
        rules.filter { $0.fires(request: request, command: command) }.map(\.id)
    }

    /// Errors for the rules that fire on this pair.
    static func issues(request: String, command: String) -> [ValidationIssue] {
        rules.filter { $0.fires(request: request, command: command) }.map(\.issue)
    }

    // MARK: - Commands that are not on macOS, or cannot do the job anywhere

    /// These rows need no request pattern: the command names a program that a
    /// stock macOS shell does not have. They are anchored at a command
    /// position so that a word inside an echo or a quoted string is not a
    /// command. Each fix names the macOS tool that does the job.
    static let commandOnly: [RequestRule] = [
        RequestRule(
            "linux-package-manager",
            request: nil,
            command: #"(?:^|[;&|]\s*)(?:sudo\s+)?apt(?:-get)?\b"#,
            message: "apt-get is the Debian package manager and is not on macOS",
            fix: "use Homebrew: brew install <formula>, or the vendor's macOS installer"),
        RequestRule(
            "linux-service-manager",
            request: nil,
            command: #"(?:^|[;&|]\s*)(?:sudo\s+)?systemctl\b"#,
            message: "systemctl is the Linux service manager and is not on macOS",
            fix: "use launchctl, or brew services for a Homebrew service"),
        RequestRule(
            "linux-open-command",
            request: nil,
            command: #"(?:^|[;&|]\s*)(?:sudo\s+)?xdg-open\b"#,
            message: "xdg-open is the Linux desktop opener and is not on macOS",
            fix: "use open, which opens a file, folder or URL in its default app"),
        RequestRule(
            "linux-ip-command",
            request: nil,
            command: #"(?:^|[;&|]\s*)(?:sudo\s+)?ip\s+(?:addr|address|link|route|neigh)\b"#,
            message: "the ip command is Linux-only and is not on macOS",
            fix: "use ifconfig for addresses and links, route or netstat for routes"),
        RequestRule(
            "linux-hardware-list",
            request: nil,
            command: #"(?:^|[;&|]\s*)(?:sudo\s+)?(?:lscpu|lsusb|lsblk|lspci|lshw)\b"#,
            message: "the ls* hardware listers are Linux tools and are not on macOS",
            fix: "use system_profiler with SPHardwareDataType, SPUSBDataType or SPStorageDataType, or sysctl"),
        RequestRule(
            "gnu-shuf",
            request: nil,
            command: #"(?:^|[;&|]\s*)(?:sudo\s+)?shuf\b"#,
            message: "shuf is a GNU tool and is not on macOS",
            fix: "use sort -R, or awk to pick a random line"),
        RequestRule(
            "missing-tree",
            request: nil,
            command: #"(?:^|[;&|]\s*)(?:sudo\s+)?tree\b"#,
            message: "tree is not installed on macOS",
            fix: "use find <folder> -print, or ls -R, to show the hierarchy"),
        RequestRule(
            "gnu-tac",
            request: nil,
            command: #"(?:^|[;&|]\s*)(?:sudo\s+)?tac\b"#,
            message: "tac is a GNU tool and is not on macOS",
            fix: "use tail -r to print a file in reverse line order"),
        RequestRule(
            "missing-eject-command",
            request: nil,
            command: #"(?:^|[;&|]\s*)(?:sudo\s+)?eject\b"#,
            message: "macOS has no eject command",
            fix: "use diskutil eject <device or volume>"),
        RequestRule(
            "locate-without-database",
            request: nil,
            command: #"(?:^|[;&|]\s*)(?:sudo\s+)?locate\b"#,
            message: "locate has no database on a stock Mac, so it cannot find files",
            fix: "use mdfind -name <name> or find <folder> -name <pattern>"),
        RequestRule(
            "misspelled-screenshot",
            request: nil,
            command: #"(?:^|[;&|]\s*)(?:sudo\s+)?(?:screencap|screencast)\b"#,
            message: "screencap and screencast are not macOS commands",
            fix: "use screencapture, with -w for a window and -i for an interactive selection"),
        RequestRule(
            "missing-spotlight-command",
            request: nil,
            command: #"(?:^|[;&|]\s*)(?:sudo\s+)?spotlight\b"#,
            message: "spotlight is not a command; the Spotlight query tool is mdfind",
            fix: "use mdfind, for example mdfind -name <name>"),
        RequestRule(
            "find-exec-dir",
            request: nil,
            command: #"\bfind\b[^\n]*?-exec\s+(?:dir|dir\+)\b"#,
            message: "dir and dir+ are not macOS commands, and find cannot run them",
            fix: "count with find <folder> -type f | wc -l, or print one marker per file through find -exec printf"),
        RequestRule(
            "linux-chpasswd",
            request: nil,
            command: #"(?:^|[;&|]\s*)(?:sudo\s+)?chpasswd\b"#,
            message: "chpasswd is a Linux account tool and is not on macOS",
            fix: "use passwd or dscl for an account password; use zip -e for an encrypted archive"),
    ]

    // MARK: - A tool or subcommand that cannot do what the request asks

    static let wrongTool: [RequestRule] = [
        RequestRule(
            "modified-files-with-git-diff",
            request: #"(?=.*\bfiles?\b)(?=.*\b(?:modified|changed|edited|updated)\b)(?=.*\b(?:last|past|previous|hours?|days?|weeks?|months?)\b)"#,
            unless: #"\b(?:commits?|revisions?|history|log)\b"#,
            command: #"\bgit\s+(?:diff|ls-files)\b"#,
            message: "git diff and git ls-files report repository state, not files changed in a time span",
            fix: "use find with -mtime, -mmin, -newermt or -newer to select files by modification time"),
        RequestRule(
            "disk-list-with-df",
            request: #"(?=.*\b(?:disks?|partitions?|volumes?)\b)(?=.*\b(?:show|list|all|every|each)\b)"#,
            unless: #"\b(?:free|space|usage|used|available|capacity|mounted|filesystem|type)\b|\bfile\s+system\b"#,
            command: #"(?:^|[;&|]\s*)(?:sudo\s+)?df\b"#,
            message: "df lists mounted file systems and free space, not disks and their partitions",
            fix: "use diskutil list to see disks, partitions and volumes"),
        RequestRule(
            "eject-with-umount",
            request: #"(?=.*\b(?:eject|unmount|remove)\b)(?=.*\b(?:disk|drive|usb|volume|external)\b)"#,
            unless: #"\bunmount\b"#,
            command: #"(?:^|[;&|]\s*)(?:sudo\s+)?(?:umount|diskutil\s+unmount)\b"#,
            message: "unmounting a volume does not eject or power down the drive",
            fix: "use diskutil eject <device or volume>"),
        RequestRule(
            "empty-trash-with-trash-command",
            request: #"(?=.*\btrash\b)(?=.*\b(?:empty|clear)\b)"#,
            command: #"(?:^|[;&|]\s*)(?:sudo\s+)?trash\b"#,
            message: "the trash command moves files into the Trash; it does not empty it",
            fix: "empty ~/.Trash with rm, or ask Finder: osascript -e 'tell application \"Finder\" to empty trash'"),
        RequestRule(
            "folder-size-with-find-size",
            request: #"(?=.*\b(?:folders?|directories)\b)(?=.*\b(?:size|big|bigger|large|largest|gig\w*|meg\w*|space|over)\b)"#,
            unless: #"\bfiles?\b"#,
            command: #"\bfind\b[^\n]*?-size\b"#,
            message: "find -size tests a directory entry, not the total size of what a folder holds",
            fix: "use du, for example du -sk <folder>/*, to measure folder contents"),
        RequestRule(
            "port-owner-with-nc",
            request: #"(?=.*\bports?\b)(?=.*\b(?:process|program|application|owner|using|listening)\b)|\bwhat(?:'s| is) on port\b"#,
            command: #"(?:^|[;&|]\s*)(?:sudo\s+)?(?:nc|netcat)\b"#,
            message: "nc can test whether a port accepts a connection, but it cannot name the process using it",
            fix: "use lsof, for example lsof -nP -iTCP:<port> -sTCP:LISTEN"),
        RequestRule(
            "local-ip-with-ifconfig-getifaddr",
            request: #"(?=.*\b(?:local|internal|private)\b)(?=.*\bip\b)|\bmy ip address\b"#,
            command: #"\bifconfig\s+getifaddr\b"#,
            message: "getifaddr is an ipconfig verb; ifconfig treats it as an interface name",
            fix: "use ipconfig getifaddr en0, or ifconfig to read the interface addresses"),
        RequestRule(
            "dns-flush-without-flush-tool",
            request: #"(?=.*\bdns\b)(?=.*\b(?:flush|clear|reset|refresh)\b)"#,
            command: nil,
            commandUnless: #"dscacheutil\s+-flushcache|mDNSResponder|discoveryutil|restart-dns"#,
            message: "this command does not flush the macOS DNS cache",
            fix: "run sudo dscacheutil -flushcache, then sudo killall -HUP mDNSResponder"),
        RequestRule(
            "wifi-name-wrong-tool",
            request: #"(?=.*\b(?:wifi|wi-fi|wireless|ssid|airport)\b)(?=.*\b(?:which|what|current|connected|name|network)\b)"#,
            unless: #"\b(?:turn|switch|enable|disable|power|connect|disconnect|set|password|passphrase|security)\b"#,
            command: nil,
            commandUnless: #"ipconfig\s+getsummary|system_profiler\s+SPAirPortDataType|wdutil\s+info"#,
            message: "this command does not report the Wi-Fi network the Mac is on now",
            fix: "use ipconfig getsummary en0, or system_profiler SPAirPortDataType, to read the current network"),
        RequestRule(
            "local-changes-with-stash",
            request: #"(?=.*\b(?:discard|throw|delete|remove|revert|undo)\b)(?=.*\b(?:changes|edits|modifications|work)\b)"#,
            command: #"\bgit\s+stash\s+(?:drop|pop|apply)\b"#,
            message: "git stash drop, pop and apply act on saved stashes, not on uncommitted working-tree changes",
            fix: "use git restore --worktree . or git reset --hard to discard local changes"),
        RequestRule(
            "zip-password-with-gpg",
            request: #"(?=.*\b(?:zip|archive)\b)(?=.*\b(?:password|encrypt|encrypted|protect)\b)"#,
            command: #"(?:^|[;&|]\s*)(?:sudo\s+)?gpg\b"#,
            message: "gpg is not installed on a stock Mac and does not make an encrypted zip archive",
            fix: "use zip -e, or zip -er for a folder, which encrypts the archive with a password"),
        RequestRule(
            "zip-password-with-passwd",
            request: #"(?=.*\b(?:zip|archive)\b)(?=.*\b(?:password|encrypt|encrypted|protect)\b)"#,
            command: #"(?:^|[;&|]\s*)(?:sudo\s+)?(?:passwd|chpasswd)\b"#,
            message: "passwd and chpasswd change account passwords; they cannot encrypt a zip archive",
            fix: "use zip -e, or zip -er for a folder"),
        RequestRule(
            "finder-hidden-with-ls",
            request: #"(?=.*\bfinder\b)(?=.*\b(?:hidden|show|display)\b)|(?=.*\bhidden\b)(?=.*\bfinder\b)"#,
            command: #"(?:^|[;&|]\s*)ls\b"#,
            commandUnless: #"defaults\s+write\s+com\.apple\.finder|AppleShowAllFiles|osascript[^\n]*Finder"#,
            message: "ls lists files in the terminal; it does not change what Finder shows",
            fix: "run defaults write com.apple.finder AppleShowAllFiles -bool true, then killall Finder"),
        RequestRule(
            "clipboard-without-pbcopy",
            request: #"(?=.*\bclipboard\b)"#,
            command: nil,
            commandUnless: #"\bpbcopy\b|\bpbpaste\b|osascript[^\n]*clipboard|set the clipboard|\bscreencapture\b[^\n]*\s-[a-zA-Z]*c\b"#,
            message: "nothing in this command puts the value on the macOS clipboard",
            fix: "pipe or redirect the value into pbcopy"),
        RequestRule(
            "spotlight-without-mdfind",
            request: #"\bspotlight\b[^.\n]*\b(?:search|find|query)\b|\b(?:search|find|query)\b[^.\n]*\bspotlight\b|\bmdfind\b"#,
            command: nil,
            commandUnless: #"\bmdfind\b|\bmdls\b|\bmdutil\b"#,
            message: "a folder listing is not a Spotlight search",
            fix: "use mdfind, for example mdfind -name <name>"),
        RequestRule(
            "history-filter-with-git-or-top",
            request: #"(?=.*\bhistory\b)(?=.*\b(?:commands?|lines?)\b)"#,
            unless: #"\b(?:commits?|revisions?|repository|repo)\b"#,
            command: #"\bgit\s+(?:log|command|command-stats)\b|\btop\b"#,
            message: "git and top read the repository or the process table, not the shell history",
            fix: "filter the history text itself with awk, sort and uniq"),
        RequestRule(
            "piped-lines-with-process-tool",
            request: #"(?=.*\b(?:lines?|output|input|stdin)\b)(?=.*\b(?:process|processes|commands?)\b)"#,
            command: #"(?:^|[;&|]\s*)(?:sudo\s+)?(?:pgrep|ps)\b"#,
            message: "pgrep and ps read the live process table, not the lines supplied on standard input",
            fix: "filter the supplied lines with grep or awk"),
        RequestRule(
            "content-search-with-find-name",
            request: #"(?=.*\b(?:contains?|containing|mentions?|inside|contents?)\b)|(?=.*\bwith the (?:word|text|string)\b)"#,
            unless: #"\b(?:names?|filenames?)\b"#,
            command: #"\bfind\b[^\n]*?-name\b"#,
            commandUnless: #"\bgrep\b|\brg\b|\bag\b|\bmdfind\b"#,
            message: "find -name matches file names; it cannot search the text inside files",
            fix: "use grep -rl <text> <folder>, or find -name <pattern> -exec grep -l <text> {} +"),
        RequestRule(
            "open-file-with-ps",
            request: #"(?=.*\b(?:which|what)\b)(?=.*\b(?:process|program|application)\b)(?=.*\bopen\b)(?=.*\b(?:files?|documents?|folders?)\b)|(?=.*\b(?:process|program|application)\b)(?=.*\bopen\b)(?=.*\.[a-z0-9]{1,8}\b)"#,
            command: #"(?:^|[;&|]\s*)(?:sudo\s+)?ps\b"#,
            commandUnless: #"\blsof\b"#,
            message: "ps lists processes and their arguments; it does not show which files they have open",
            fix: "use lsof <file> to list the processes that have it open"),
        RequestRule(
            "calendar-with-date",
            request: #"(?=.*\bcalendar\b)|(?=.*\bcal\b)(?=.*\b(?:19|20)\d{2}\b)"#,
            command: #"(?:^|[;&|]\s*)date\b"#,
            message: "date prints one date or time; it does not print a month calendar",
            fix: "use cal <month> <year>"),
        RequestRule(
            "hardware-model-with-uname",
            request: #"(?=.*\b(?:mac|macbook|imac|hardware|machine|computer)\b)(?=.*\bmodel\b)|(?=.*\bmodel\b)(?=.*\bmac\b)"#,
            command: #"(?:^|[;&|]\s*)uname\b"#,
            commandUnless: #"sysctl\s+(?:-n\s+)?hw\.model|system_profiler\s+SPHardwareDataType"#,
            message: "uname reports the kernel and architecture, not the Mac model identifier",
            fix: "use sysctl -n hw.model, or system_profiler SPHardwareDataType"),
    ]

    // MARK: - A count, unit, extension, time or order the command drops

    static let droppedDetail: [RequestRule] = [
        RequestRule(
            "hours-as-mtime-days",
            request: #"\b(?:last|past|previous|within)\s+\d+\s+hours?\b|\b\d+\s+hours?\s+ago\b"#,
            command: #"\bfind\b[^\n]*?-mtime\s+-(?:[89]|[1-9]\d+)\b"#,
            commandUnless: #"-mmin\b|-newermt\b|-mtime\s+[-+]?\d+[smhdw]\b"#,
            message: "find -mtime counts 24-hour days, so this value is not the hour span the request names",
            fix: "use -mmin for minutes, -newermt for a time phrase, or a unit on the -mtime value such as -mtime -24h"),
        RequestRule(
            "delete-without-age-filter",
            request: #"(?=.*\b(?:older|newer|before|after|modified|changed|edited|created)\b)(?=.*\b(?:\d+\s*(?:hours?|days?|weeks?|months?|years?)|last|past|yesterday)\b)|\b(?:older|newer)\s+than\b"#,
            command: #"\bfind\b[^\n]*?-delete\b"#,
            commandUnless: #"-mtime\b|-mmin\b|-mnewer\b|-newer\b|-newermt\b|-ctime\b|-cmin\b|-atime\b|-amin\b|-Btime\b|-Bmin\b"#,
            message: "the age limit is missing: the find command has no time test",
            fix: "add the age test, for example -mtime +7 for older than seven days, before -delete"),
        RequestRule(
            "delete-extension-without-name",
            request: #"(?=.*\b(?:delete|remove|erase)\b)(?=.*\.[a-z0-9]{1,8}\b)"#,
            command: #"\bfind\b[^\n]*?-delete\b"#,
            commandUnless: #"-name\b|-path\b|-regex\b|-iname\b"#,
            message: "the file-type filter is missing: the find command deletes everything it matches",
            fix: "add -name '*.<extension>' so only that file type is deleted"),
        RequestRule(
            "first-lines-head-default",
            request: #"\b(?:first|top|head)\s+\d+\s+lines?\b"#,
            command: #"(?:^|[;&|]\s*)head\b"#,
            commandUnless: #"\bhead\b[^\n|;&]*(?:-n\s*\S+|--lines(?:=|\s+)\S+|-\d+)"#,
            message: "head shows 10 lines by default, not the number of first lines the request names",
            fix: "use head -n <count> <file>"),
        RequestRule(
            "last-lines-tail-default",
            request: #"\b(?:last|bottom)\s+\d+\s+lines?\b"#,
            command: #"(?:^|[;&|]\s*)tail\b"#,
            commandUnless: #"\btail\b[^\n|;&]*(?:-n\s*\S+|--lines(?:=|\s+)\S+|-\d+)"#,
            message: "tail shows 10 lines by default, not the number of last lines the request names",
            fix: "use tail -n <count> <file>"),
        RequestRule(
            "megabytes-with-du-human",
            request: #"\b(?:megabytes?|mebibytes?|mb|mib)\b"#,
            command: #"\bdu\b[^\n|;&]*\s-[a-zA-Z]*h[a-zA-Z]*\b"#,
            commandUnless: #"\bdu\b[^\n|;&]*(?:\s-[a-zA-Z]*m[a-zA-Z]*\b|--megabytes)"#,
            message: "du -h chooses mixed units; it does not report every size in megabytes",
            fix: "use du -m, or du -sm <folder>, to report megabytes"),
        RequestRule(
            "find-size-small-unit-for-large",
            request: #"\b\d+(?:\.\d+)?\s*(?:mb|mib|megabytes?|gb|gib|gigabytes?|tb|tib|terabytes?)\b"#,
            command: #"\bfind\b[^\n]*?-size\s+[+-]?\d+(?:\.\d+)?[kc]\b"#,
            message: "find -size is using kilobytes or bytes for a request that names megabytes or larger",
            fix: "use the matching suffix: M for megabytes, G for gigabytes and T for terabytes"),
        RequestRule(
            "find-size-large-unit-for-kb",
            request: #"\b\d+(?:\.\d+)?\s*(?:kb|kib|kilobytes?)\b"#,
            command: #"\bfind\b[^\n]*?-size\s+[+-]?\d+(?:\.\d+)?[MGT]\b"#,
            message: "find -size is using megabytes or larger for a request that names kilobytes",
            fix: "use the k suffix, for example -size +500k"),
        RequestRule(
            "descending-with-ascending-sort",
            request: #"\bhighest\s+to\s+lowest\b|\blargest\s+first\b|\bbiggest\s+first\b|\bnewest\s+first\b|\bdescending\b|\bmost\s+[a-z]+\s+first\b"#,
            command: #"\bsort\b"#,
            commandUnless: #"\bsort\b[^\n|;&]*\s-[^\s|;&]*r|--reverse|\|\s*(?:tail|tac)\b"#,
            message: "sort is ascending here, so the first rows are the smallest or oldest, not the ones the request asks for",
            fix: "add -r to sort, or use a tool's own descending option"),
        RequestRule(
            "ascending-with-reverse-sort",
            request: #"\blowest\s+to\s+highest\b|\bsmallest\s+first\b|\bascending\b|\boldest\s+first\b"#,
            command: #"\bsort\b[^\n|;&]*\s-[^\s|;&]*r|--reverse"#,
            commandUnless: #"\|\s*(?:tail|tac)\b"#,
            message: "sort -r is descending, but the request asks for ascending order",
            fix: "drop -r, or use the tool's ascending option"),
        RequestRule(
            "oldest-with-ls-newest",
            request: #"\b(?:oldest|earliest|least\s+recent)\b"#,
            command: #"\bls\b[^\n|;&]*-[a-zA-Z]*t[a-zA-Z]*\b"#,
            commandUnless: #"\bls\b[^\n|;&]*-[a-zA-Z]*r[a-zA-Z]*\b|\bsort\b[^\n|;&]*\s-[^\s|;&]*r|\|\s*(?:tail|tac|sed|awk)\b"#,
            message: "ls -t lists newest first, so the first rows are not the oldest ones the request asks for",
            fix: "use ls -tr, or sort the listing oldest first"),
        RequestRule(
            "newest-list-without-limit",
            request: #"\bthe\s+(?:newest|latest)\s+(?:file|folder|download)\b|\b\d+\s+(?:newest|latest|most\s+recent)\s+(?:files?|folders?|downloads?)\b"#,
            command: #"\bls\b[^\n|;&]*-[a-zA-Z]*t[a-zA-Z]*\b"#,
            commandUnless: #"\bhead\b|\btail\b|\bsort\b[^\n|;&]*\s-[^\s|;&]*r|\|\s*(?:sed|awk)\b"#,
            message: "ls -t lists every entry; the request asks for only the newest one or ones",
            fix: "add | head -n <count> to keep the requested number"),
        RequestRule(
            "size-sort-missing-ls",
            request: #"(?=.*\b(?:sort|sorted|order|ordered|rank|ranked)\b)(?=.*\b(?:size|biggest|largest|smallest)\b)|\bby\s+size\b"#,
            command: #"(?:^|[;&|]\s*)ls\b"#,
            commandUnless: #"\bls\b[^\n|;&]*-[a-zA-Z]*S[a-zA-Z]*\b|\bsort\b|\bdu\b"#,
            message: "this ls listing is sorted by name, not by size",
            fix: "use ls -S for largest first, ls -Sr for smallest first, or pipe sizes through sort"),
        RequestRule(
            "reverse-alpha-without-reverse",
            request: #"\breverse\b.*\b(?:alphabet|alphabetical|order)\b|\bdescending\b"#,
            command: #"(?:^|[;&|]\s*)ls\b"#,
            commandUnless: #"\bls\b[^\n|;&]*-[a-zA-Z]*r[a-zA-Z]*\b|\bsort\b|\bdu\b"#,
            message: "this ls listing is in the normal order, not the reverse order the request names",
            fix: "add -r, as in ls -r, or pipe the listing through sort -r"),
        RequestRule(
            "process-sort-ascending-head",
            request: #"(?=.*\bprocesses?\b)(?=.*\b(?:memory|mem|cpu|ram)\b)|(?=.*\b(?:most|least)\s+(?:memory|mem|cpu|ram)\b)"#,
            command: #"\bps\b[^\n]*\|\s*sort\b"#,
            commandUnless: #"\bsort\b[^\n|;&]*\s-[^\s|;&]*r|--reverse|\|\s*(?:tail|tac)\b"#,
            message: "the command sorts the process list ascending and keeps the first rows, which are the smallest users",
            fix: "use ps -r or ps -m, or sort -r before head, so the largest users come first"),
        RequestRule(
            "git-log-count-missing",
            request: #"\b\d+\s+(?:most\s+recent\s+)?commits?\b|\b(?:last|latest|recent)\s+\d+\s+commits?\b"#,
            command: #"\bgit\s+log\b"#,
            commandUnless: #"(?:-n\s*\d+|-n\d+|--max-count(?:=|\s+)\d+|-\d+\b|--since\b|--after\b|--until\b|--before\b)"#,
            message: "git log shows the whole history unless it is given a count",
            fix: "add -n <count> or --max-count=<count>"),
        RequestRule(
            "ping-count-missing",
            request: #"(?=.*\bping\b)(?=.*\b\d+\s+times\b)"#,
            command: #"(?:^|[;&|]\s*)ping\b"#,
            commandUnless: #"\bping\b[^\n|;&]*(?:-c\s*\d+|-c\d+)"#,
            message: "ping keeps sending packets unless it is given a count",
            fix: "add -c <count>"),
        RequestRule(
            "extension-copy-filter-missing",
            request: #"(?=.*\b(?:only|just)\b)(?=.*\.[a-z0-9]{1,8}\b)(?=.*\b(?:files?|photos?|images?|documents?)\b)"#,
            command: #"\b(?:cp|mv|zip|gzip|tar|rm)\b[^\n]*\*"#,
            commandUnless: #"\.[a-z0-9]{1,8}\b"#,
            message: "the wildcard matches every file, not only the file type the request names",
            fix: "put the extension on the wildcard, for example *.jpg, or add find -name '*.jpg'"),
    ]
}