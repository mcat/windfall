import WindfallKit

// Rules for git. Read-only subcommands are safe; anything that can lose
// uncommitted work or rewrite shared history is destructive.

extension RiskRules {
    static let gitReadOnly: Set<String> = [
        "status", "log", "diff", "show", "blame", "annotate", "rev-parse", "rev-list", "shortlog", "describe",
        "ls-files", "ls-tree", "ls-remote", "cat-file", "grep", "whatchanged", "help", "version", "count-objects",
        "fsck", "for-each-ref", "name-rev", "merge-base", "check-ignore", "check-attr", "show-ref", "show-branch",
        "var", "cherry", "range-diff", "diff-tree", "diff-files", "diff-index", "verify-commit", "verify-tag",
        "--version", "--help", "-h",
    ]

    static func evaluateGitRule(_ name: String, _ args: [String], _ ctx: inout RiskContext, _ depth: Int) -> Bool {
        guard name == "git" else { return false }
        let start = firstNonOption(args, from: 0, valueLetters: ["C", "c"],
                                   valueLongs: ["--git-dir", "--work-tree", "--namespace", "--config-env"])
        gitGlobalOptions(Array(args[..<start]), &ctx, depth)
        guard start < args.count else {
            ctx.readOnly("git")
            return true
        }
        let sub = args[start]
        let rest = expandGitOptions(Array(args[(start + 1)...]), for: sub)
        gitRunsPrograms(sub, rest, &ctx)
        if gitReadOnly.contains(sub) {
            ctx.readOnly("git \(sub)")
            return true
        }
        switch sub {
        case "reset": gitReset(rest, &ctx)
        case "clean": gitClean(rest, &ctx)
        case "checkout": gitCheckout(rest, &ctx)
        case "restore": gitRestore(rest, &ctx)
        case "switch": gitSwitch(rest, &ctx)
        case "push": gitPush(rest, &ctx)
        case "branch": gitBranch(rest, &ctx)
        case "stash": gitStash(rest, &ctx)
        case "tag": gitTag(rest, &ctx)
        case "remote":
            let verb = rest.first(where: { !$0.hasPrefix("-") })
            if verb == nil || verb == "show" || verb == "get-url" {
                ctx.readOnly("git remote")
            } else {
                ctx.add(.caution, "git remote \(verb!) changes the configured remotes")
            }
        case "config":
            let scan = ArgumentScanner(rest)
            let reads = scan.longFlags.contains(where: { $0.hasPrefix("--get") }) || scan.has("--list") || scan.has("l")
                || ["get", "list"].contains(scan.positionals.first ?? "")
                || (scan.positionals.count == 1 && !scan.has("--unset") && !scan.has("--unset-all"))
            if reads { ctx.readOnly("git config") } else { ctx.add(.caution, "git config changes git settings") }
        case "reflog":
            let verb = rest.first ?? "show"
            if verb == "expire" || verb == "delete" {
                ctx.add(.destructive, "git reflog \(verb) removes reflog entries, the safety net for lost commits")
            } else {
                ctx.readOnly("git reflog")
            }
        case "filter-branch", "filter-repo":
            ctx.add(.destructive, "git \(sub) rewrites every commit in the history")
        case "rebase":
            ctx.add(.caution, "git rebase rewrites commits on the current branch")
        case "rm":
            let scan = ArgumentScanner(rest)
            if scan.has("f") || scan.has("--force") {
                ctx.add(.destructive, "git rm -f deletes files even when they have uncommitted changes")
            } else if scan.has("--cached") {
                ctx.add(.caution, "git rm --cached stops tracking files but keeps them on disk")
            } else {
                ctx.add(.caution, "git rm deletes tracked files from the working tree")
            }
        case "update-ref":
            if rest.contains("-d") {
                ctx.add(.destructive, "git update-ref -d deletes a ref directly")
            } else {
                ctx.add(.caution, "git update-ref moves a ref directly")
            }
        case "worktree":
            let scan = ArgumentScanner(rest)
            let verb = scan.positionals.first ?? "list"
            if verb == "list" {
                ctx.readOnly("git worktree list")
            } else if verb == "remove", scan.has("f") || scan.has("--force") {
                ctx.add(.destructive, "git worktree remove --force deletes a worktree with uncommitted changes")
            } else {
                ctx.add(.caution, "git worktree \(verb) changes worktrees")
            }
        case "submodule":
            let verb = rest.first(where: { !$0.hasPrefix("-") }) ?? "status"
            if verb == "status" || verb == "summary" {
                ctx.readOnly("git submodule \(verb)")
            } else if verb == "foreach" {
                let script = rest.drop(while: { $0 != "foreach" }).dropFirst().filter { $0 != "--recursive" && $0 != "--quiet" && $0 != "-q" }
                ctx.add(.caution, "git submodule foreach runs a command in every submodule")
                ctx.classifyScript(script.joined(separator: " "), depth: depth + 1)
            } else {
                ctx.add(.caution, "git submodule \(verb) changes submodules")
            }
        case "commit":
            let amend = rest.contains("--amend")
            ctx.add(.caution, amend ? "git commit --amend replaces the last commit" : "git commit records a new commit")
        default:
            ctx.add(.caution, "git \(sub) changes the repository")
        }
        return true
    }

