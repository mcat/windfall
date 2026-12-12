import WindfallKit

// Git option handling that the per-subcommand rules rely on: global options
// that run programs, options of read-only subcommands that write or execute,
// and long option abbreviations, which git accepts when they are unambiguous.

extension RiskRules {
    /// Long options per subcommand, used to expand abbreviations such as `--ha` to `--hard`.
    static let gitLongOptions: [String: [String]] = [
        "reset": ["--auto-advance", "--hard", "--intent-to-add", "--inter-hunk-context", "--keep", "--merge",
                  "--mixed", "--no-refresh", "--patch", "--pathspec-file-nul", "--pathspec-from-file", "--quiet",
                  "--recurse-submodules", "--refresh", "--soft", "--unified"],
        "checkout": ["--auto-advance", "--conflict", "--detach", "--force", "--guess", "--ignore-other-worktrees",
                     "--ignore-skip-worktree-bits", "--inter-hunk-context", "--merge", "--orphan", "--ours",
                     "--overlay", "--overwrite-ignore", "--patch", "--pathspec-file-nul", "--pathspec-from-file",
                     "--progress", "--quiet", "--recurse-submodules", "--theirs", "--track", "--unified"],
        "switch": ["--conflict", "--create", "--detach", "--discard-changes", "--force", "--force-create", "--guess",
                   "--ignore-other-worktrees", "--merge", "--orphan", "--overwrite-ignore", "--progress", "--quiet",
                   "--recurse-submodules", "--track"],
        "clean": ["--dry-run", "--exclude", "--force", "--interactive", "--quiet"],
        "branch": ["--abbrev", "--all", "--color", "--column", "--contains", "--copy", "--create-reflog", "--delete",
                   "--edit-description", "--force", "--format", "--ignore-case", "--list", "--merged", "--move",
                   "--no-contains", "--no-merged", "--omit-empty", "--points-at", "--quiet", "--recurse-submodules",
                   "--remotes", "--set-upstream-to", "--show-current", "--sort", "--track", "--unset-upstream",
                   "--verbose"],
        "push": ["--all", "--atomic", "--branches", "--delete", "--dry-run", "--exec", "--follow-tags", "--force",
                 "--force-if-includes", "--force-with-lease", "--ipv4", "--ipv6", "--mirror", "--no-verify",
                 "--porcelain", "--progress", "--prune", "--push-option", "--quiet", "--receive-pack",
                 "--recurse-submodules", "--repo", "--set-upstream", "--signed", "--tags", "--thin", "--verbose",
                 "--verify"],
        "restore": ["--conflict", "--ignore-skip-worktree-bits", "--ignore-unmerged", "--inter-hunk-context",
                    "--merge", "--ours", "--overlay", "--patch", "--pathspec-file-nul", "--pathspec-from-file",
                    "--progress", "--quiet", "--recurse-submodules", "--source", "--staged", "--theirs", "--unified",
                    "--worktree"],
        "rm": ["--cached", "--dry-run", "--force", "--ignore-unmatch", "--pathspec-file-nul", "--pathspec-from-file",
               "--quiet", "--sparse"],
        "tag": ["--annotate", "--cleanup", "--color", "--column", "--contains", "--create-reflog", "--delete",
                "--edit", "--file", "--force", "--format", "--ignore-case", "--list", "--local-user", "--merged",
                "--message", "--no-column", "--no-contains", "--no-merged", "--omit-empty", "--points-at", "--sign",
                "--sort", "--trailer", "--verify"],
        "commit": ["--ahead-behind", "--all", "--allow-empty", "--allow-empty-message", "--amend", "--author",
                   "--branch", "--cleanup", "--date", "--dry-run", "--edit", "--file", "--fixup", "--gpg-sign",
                   "--include", "--inter-hunk-context", "--interactive", "--long", "--message", "--no-post-rewrite",
                   "--no-verify", "--null", "--only", "--patch", "--pathspec-file-nul", "--pathspec-from-file",
                   "--porcelain", "--post-rewrite", "--quiet", "--reedit-message", "--reset-author",
                   "--reuse-message", "--short", "--signoff", "--squash", "--status", "--template", "--trailer",
                   "--unified", "--untracked-files", "--verbose", "--verify"],
        "worktree": ["--force", "--detach", "--checkout", "--lock", "--reason", "--orphan", "--track", "--guess-remote",
                     "--quiet", "--expire", "--dry-run", "--verbose", "--porcelain", "-z"],
        "stash": ["--all", "--include-untracked", "--keep-index", "--message", "--patch", "--quiet", "--staged",
                  "--index", "--only-untracked", "--pathspec-file-nul", "--pathspec-from-file"],
    ]

