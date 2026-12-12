# tldr-pages attribution

The recipes in `common.json` and `osx.json` are adapted from [tldr-pages](https://github.com/tldr-pages/tldr), commit `9b9b9f1c854096634999ca0dd163d284c4e7ccdc`, pages in `pages/osx` and `pages/common`. windfall uses them only when the `tldrLibrary` switch is on (roadmap item 18).

tldr-pages is made by the tldr-pages team and contributors. Its pages are licensed under the Creative Commons Attribution 4.0 International licence (CC BY 4.0, <https://creativecommons.org/licenses/by/4.0/>). These recipes are adapted from them and are shared under the same licence. The pages come with no warranty. The repository's LICENSE.md says:

> Copyright © 2014—present the tldr-pages team (https://github.com/orgs/tldr-pages/people) and contributors (https://github.com/tldr-pages/tldr/graphs/contributors).

> This work is licensed under the Creative Commons Attribution 4.0 International License (https://creativecommons.org/licenses/by/4.0/) (CC-BY).

## Changes made

- Each kept example became one recipe. The request is the example's description, with its first letter in lowercase and the mnemonic brackets and backticks removed. The command is the example's command with every `{{placeholder}}` replaced by a concrete value from the fixed tables in `tools/tldr/import_tldr.py`.
- Examples were dropped when a placeholder had no concrete value, when the command uses sudo, when it needs interactive input (an editor, a pager, a prompt, a password or a session), when it runs a tool that macOS ships only as a stub (Java, rails), when it starts a daemon, and when it does not run the tool its page is about.
- A common page that has an osx page of the same name was skipped.
- Commands were kept only when they pass `zsh -n`, find every command in /usr/bin, /bin, /usr/sbin or /sbin, run only git subcommands that this Mac's git has, use only options that the tool's man page lists (windfall's flag table), and pass windfall's other lint rules.
- The risk level of each recipe comes from windfall's risk classifier, not from tldr. Commands it rates destructive were dropped.
- Repeats of a curated windfall recipe were dropped, and so were recipes that made a `windfall suite contamination` gate fail.
- Each recipe keeps the page and line it came from (`page`, `line`) and `origin: tldr`.

Made by `python3 -I tools/tldr/import_tldr.py`. Rerunning it on the same commit, on the same macOS build and developer tools, gives the same files.

## Counts

| Step | Count |
|---|---|
| Pages read from pages/osx | 376 |
| Pages read from pages/common | 4736 |
| Common pages skipped for an osx page of the same name | 30 |
| Examples | 22707 |
| Dropped: a placeholder with no concrete value | 11295 |
| Dropped: needs sudo | 167 |
| Dropped: needs interactive input | 555 |
| Dropped: needs a tool macOS ships only as a stub (Java, rails) | 47 |
| Dropped: starts a daemon | 102 |
| Dropped: does not run the page's tool | 888 |
| Candidates | 9653 |
| Left after: not a repeat of an earlier example (same request and command) | 9610 |
| Left after: zsh -n parses it | 9610 |
| Left after: every command is a builtin or is found in /usr/bin, /bin, /usr/sbin, /sbin, and every git subcommand is one this Mac's git has | 1299 |
| Left after: every option is in its utility's flag table (roadmap item 16) | 1271 |
| Left after: no other lint error (BSD rules, read-then-truncate, stray characters) and no placeholder warning | 1267 |
| Left after: the risk classifier does not rate it destructive | 1218 |
| Left after: not a repeat of a curated recipe | 1218 |
| Left after: no contamination gate fails because of it | 1129 |
