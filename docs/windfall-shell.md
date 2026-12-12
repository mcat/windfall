# windfall shell and wf ?

`wf ?` explains what your last command did, from what it printed. Most terminals, Warp included, give other programs no way to read a command's output, so windfall can capture it itself: `windfall shell` runs your zsh inside windfall, on a pseudo-terminal, and keeps the output of your last 20 commands. It is opt-in. Without it, `wf ?` still works from piped input, or by running a read-only command again after asking.

## Use

```sh
make            # fails
wf ?            # what happened, what stands out, and a Next: command to approve
wf ? why did it fail
ls -la
wf which of these is biggest?
npm test 2>&1 | wf ?          # piped output, with or without windfall shell
```

An answer is at most six short lines, fitted to the terminal width. A dim first line says which command it is about, with its exit status when it failed. When the output was too long for the model's 4096-token window, windfall keeps its start, its end and any error lines from the middle, and says so.

When the answer suggests a command, it comes with the usual approval panel. Under the `wf` function an approved command runs in your shell, as any `wf` command does; nothing runs without your approval, and the risk classifier rates it first.

Ctrl-G on an empty prompt, after a command that worked, prints a two-line explanation above the prompt (`windfall explain --brief`). With a question about the output typed in the prompt, such as `? why did it fail`, Ctrl-G asks it with `wf` instead of making a command: windfall tells the widget it is a question with exit status 12, without asking the model, and the widget runs `wf '? why did it fail'`, quoted, as if you had typed it.

### Which requests are about the output

windfall decides without the model. A request is about the last output when it:

- starts with `?`;
- names the output: "the output", "this error", "the message", "the above";
- asks what happened: "why did ...", "what went wrong", "what does EACCES mean";
- points at it with it, this, that, these, those or them, or "the first one", "which one".

"this folder", "this week" or "files that are big" do not count, and neither does a pronoun with something before it to stand for: in "find the log files and sort them by size", "them" is the log files, so that request makes a command. A question ("which of these is biggest?") always goes to the output. An action ("kill it", "delete them") uses the output only when windfall has captured some; otherwise windfall makes a command as before. The table in `Tests/WindfallCLITests/OutputRouterTests.swift` lists the cases.

### Where the output comes from

1. Piped input, when you pipe something in.
2. What windfall shell captured, when its newest entry is the command zsh reports as the last one, with the same exit status. A capture from another terminal also needs the same folder. windfall's own calls are never captured, so asking twice explains the same command.
3. Otherwise, if the last command is on a short read-only list (`ls`, `git status`, `git log`, `git diff`, `git show`, `df`, `du`, `ps`, `lsof`, `cat`, `head`, `tail`, `find`, `grep` and a few more) and the risk classifier rates it safe, windfall asks: `rerun ls -la to read its output? [y/N/q]`. Only one simple command qualifies: no pipes, redirects, `;`, `&&` or `$(...)`, no forms that change things, such as `git branch NAME` or `find -delete`, and no forms that never end, such as `tail -f`, `docker logs -f` or `iostat 1`. Keys typed before the question do not answer it; `y` runs it, `n` or Enter answers without it, and Ctrl-C, Esc or `q` stops. While it runs again, a spinner says so, and Ctrl-C stops it; after 10 s windfall stops it and says so.
4. Otherwise the answer uses the command and its exit status alone, with a tip about windfall shell at most once a day.