    private static func gitReset(_ args: [String], _ ctx: inout RiskContext) {
        let scan = ArgumentScanner(args)
        if scan.has("--hard") {
            ctx.add(.destructive, "git reset --hard discards uncommitted changes")
        } else if scan.has("--merge") || scan.has("--keep") {
            ctx.add(.caution, "git reset moves the branch and updates files that have no local changes")
        } else {
            ctx.add(.caution, "git reset moves the branch or unstages files; your changes stay in the working tree")
        }
    }

    private static func gitClean(_ args: [String], _ ctx: inout RiskContext) {
        let scan = ArgumentScanner(args, valueLetters: ["e"], valueLongs: ["--exclude"])
        if scan.has("n") || scan.has("--dry-run") {
            ctx.readOnly("git clean -n")
        } else if scan.has("f") || scan.has("--force") {
            var reason = "git clean -f permanently deletes untracked files"
            if scan.has("d") { reason += " and directories" }
            if scan.has("x") || scan.has("X") { reason += ", including ignored files" }
            ctx.add(.destructive, reason)
        } else if scan.has("i") || scan.has("--interactive") {
            ctx.add(.caution, "git clean -i asks before deleting untracked files")
        } else {
            ctx.add(.caution, "git clean deletes untracked files when cleaning is allowed in git config")
        }
    }

    private static func gitCheckout(_ args: [String], _ ctx: inout RiskContext) {
        let scan = ArgumentScanner(args, valueLetters: ["b", "B"], valueLongs: ["--orphan"])
        if scan.sawDoubleDash, !scan.afterDoubleDash.isEmpty {
            ctx.add(.destructive, "git checkout -- \(list(scan.afterDoubleDash)) discards uncommitted changes to those files")
        } else if scan.positionals.contains(".") {
            ctx.add(.destructive, "git checkout . discards every uncommitted change in this directory")
        } else if scan.has("f") || scan.has("--force") {
            ctx.add(.destructive, "git checkout -f throws away local changes")
        } else if scan.has("b") || scan.has("B") {
            ctx.add(.caution, "git checkout -b creates and switches to a branch")
        } else {
            ctx.add(.caution, "git checkout switches branches or, given a file, discards its changes")
        }
    }

    private static func gitRestore(_ args: [String], _ ctx: inout RiskContext) {
        let scan = ArgumentScanner(args, valueLetters: ["s"], valueLongs: ["--source"])
        let staged = scan.has("S") || scan.has("--staged")
        let worktree = scan.has("W") || scan.has("--worktree")
        if staged && !worktree {
            ctx.add(.caution, "git restore --staged unstages files; the changes stay in the working tree")
        } else {
            ctx.add(.destructive, "git restore discards uncommitted changes to \(list(scan.positionals))")
        }
    }

    private static func gitSwitch(_ args: [String], _ ctx: inout RiskContext) {
        let scan = ArgumentScanner(args, valueLetters: ["c", "C"])
        if scan.has("f") || scan.has("--force") || scan.has("--discard-changes") {
            ctx.add(.destructive, "git switch --discard-changes throws away local changes")
        } else {
            ctx.add(.caution, "git switch changes the current branch")
        }
    }