    /// Replaces abbreviated long options with the full name git would use. An
    /// ambiguous prefix becomes every option it could mean, so the riskier
    /// reading is always seen. Unknown options are left as they are.
    static func expandGitOptions(_ args: [String], for sub: String) -> [String] {
        guard let known = gitLongOptions[sub] else { return args }
        var out: [String] = []
        var optionsDone = false
        for word in args {
            if word == "--" { optionsDone = true }
            guard !optionsDone, word.hasPrefix("--"), word.count > 2 else {
                out.append(word)
                continue
            }
            let name = word.split(separator: "=", maxSplits: 1).first.map(String.init) ?? word
            let value = word.dropFirst(name.count)
            if known.contains(name) {
                out.append(word)
                continue
            }
            let matches = known.filter { $0.hasPrefix(name) }
            if matches.isEmpty {
                out.append(word)
            } else {
                out.append(contentsOf: matches.map { $0 + value })
            }
        }
        return out
    }

    /// Config keys whose value git runs as a command.
    private static func gitConfigRunsValue(_ key: String) -> Bool {
        let lower = key.lowercased()
        let exact: Set<String> = [
            "core.fsmonitor", "core.pager", "core.editor", "core.sshcommand", "core.hookspath", "core.askpass",
            "diff.external", "sequence.editor", "credential.helper", "gpg.program", "gpg.ssh.program",
            "gpg.x509.program", "core.gitproxy", "uploadpack.packobjectshook",
        ]
        return exact.contains(lower) || lower.hasPrefix("pager.") || lower.hasSuffix(".textconv")
            || lower.hasSuffix(".command") || lower.hasSuffix(".cmd") || lower.hasSuffix(".clean")
            || lower.hasSuffix(".smudge") || lower.hasSuffix(".process") || lower.hasSuffix(".driver")
            || lower.hasPrefix("alias.")
    }

    /// `-c`, `--config-env` and `--exec-path=` before the subcommand can make
    /// git run any program, even for read-only subcommands.
    static func gitGlobalOptions(_ options: [String], _ ctx: inout RiskContext, _ depth: Int) {
        var index = 0
        while index < options.count {
            let word = options[index]
            index += 1
            var setting: String?
            if word == "-c" {
                setting = index < options.count ? options[index] : ""
                index += 1
            } else if word.hasPrefix("-c") {
                setting = String(word.dropFirst(2))
            } else if word == "--config-env" || word.hasPrefix("--config-env=") {
                ctx.add(.caution, "git --config-env sets a config value from the environment, and some settings run programs")
                if word == "--config-env" { index += 1 }
            } else if word.hasPrefix("--exec-path=") {
                ctx.add(.caution, "git \(word) makes git run its helper programs from another folder")
            } else if word == "-C" || word == "--git-dir" || word == "--work-tree" || word == "--namespace" {
                index += 1
            }
            guard let setting else { continue }
            let parts = setting.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let key = String(parts.first ?? "")
            let value = parts.count > 1 ? String(parts[1]) : ""
            ctx.add(.caution, "git -c \(key) changes a setting for this run, and some settings run programs")
            guard gitConfigRunsValue(key), !value.isEmpty else { continue }
            if key.lowercased().hasPrefix("alias.") {
                guard value.hasPrefix("!") else { continue }
                ctx.add(.caution, "the alias \(key.dropFirst(6)) runs a shell command")
                ctx.classifyScript(String(value.dropFirst()), depth: depth + 1)
            } else {
                ctx.add(.caution, "git -c \(key) runs a program of your choice")
                ctx.classifyScript(value.hasPrefix("!") ? String(value.dropFirst()) : value, depth: depth + 1)
            }
        }
    }

    /// Options that make even read-only subcommands write a file or run a program.
    static func gitRunsPrograms(_ sub: String, _ args: [String], _ ctx: inout RiskContext) {
        for word in args {
            let name = word.split(separator: "=", maxSplits: 1).first.map(String.init) ?? word
            if name == "--output" {
                let target = word.contains("=") ? String(word.dropFirst(name.count + 1)) : "a file"
                ctx.add(.caution, "git \(sub) --output writes to \(target)")
            } else if ["--upload-pack", "--receive-pack", "--exec"].contains(name) {
                ctx.add(.caution, "git \(sub) \(name) runs a program of your choice")
            } else if word.contains("ext::") {
                ctx.add(.caution, "an ext:: URL makes git run a command")
            } else if sub == "grep", name == "--open-files-in-pager" || (word.hasPrefix("-O") && !word.hasPrefix("--")) {
                ctx.add(.caution, "git grep -O opens the matches in a program of your choice")
            }
        }
    }
}
