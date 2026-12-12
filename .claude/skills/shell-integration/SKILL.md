---
name: shell-integration
description: Change windfall's zsh integration (shell/windfall.zsh, the wf function, the Ctrl-G widget, the failure hint, the hooks) and keep its embedded copy in Sources/WindfallCLI/ShellScript.swift byte-identical. Covers regenerating the embedded copy, the zsh script tests, the pty end-to-end scripts in Tests/e2e, and the debug-only fake model they answer from. Use when editing shell/windfall.zsh, ShellScript.swift, Tests/e2e/*.py, FakeModel.swift, `windfall init zsh`, `--emit`, `--widget`, `--edited` or `--learn`, or when wf, Ctrl-G or the hint misbehaves in a terminal.
---

# Changing the shell integration

`shell/windfall.zsh` is the zsh integration. Users load it with `eval "$(windfall init zsh)"`, which prints a copy compiled into the binary from `Sources/WindfallCLI/ShellScript.swift`. It defines `wf` (behind a `noglob` alias), the `windfall-widget` on Ctrl-G or `$WINDFALL_KEY`, a preexec and a precmd hook, `zle-line-init`, `zle-line-finish` and `zle-line-pre-redraw` hooks, a wrapper around `accept-line`, and a background `windfall prewarm`. How the user sees it: `docs/windfall-shell.md` and the README.

## Edit loop

1. Edit `shell/windfall.zsh`. Start each new function with `emulate -L zsh`, as most existing ones do, so the user's options (`ksh_arrays`, `err_return` and others) cannot change it.
2. Check the syntax: `zsh -n shell/windfall.zsh`.
3. Regenerate the embedded copy. `ShellScript.swift` is a 6-line header, the exact file inside a raw string `#"""`, one extra newline, then `"""#` and `}`. There is no generator script; this rebuilds it byte for byte:

   ```sh
   { sed -n 1,6p Sources/WindfallCLI/ShellScript.swift; cat shell/windfall.zsh; printf '\n"""#\n}\n'; } > "$TMPDIR/ShellScript.swift" && mv "$TMPDIR/ShellScript.swift" Sources/WindfallCLI/ShellScript.swift
   ```

4. Run the script tests (38, about a second once built). They source the file in `zsh -f` with a temporary HOME and `WINDFALL_BIN=/usr/bin/false`:

   ```sh
   swift test --filter 'ShellScriptTests|ShellScriptFlowTests|ShellScriptReviewTests|ShellOutcomeTests'
   ```

   `ShellScriptTests.embeddedScriptMatchesTheFile` fails when step 3 was skipped.
5. Rebuild the debug binary and check what it prints:

   ```sh
   swift build --product windfall
   diff <(.build/debug/windfall init zsh) shell/windfall.zsh && echo same
   ```

6. Run the pty checks (next section).

## Raw string traps

The embedded copy lives in a Swift raw string with one `#`, so the script must not contain:

- `"""#`, which ends the string;
- `\#` anywhere, because Swift reads it as an escape inside `#"""`: `\#t` becomes a tab and `\#(` starts an interpolation. Write a literal `#` in a zsh pattern as `[#]` or quote it.

It must also end with a newline (`ShellScriptTests.scriptCallsTheWidgetMode`). A binary built before your edit still prints the old script, so always rebuild before an e2e run.

## End-to-end checks

Both scripts start a real interactive zsh on a pseudo-terminal with a temporary HOME, ZDOTDIR, HISTFILE, WINDFALL_HOME and TMPDIR. Your own `.zshrc`, history and `~/.windfall` are never read. `vt_screen.py` turns the byte stream into what the screen shows.

```sh
python3 -I Tests/e2e/flow_e2e.py --bin .build/debug/windfall                  # wf, its keys, Ctrl-G, the hint, the outcome log: 134 checks, about 220 s
python3 -I Tests/e2e/shell_e2e.py --bin .build/debug/windfall explain rerun privacy routing outcomes
```

- `flow_e2e.py` sets `WINDFALL_FAKE_MODEL` for every shell, so it makes no model call. Its canned answers are in `fake_answers()`, each keyed by a word unique to one request. Add a check with `checks.expect(condition, "what the user sees", shell)` inside `run()`.
- `shell_e2e.py` takes check names; `--help` lists all 15. Only `explain`, `rerun`, `privacy`, `routing` and `outcomes` set the fake model. The other 10 start shells without it and without `WINDFALL_PREWARM=0`, so the integration's background `windfall prewarm` loads the on-device model. `make e2e` runs all of them. Give a new check `open_wrapped(box, WINDFALL_FAKE_MODEL=fake)` or `box.env(WINDFALL_FAKE_MODEL=fake)` when it can, and add it to `CHECKS`.
- Run both with `python3 -I`. They set `sys.dont_write_bytecode` and leave no `__pycache__`.

## The fake model

`Sources/WindfallCLI/FakeModel.swift`, compiled only under `#if DEBUG`. `WINDFALL_FAKE_MODEL` names a JSON array:

```json
[{"match": "list files", "command": "ls -1", "explanation": "Lists files."},
 {"match": "EXPLAIN_ME", "text": "An answer for wf ? or an explanation."}]
```