For a listing (`ls -l`, `du`), windfall counts the entries and finds the largest and newest itself, and gives those facts to the model, which does not do that reliably on its own. For grep-style output (`path:line:text`, `path:text`, or `grep -c`'s `path:count`) it counts the matching lines per file the same way, so "which of these files has the most TODOs?" names the right file.

## Turn it on

Put these lines at the top of `~/.zshrc`, before anything slow. Everything above them runs twice, once in the shell that starts windfall and once inside it.

```zsh
if [[ -o interactive && -z $WINDFALL_PTY && -z $WINDFALL_NO_SHELL ]] &&
   command -v windfall >/dev/null && windfall shell --check 2>/dev/null; then
  exec windfall shell
fi
```

`windfall shell --check` exits 0 only when it can start: a terminal on stdin and stdout, not already inside windfall shell, TERM not `dumb`, not inside Emacs, a zsh to run, a pseudo-terminal to open, and a capture folder it can write. If anything still fails at start, windfall starts your plain zsh in its place, with `WINDFALL_NO_SHELL=1`, so a new terminal always gets a shell and the lines above cannot loop.

Also keep `eval "$(windfall init zsh)"` in `.zshrc`. Its hooks write the marks windfall shell reads (below); without them nothing is captured.

Other commands:

```sh
windfall shell --status    # is it on in this terminal, and how much is kept
windfall shell --forget    # delete every captured output (also: wf forget)
windfall shell --help      # these lines
```

## Turn it off

Delete the lines from `.zshrc`, or start a terminal with `WINDFALL_NO_SHELL=1` set. Typing `exit` leaves windfall shell as it leaves zsh: with the `exec` line the terminal closes, as it would with a plain shell.

## What is kept

- Only inside windfall shell, and only commands that run there. windfall's own calls, and commands that start with a space (as with zsh's HIST_IGNORE_SPACE), are not kept. A `wf` line that starts with a space counts as one: the command it runs is not kept either.
- Plain text: escape codes removed, progress bars collapsed to their last state, and for a full-screen program such as less or vim one line that says it ran.
- Secrets redacted with the same rules as personal history (`SecretRedaction`): tokens, keys, passwords in flags and URLs.
- At most 64 KB per command, keeping its start and end.
- The last 20 commands of each shell, in `~/.windfall/capture/<session>/` (or under `$WINDFALL_HOME`): `last.json` and `history.jsonl`, mode 0600, in folders with mode 0700, none written through a symbolic link. The windfall folder above them is 0700 too when windfall made it or it is called `.windfall` ([Privacy and stored data](../README.md#privacy-and-stored-data)). A session's folder is deleted when its shell exits, and when windfall shell crashes. Folders that a shell killed with SIGKILL left behind are deleted when the next windfall shell starts, or when `wf ?` in another terminal looks for output.
- `wf forget` deletes all of it. A running windfall shell notices and drops what it had in memory too.
- Only what windfall wrote is deleted: `last.json`, `history.jsonl` and their temporary copies in each session folder, then the folders they leave empty. A folder that holds anything else stays as it is. When `WINDFALL_HOME` names a folder that is not called `.windfall`, such as your home folder, and it already has a `capture/` holding anything but session folders, windfall shell leaves it alone and starts plain zsh with a note.

Captured output reaches the model only when you ask (`wf ?`, a question, Ctrl-G). It goes in the prompt, never in the instructions, between `<shell-data>` delimiters with angle brackets escaped. The roadmap item 11 experiment found that delimiters did not reduce followed prompt injections, so they are not a defence: output can contain text written to mislead the model, and the deterministic risk classifier and your approval decide what runs, as for every command. With a remote model configured, captured output is sent there only under `--remote` or `escalate`, after redaction.

## How it works

windfall shell opens a pseudo-terminal, starts your zsh on it as the session leader, puts your terminal in raw mode and copies bytes both ways, unchanged and in order. Keystrokes go through as they arrive; Ctrl-C, Ctrl-Z and job control work because the inner terminal handles them; window size changes are passed on; SIGCONT puts raw mode back. The terminal mode is restored on every way out: a normal exit, `exit()`, a crash (SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGABRT), SIGHUP and SIGTERM. Only SIGKILL of windfall itself cannot be caught; the shell that started it gets the terminal back and resets it at its next prompt (or run `stty sane`).

The zsh integration marks the output (only when `WINDFALL_PTY` is set). Each mark but OSC 7 ends with `;wf=<token>`, a random token windfall shell gives its zsh in `WINDFALL_PTY_TOKEN`:

| When | Mark |
|---|---|
| preexec | `ESC ] 6973 ; windfall ; cmd ; <base64 of the command line> ; wf=<token> BEL`, then `ESC ] 133 ; C ; wf=<token> BEL` |
| precmd | `ESC ] 133 ; D ; <exit status> ; wf=<token> BEL`, then `ESC ] 7 ; file://host/dir BEL` and `ESC ] 133 ; A ; wf=<token> BEL` |

A mark without the session's token, as in a replayed terminal recording, text fetched with curl, or a remote shell over ssh, is output like any other, so it can neither end a capture nor flood the store. An OSC 7 while a command runs is ignored for the same reason. (A program you run can read the token from its environment; such a program could as well write the capture files, which are yours.) Commands that finish while a write is pending join it, so a burst of them costs one write. The marks pass through to your terminal too; terminals ignore OSC 6973, and those that understand OSC 133 ignore the extra field. windfall reads them from the stream as it copies it (a mark may be split across reads at any byte), keeps the bytes between C and D in a bounded buffer (256 KB from each end), and hands each finished command to a background queue that cleans and stores it, so the shell never waits. zsh's PROMPT_SP filler, which lands before the D mark, is removed so a last line without a newline is kept. A second C before D starts the output again; the `wf` function uses it so a command it runs is captured as itself.

## Measured

With macOS 27.2 and the release build, through a real pseudo-terminal, with zsh's line editor on:

| | plain zsh | windfall shell |
|---|---|---|
| keystroke echo, p50 / p95 (200 keys) | 0.07 / 0.09 ms | 0.10 / 0.14 ms |
| `cat` of a 50 MB file, wall time (3 runs) | 0.45 s (110 MB/s) | 0.58 s (86 MB/s) |
| first prompt, through the `.zshrc` lines (9 runs) | 23 ms | 51 ms |

Every byte passes two terminal line disciplines instead of one; that is still far more than a terminal draws. With the on-device model, under load from another process using it, `wf ?` drew its header and spinner in 11 to 30 ms, and answered in about 2.5 s for a short output and about 6.8 s for a 200-line build log, most of it the model reading the longer prompt. The debug build's `Tests/e2e/shell_e2e.py` measures the same pass-through and speed checks.

## Tests

```sh
swift test --filter 'WindfallCaptureTests|OutputRouterTests|RerunAllowlistTests|LastOutputTests|OutputPromptTests|MatchFactsTests'
make e2e    # both pty harnesses on the debug build; most shell_e2e checks load the model
```

The e2e script runs everything with a temporary HOME, ZDOTDIR, HISTFILE, WINDFALL_HOME and TMPDIR, and checks byte-identical pass-through, speed, less, resizing, job control, the capture store, kill -9 of the shell, a crash, the plain-shell fallback, the rerun offer, forged marks, private `wf` lines, the outcome log, and `wf ?`, questions, Ctrl-G and plain requests with the debug-only fake model (`WINDFALL_FAKE_MODEL`). Only the `explain`, `rerun`, `privacy`, `routing` and `outcomes` checks set the fake model. The other 10 start shells without it, so the zsh integration runs `windfall prewarm`, which loads the on-device model when Apple Intelligence is on. `python3 -I Tests/e2e/shell_e2e.py --bin .build/debug/windfall explain rerun privacy routing outcomes` runs the five model-free checks.

## Limits

- Not tried in Warp itself, which starts its own shell integration in the shell it launches; windfall passes its bytes through unchanged, so it should keep working, but check your blocks after turning windfall shell on.
- A command's output is what reached the terminal: a program that writes straight to a file or to `/dev/tty` of another terminal is not seen, and text a full-screen program drew is not kept.
- Output is captured as the terminal showed it, so a command whose output scrolled with cursor movement (some progress displays) is kept as its final state.
