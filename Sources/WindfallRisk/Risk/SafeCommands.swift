// The read-only allowlist. A command is safe only when it is listed here or a
// specific rule says so for the given arguments. Output redirections are
// checked separately, so `cat a > b` is still caution.

enum SafeCommands {
    /// Commands that only read or print, whatever their arguments.
    static let alwaysReadOnly: Set<String> = [
        // Files and text
        // Tools that can write files or run programs with some options (rg, bat,
        // xxd, tree, codesign and so on) have their own rules instead.
        "ls", "cat", "wc", "du", "df", "stat", "nl", "column", "comm",
        "diff", "cmp", "basename", "dirname", "realpath", "readlink", "md5", "shasum", "sha256sum", "sha1sum",
        "md5sum", "cksum", "od", "hexdump", "strings", "otool", "nm", "cut", "tr", "jq", "rev",
        "fold", "fmt", "paste", "join", "look", "zipinfo", "eza", "pbpaste", "pbcopy", "mdfind", "mdls",
        "zcat", "bzcat", "xzcat",
        // Lookups and help
        // `command` only gets here as `command -v NAME`; otherwise it is unwrapped.
        "command", "which", "whereis", "type", "whence", "where", "history", "apropos", "whatis", "help",
        // System information
        "ps", "lsof", "netstat", "sw_vers", "uname", "system_profiler", "uptime", "whoami", "id", "groups", "w",
        "who", "last", "vm_stat", "iostat", "ioreg", "locale", "printenv", "env", "pwd", "cal",
        "nproc", "sysctl", "dig", "nslookup", "host", "traceroute", "lpstat",
        // Printing and computing
        "echo", "printf", "seq", "expr", "bc", "tput", "clear", "test", "[", "[[", "true", "false", ":",
        "time", "sleep",
        // Shell state that cannot change what later commands do. alias, export,
        // setopt and friends can, and in widget mode they persist in the user's
        // shell, so they have their own rule.
        "cd", "pushd", "popd", "dirs", "wait", "jobs", "read", "shift", "return", "exit", "break", "continue",
    ]
}
