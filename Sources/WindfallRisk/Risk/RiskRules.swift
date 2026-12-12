import WindfallKit

/// Per-command risk rules. Commands with argument-dependent risk get their own rule;
/// the rest are either on the read-only allowlist or default to caution.
enum RiskRules {
    static func evaluate(name: String, args: [String], context: inout RiskContext, depth: Int,
                         stdinScriptHandled: Bool) {
        if evaluateFileRule(name, args, &context, depth) { return }
        if evaluateGitRule(name, args, &context, depth) { return }
        if evaluateToolRule(name, args, &context, depth) { return }
        if evaluateShellStateRule(name, args, &context, depth) { return }
        if evaluateSystemRule(name, args, &context, depth) { return }
        if evaluateNetworkRule(name, args, &context) { return }
        if evaluateShellRule(name, args, &context, depth, stdinScriptHandled) { return }
        if SafeCommands.alwaysReadOnly.contains(name) {
            context.readOnly(name)
            return
        }
        context.add(.caution, "\(name) is not on the read-only list, so windfall treats it as a change")
    }

    /// True when windfall has a rule or allowlist entry for `name`.
    static func knows(_ name: String) -> Bool {
        SafeCommands.alwaysReadOnly.contains(name) || ruleNames.contains(name) || toolRuleNames.contains(name)
            || shellStateNames.contains(name) || name.hasPrefix("mkfs") || name.hasPrefix("newfs")
    }

    /// Commands handled by a specific rule, used to recognise `/bin/rm` style paths.
    static let ruleNames: Set<String> = [
        "rm", "unlink", "shred", "srm", "rmdir", "dd", "mv", "cp", "ditto", "rsync", "chmod", "chown", "chgrp",
        "sed", "awk", "gawk", "tee", "find", "sort", "uniq", "truncate", "ln", "touch", "mkdir", "tar", "unzip",
        "zip", "head", "tail", "grep", "egrep", "fgrep", "base64",
        "git", "diskutil", "launchctl", "defaults", "brew", "docker", "podman", "tmutil", "csrutil", "spctl",
        "nvram", "kill", "killall", "pkill", "crontab", "osascript", "networksetup", "pmset", "security", "xattr",
        "open", "shutdown", "reboot", "halt", "fdisk", "gpt", "asr", "su", "softwareupdate", "scutil",
        "sysctl", "hostname", "date", "top", "plutil", "mdutil", "log", "pgrep", "mount", "caffeinate", "nc", "netcat",
        "curl", "wget", "ping", "ifconfig",
        "sh", "bash", "zsh", "dash", "ksh", "fish", "csh", "tcsh", "python", "python3", "python2", "perl",
        "ruby", "node", "php", "eval", "source", ".",
    ]
}
