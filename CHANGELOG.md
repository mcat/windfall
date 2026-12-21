# Changelog

What changed in each release of windfall, newest first. Versions follow [semantic versioning](https://semver.org), and each one has a tag and a page under [releases](https://github.com/mcat/windfall/releases).

## Unreleased

No changes to the program since 0.1.0.

## 0.1.0 - 2026-12-12

The first release.

- `windfall "request"`, `wf` and Ctrl-G turn a plain-language request into one zsh command, which runs only after you approve it.
- `wf ?` answers questions about the last output, and `windfall shell` is the opt-in capture shell.
- A recipe library with BM25 retrieval, a linter and a deterministic risk classifier check every command.
- Installs with `brew install mcat/tap/windfall` or from source. Needs macOS 27 on an Apple silicon Mac with Apple Intelligence turned on.