- A proposal comes from the first entry whose `match` is part of the request and that has a `command`.
- An explanation or answer comes from the first entry whose `match` is part of the text, the last command or the piped input, and that has a `text` (or an `explanation`).
- With no match the call fails with an error that names the request, so a check sees what was asked.
- With the fake set, `windfall prewarm` returns at once and `Composition` wires no remote, so nothing reaches the network. The eval builds its own generators and never sees the fake.
- A release binary never reads the variable and would call the real model, so point the scripts at `.build/debug/windfall`.

## Behaviour to keep

- `wf` is defined only when the name is free or is an old `alias wf=windfall`. A user's own `wf` stays (`aUserWfIsLeftAlone`).
- The `accept-line` wrapper quotes the rest of a `wf request` line that holds shell syntax, so `;`, `>` and `$` become part of the request instead of running. A `--no-history` word anywhere in the line, and leading boolean global flags (`-v`, `--verbose`, `--remote`, `--cloud`, `--brief`), are taken out of the quoted part and passed as flags in front of it, so `wf show what's here --no-history`, `wf -v find files > 100mb` and `wf --remote ? why didn't it work` keep the flags. Requests that start with an unknown flag or a quote, subcommands, and `wf explain` are left as typed. Sourcing twice wraps `accept-line` once. When `compdef` is loaded, `_windfall_complete` registers completions for `windfall` and `wf`.
- Ctrl-G is bound in the emacs, `viins` and `vicmd` keymaps, and still ends a history search, `vared` and continuation prompts.
- The widget runs windfall with stdin from `/dev/null` and stderr in a `mktemp` file that an `always` block removes. For a request or a fix after a failure it only replaces the buffer, and the user's Enter runs it. A question becomes `wf '<question>'`, quoted with `(q-)` so a pasted second line stays inside, and goes through the `wf` panel.
- `wf` puts the approved command in the prompt with `print -rz` and in history with `print -rs`: without `-r`, print reads backslash escapes, so `printf 'a\n'` would reach the prompt with a real line feed and not run (`wfPlacesTheCommandAsApproved`).
- `_windfall_line_init` presses Enter for an approved command only while the buffer still equals it. With `bang_hist` on, a command holding `!` or starting with `^` runs through `eval`, so history expansion cannot change what was approved.
- precmd stores `WINDFALL_LAST_COMMAND` and `WINDFALL_LAST_STATUS` unexported (`typeset -g +x`), `wf`, `windfall-widget` and simple direct `windfall` lines pass them to `windfall` only (precmd turns export off again before the next prompt, and `Runner` and `Rerun` strip them from child environments), skipping windfall's own lines and lines that start with a space.
- Private lines: preexec reads the line as typed from `_windfall_line_finish` (zle-line-finish), since `hist_reduce_blanks` takes the leading space and doubled blanks out of preexec's `$1`, and exports `WINDFALL_OUTCOME_ID=private` for every private line, whether or not the last prompt saw the outcome log on. A private line's capture mark keeps its leading space.
- The outcome log (`windfall outcomes`): precmd tests its marker file once per prompt and does nothing more for it while it is off. While it is on, `wf` and Ctrl-G give windfall an id in `WINDFALL_OUTCOME_ID`. For a command left in the prompt, `_windfall_outcome_preexec` decides what the next line means: the proposal, the command `wf` placed after an edit with `e` (the fourth argument of `_windfall_outcome_wait`), or an edit of either (its command word still there, and the prompt neither emptied, which `_windfall_line_redraw` notes, nor taken from history, `HISTNO != HISTCMD`), is reported at the next prompt with `windfall outcomes record ... &!`, an edited line on stdin; a stopped job (145 to 150 with a suspended job) gets no `--exit`. Anything else is `--cancelled`, without the line: nothing run, an emptied or replaced line, a line from history, a `wf` or `windfall` line or Ctrl-G (both report before windfall starts, so the new request sees it). A private line drops the report, and so does a line with a `--no-history` word (`_windfall_names_no_history`), so a line that pipes the command into `wf --no-history` is not stored as an edit, and a `wf --no-history` line in its place sends no cancel that would date it. Ctrl-G on a private line sends no cancel either. `wf --no-history` gets an id like any request, but windfall starts no record for it, so its reports change nothing (`no_history_checks` and `no_history_line_checks` in `flow_e2e.py`); Ctrl-G sends the typed line after `--`, so it takes no `--no-history`. `e` then Ctrl-C or an emptied line in `vared` is a cancel (an `always` block), and a command `wf` runs with `eval` reports its status from an `always` block, so Ctrl-C gives 130. Ids mix in the clock's microseconds, since a subshell repeats `$RANDOM` and `$$`. `ShellOutcomeTests` and the outcome checks in both e2e scripts cover it.
- OSC marks are written only when `WINDFALL_PTY` is set (inside `windfall shell`), and each ends with `;wf=$WINDFALL_PTY_TOKEN`.
- Functions call `${WINDFALL_BIN:-windfall}` on each use. `WINDFALL_KEY` and `WINDFALL_PREWARM` are read when the file is sourced, `WINDFALL_HINTS` on every prompt.

Changes to approval or to what the shell runs also fall under the `safety-critical-code` skill.