    private static func gitPush(_ args: [String], _ ctx: inout RiskContext) {
        let scan = ArgumentScanner(args, valueLetters: ["o"], valueLongs: ["--push-option", "--repo", "--receive-pack", "--exec"])
        if scan.has("f") || scan.has("--force") {
            ctx.add(.destructive, "git push --force overwrites the remote branch and can delete other people's commits")
        } else if scan.longFlags.contains(where: { $0.hasPrefix("--force-with-lease") || $0 == "--force-if-includes" }) {
            ctx.add(.destructive, "git push --force-with-lease still rewrites the remote branch history")
        } else if scan.has("--mirror") {
            ctx.add(.destructive, "git push --mirror makes the remote match exactly, deleting refs it does not have locally")
        } else if scan.has("d") || scan.has("--delete") {
            ctx.add(.destructive, "git push --delete removes branches or tags on the remote")
        } else if let spec = scan.positionals.dropFirst().first(where: { $0.hasPrefix("+") }) {
            ctx.add(.destructive, "the + in \(spec) force-pushes and can overwrite remote commits")
        } else if let spec = scan.positionals.dropFirst().first(where: { $0.hasPrefix(":") && $0.count > 1 }) {
            ctx.add(.destructive, "pushing \(spec) deletes that branch on the remote")
        } else {
            ctx.add(.caution, "git push publishes commits to the remote")
        }
    }

    private static func gitBranch(_ args: [String], _ ctx: inout RiskContext) {
        let scan = ArgumentScanner(args, valueLetters: ["u", "t"], valueLongs: ["--set-upstream-to", "--format", "--sort", "--points-at"])
        let names = list(scan.positionals)
        let force = scan.has("f") || scan.has("--force")
        if scan.has("D") || ((scan.has("d") || scan.has("--delete")) && force) {
            ctx.add(.destructive, "git branch -D deletes \(names) even if it is not merged")
        } else if scan.has("d") || scan.has("--delete") {
            ctx.add(.caution, "git branch -d deletes \(names) if it is fully merged")
        } else if scan.has("M") || scan.has("C") {
            ctx.add(.caution, "git branch -\(scan.has("M") ? "M" : "C") can overwrite an existing branch")
        } else if scan.has("m") || scan.has("c") || scan.has("--move") || scan.has("--copy") {
            ctx.add(.caution, "git branch renames or copies a branch")
        } else if scan.has("u") || scan.has("--set-upstream-to") || scan.has("--unset-upstream") || scan.has("--edit-description") {
            ctx.add(.caution, "git branch changes branch settings")
        } else {
            let listing = scan.hasAny("alrv", "--list", "--all", "--remotes", "--contains", "--no-contains",
                                      "--merged", "--no-merged", "--points-at", "--show-current", "--verbose")
            if scan.positionals.isEmpty || listing {
                ctx.readOnly("git branch")
            } else {
                ctx.add(.caution, "git branch creates \(names)")
            }
        }
    }

    private static func gitStash(_ args: [String], _ ctx: inout RiskContext) {
        let verb = args.first ?? "push"
        switch verb {
        case "list", "show":
            ctx.readOnly("git stash \(verb)")
        case "drop":
            ctx.add(.destructive, "git stash drop deletes a stash entry; getting it back needs git fsck")
        case "clear":
            ctx.add(.destructive, "git stash clear deletes every stash entry")
        default:
            ctx.add(.caution, "git stash \(verb) moves uncommitted changes in or out of the stash")
        }
    }

    private static func gitTag(_ args: [String], _ ctx: inout RiskContext) {
        let scan = ArgumentScanner(args, valueLetters: ["m", "F", "u", "n"], valueLongs: ["--sort", "--format", "--contains", "--points-at"])
        if scan.has("d") || scan.has("--delete") {
            ctx.add(.caution, "git tag -d deletes \(list(scan.positionals))")
        } else if scan.positionals.isEmpty || scan.has("l") || scan.has("--list") {
            ctx.readOnly("git tag")
        } else if scan.has("f") || scan.has("--force") {
            ctx.add(.caution, "git tag -f replaces an existing tag")
        } else {
            ctx.add(.caution, "git tag creates \(list(scan.positionals))")
        }
    }
}
