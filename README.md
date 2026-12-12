```text
        ╭───────╮
      ╭─╯   ó   ╰─╮
    ╭─╯  ó     ó  ╰─╮    ╷ ╷ ╷ ╭┐╭ ╭┬╮ ╭─╮ ╭─╮ ╷   ╷
    │  ó    ,    ó  │ ~> │││ │ │││  ││ ├┤  ├─┤ │   │
    ╰─╮    \ /    ╭─╯    ╰┴╯ ╵ ╯╰╯ ─┴╯ ╵   ┴ ┴ ╰─╯ ╰─╯
      ╰────╮ ╭────╯      plain language -> one zsh command
           │ │           macOS 27 · on-device
     ──────╯ ╰────ó──
```

windfall turns a plain request such as "find files over 100mb in my home folder" into a zsh command for macOS. It uses Apple's on-device language model through the FoundationModels framework, so by default nothing leaves your Mac. It shows the command and how risky it is, and runs it only after you approve. In zsh the short form is `wf`:

```
$ wf rename the notes
  $ mv notes.txt notes-old.txt
  Renames notes.txt.
   CAUTION
    - mv moves files and replaces notes-old.txt if it already exists
  on-device, 1.8 s
  [enter] run  [e] edit  [p] prompt  [c] copy  [n] cancel
```

This is version 0.1.0.

## How it works

1. windfall finds up to 4 examples for your request in a library of 422 checked recipes, a separate tier of 503 library-side tldr recipes, and commands you approved before.
2. Apple's on-device model writes a command from the request, the examples and your context: the current folder, a few file names, the git branch, and the last command with its exit status.
3. A linter checks the command with `zsh -n`, looks up each command word on your PATH and catches GNU-only flags. On an error the model gets one more try.
4. A deterministic classifier, not the model, rates the command safe, caution or destructive and says why.
5. Nothing runs until you press a key.

[docs/how-it-works.md](docs/how-it-works.md) describes each step in detail.

## Requirements

- macOS 27 on a Mac that supports Apple Intelligence, with Apple Intelligence turned on and its model downloaded. `windfall doctor` says which of these is missing.
- Homebrew for the `brew` install, on an Apple silicon Mac.
- Xcode 27 to build from source. windfall is built and tested with Xcode 27.2 and Swift 6.4.2.
- zsh for `wf`, Ctrl-G and windfall shell. `windfall "request"` works from any shell.
- A network connection for the first build from source. Swift Package Manager fetches `apple/coreai-models` and its dependencies, about 230 MB under `.build`, although the `windfall` binary does not link them.

## Install

With Homebrew:

```sh
brew install mcat/tap/windfall
windfall doctor
```

This downloads a built binary and its recipe library, so it needs no Xcode and takes a few seconds. `brew upgrade windfall` gets a newer release.

### From source

```sh
git clone https://github.com/mcat/windfall.git
cd windfall
make install
windfall doctor
```

`make install` builds in release mode, which takes about 3 minutes the first time, and copies three things to `~/.local/bin`:

- `windfall`, the binary;
- `windfall_WindfallRecall.bundle`, the recipe library;
- `windfall-vm-canary`, a helper that only the eval's VM tier uses.

Make sure `~/.local/bin` is on your PATH. `make install PREFIX=/some/where` installs to `/some/where/bin` instead. windfall looks for the recipe library next to the binary, and also in `<prefix>/share/windfall` when the binary is in `<prefix>/bin`. A symlink to the binary works, because windfall follows it to the real file. If windfall finds no recipe library, it warns and works without examples.

### Check the install

`windfall doctor` checks the model, the recipes, your config and any remote endpoint. It exits 0 when the on-device model is ready and 1 when it is not:

```
windfall 0.1.0
model    AFM 3 Core, ready, context 4096 tokens, prompt budget 2800
recipes  422 in /Users/you/.local/bin/windfall_WindfallRecall.bundle/Contents/Resources/Recipes
history  /Users/you/.windfall/history.jsonl (created after the first approved run)
config   /Users/you/.windfall/config.json (not found, on-device only)
remote   not configured
fm       licence not agreed. Run "sudo fm license" once, then "fm serve --port 1976".
```

The `recipes` line names the folder windfall found, which is under Homebrew's folder after a `brew` install.

To remove windfall, run `brew uninstall windfall`, or `make uninstall` with the same `PREFIX` after an install from source. Then delete the windfall lines from `~/.zshrc`, and delete `~/.windfall`.

## Zsh setup

Add this line to `~/.zshrc`:

```sh
eval "$(windfall init zsh)"
```

It defines the `wf` function, binds Ctrl-G, prints a hint after a failed command, and loads the model in the background when a shell starts. If `wf` already means something else in your shell, windfall leaves it alone; an old `alias wf=windfall` is replaced.

Settings for the zsh integration, set before the `eval` line:

| Variable | Effect |
|---|---|
| `WINDFALL_KEY=^G` | the widget key; with another key, Ctrl-G stays zsh's abort key |
| `WINDFALL_HINTS=0` | no hint line after a failed command |
| `WINDFALL_PREWARM=0` | no model load when a shell starts |
| `WINDFALL_BIN=PATH` | a windfall binary that is not on your PATH |

The windfall binary reads three more settings from its own environment, which a plain assignment in `~/.zshrc` does not reach. Export them, also before the `eval` line, so the background prewarm uses the same folder:

- `export WINDFALL_HOME=DIR`: another folder for config, history and captured output (default `~/.windfall`);
- `export WINDFALL_RECIPES_DIR=DIR`: another recipe folder instead of the bundled one;
- `export NO_COLOR=1`: no color.

`WINDFALL_NO_SHELL=1` goes in a new terminal's environment instead, to start it without windfall shell. Under a locale that is not UTF-8, such as `LANG=C`, windfall's notes and spinner use ASCII.

## Everyday use

```sh
wf which process is listening on port 3000
wf undo my last commit but keep the changes
wf -v compress the logs folder              # show retrieved examples and every attempt
wf explain git rebase -i HEAD~3             # explain a command without running it
npm test 2>&1 | wf ?                        # diagnose piped output
wf ?                                        # explain what your last command printed
wf doctor                                   # check model, recipes, config and remote
```

`wf` alone prints a short reminder, and `windfall --help` lists every command and flag.

### wf

`wf request words` shows the command, its risk and the keys, as in the example at the top. A spinner shows within 30 ms, and the panel 2 to 3 s later on a warm model.

| Key | What happens |
|---|---|
| Enter | runs it as if you had typed it: it shows at a new prompt and runs there, so `cd`, `export`, aliases and functions work, and it goes into your history |
| `e` | opens it in the line editor; Enter runs your edit after a new risk check, and asks again only when the edit is riskier than what windfall proposed |
| `p` | puts it in your next prompt without running it |
| `c` | copies it |
| `n`, `q`, Esc, Ctrl-C, Ctrl-D | cancels; nothing runs |

- You need no quotes: everything after `wf` is the request. Enter quotes it for you when the shell would read something in it, so `wf find files > 100mb` and `wf ? why didn't it work` work as typed.
- A `wf` or `windfall` line that starts with a space stays private: the command is kept out of personal history, a command piped into `wf` included, out of windfall shell, out of the [outcome log](#outcome-log) and, with `HIST_IGNORE_SPACE`, out of zsh history.
- A command `wf` ran that exits 0 is saved to personal history, where it ranks above the bundled recipes for later requests.
- In a function or a script, `wf` runs the approved command in place with `eval`.
- The panel, answers, notes and `-v` output show a control character from the model, a captured command or piped input as text: `^[` for ESC, `^M` for a carriage return, `^?` for DEL, `\x9b` for a C1 control. Invisible format characters, such as a zero-width space or the bidi override U+202E, show as `\u200b` or `\u202e`, as zsh's `(V)` flag shows them. Such text cannot move the cursor, draw over the panel or hide part of a command. A carriage return in a command shows as `^M` even at the end of a line, since it runs. The command that runs keeps its exact bytes, and the linter asks for a typed "yes" when it holds a control character, escaped with a backslash or not, or a bidi control, even inside quotes.
- Piped input is context, so `cat error.log | wf "fix this"` works, and the command you approve gets the same input on its stdin.
- `--no-history` keeps one request out of personal history, which it neither reads nor writes, and out of the [outcome log](#outcome-log), as in `wf --no-history list big files`. In a `wf` line it may come anywhere, as in `wf ? why didn't it work --no-history`, and stays a flag when Enter quotes the request. `--remote` sends a request to your remote endpoint (see [Config and remote endpoints](#config-and-remote-endpoints)).
- `windfall "request"` works anywhere, for scripts and other shells, but it runs the command in a child zsh, so `cd` and `export` do not last.

### Ctrl-G

Ctrl-G acts on what is in the prompt and says what it is doing under the prompt. A command it makes goes into the prompt and runs only when you press Enter. Ctrl-C while windfall works gives you back what you typed.

| In the prompt | Ctrl-G |
|---|---|
| a request | replaces it with the command; a note under the prompt gives the risk when it is not safe |
| a question about the last output, such as `? why did it fail` | asks it as `wf ? why did it fail` would |
| nothing, after a command failed | puts a fix in the prompt, with a note such as `fix for exit 1: statsu → status` |
| nothing, after a command worked | prints a two-line explanation of it above the prompt |

In emacs mode Ctrl-G is zsh's abort key. windfall takes it at the prompt, in vi insert and command mode too; in a history search (Ctrl-R), in the line editor of `e` and at a `quote>` prompt it still aborts. Set `WINDFALL_KEY` to use another key.

### Fixing a failed command

A failed command gets one dim line, once:

```
  wf: exit 127, Ctrl-G to fix, wf ? to explain
```

Press Ctrl-G on the empty prompt to put a fix in the prompt, or run `wf ?` to ask what went wrong. There is no `wf fix` command: `wf fix` on its own goes to the model as an ordinary request.

There is no hint when nothing failed: Ctrl-C (exit 130), a stopped job, a closed pipe, or exit 1 from `grep`, `diff` or `test`, which means no match, files differ or false. windfall's own commands, private lines and scripts get none either. `WINDFALL_HINTS=0` turns it off.

### wf ? and questions about the output

`wf ?` explains what the last command printed. `wf ? why did it fail` and `wf which of these is biggest?` ask about it. The answer is at most six lines. When it suggests a next command, that command gets the same panel, risk check and keys as any `wf` command.

```
$ grep -rn TODO .
./tests/test_app.py:1:# TODO: test main
./src/store.py:1:# TODO: write to disk
./src/app.py:2:# TODO: parse arguments
./src/app.py:3:# TODO: load config
$ wf which of these files has the most TODOs?
grep -rn TODO .
./src/app.py
```

Fixed rules, not the model, decide that a request is about the output: it starts with `?`, names the output ("this error"), asks what happened ("what went wrong"), or points at it ("these", "which one"). `wf which file has the most TODOs`, without "these", asks for a command. `wf explain this error` is about the output too, while `wf explain tar -xzf site.tgz` explains that command.

windfall reads the output from the first of these it has:

1. piped input, as in `make 2>&1 | wf ?`;
2. what windfall shell kept (below);
3. for a read-only command such as `ls`, `git status` or `df`, a second run, after it asks `rerun ls -la to read its output? [y/N]`;
4. otherwise the command and its exit status alone.

Outside `wf`, quote the `?`: `windfall '?'`. [docs/windfall-shell.md](docs/windfall-shell.md) has the full rules.

### windfall shell

Most terminals, Warp included, give other programs no way to read what a command printed. `windfall shell` runs your zsh inside windfall, on a pseudo-terminal, and keeps the output of your last 20 commands, so `wf ?` and the Ctrl-G fix can read it. It is opt-in.

To turn it on, put these lines at the top of `~/.zshrc`, above the `eval` line, whose hooks mark where each command's output starts and ends:

```zsh
if [[ -o interactive && -z $WINDFALL_PTY && -z $WINDFALL_NO_SHELL ]] &&
   command -v windfall >/dev/null && windfall shell --check 2>/dev/null; then
  exec windfall shell
fi
```

- To turn it off, delete those lines, or start one terminal with `WINDFALL_NO_SHELL=1`. If windfall shell cannot start, you get your plain zsh.
- `windfall shell --status` says whether it is on and how much is kept, and `windfall shell --help` prints the lines above.
- With the release build, a keystroke echoes in 0.10 ms instead of 0.07 ms, and a new terminal reaches its prompt in 51 ms instead of 23 ms.
- It has not been tried with Warp's own shell integration. If Warp's blocks look wrong, try `windfall shell --login`, or turn it off.

[docs/windfall-shell.md](docs/windfall-shell.md) explains how it works and what it keeps.

### Prewarm

A new shell loads the model in the background with `windfall prewarm`, with no output. One prewarm runs at a time and none starts within 2 minutes of the last, so opening many tabs costs one load. `WINDFALL_PREWARM=0` turns it off. Run `windfall prewarm` by hand to see how long the load takes.

### Outcome log

`windfall outcomes on` starts a log of what became of each command windfall proposes, so you can see how well it works for you. It is off by default, stays on your Mac, and nothing reads it but `windfall outcomes`.

```sh
windfall outcomes on                 # start logging; off stops it
windfall outcomes summary            # accept, edit and cancel rates by risk and by mode
windfall outcomes show --last 5      # the newest records
windfall outcomes export --out ~/windfall-drafts.jsonl   # draft eval cases from commands that ran
windfall outcomes forget             # delete the log
```

- Each proposal adds one line to `outcomes.jsonl`: the request and the command with secrets redacted, which model wrote it and in how many attempts, the risk, the lint errors left, what you chose (run, edit, put in prompt, copy, cancel), the edited command, the exit status when known, whether you asked again within 60 s of a cancel, an edit or a failure in the same shell, the time of the request to the minute, when the record was last written to the second, the process id of the shell that asked, and how long the proposal took. Requests you cancelled and requests that failed are kept too.
- `windfall "request"` sees the exit status of the commands it runs. For a command `wf` or Ctrl-G leaves in your prompt, the zsh integration records in the background what the next line you run means for it. Run as proposed, it gets its exit status. Changed and run, with its command word still there, or run as you changed it with `e` in the `wf` panel, it counts as an edit, and the line you ran is kept, redacted, with its exit status. Not run (Ctrl-C, an emptied prompt, a line from history, a line with another command word, or another `wf`, `windfall` or Ctrl-G), it counts as a cancel, and the line you ran instead is not kept. A job you stop with Ctrl-Z gets no exit status. With the log off, the integration only checks for its marker file at each prompt.
- A line that starts with a space is never logged, even when the log was turned on in another terminal since your last prompt. Run, or Ctrl-G typed, while a command windfall left waits in the prompt, it leaves that command's record as it was: no edit, no exit status and no cancel, so the log does not show when you made the private request.
- A request with `--no-history` is not logged either: `wf --no-history ...`, `windfall --no-history ...`, and `wf --no-history ? ...` for a command the answer suggests. A line with `--no-history` in it also leaves a waiting command's record as it was, as a private line does, so `<command> | wf --no-history ...` typed after a proposal is not kept as an edit of it. Ctrl-G takes the whole line as the request, so there start the line with a space instead.
- `wf outcomes ...` works too. `windfall outcomes summary` also gives the share of commands that exited non-zero, how often a proposal escalated to your remote endpoint was accepted, and how many records can become draft eval cases.
- `windfall outcomes export --out FILE` turns records whose command ran into draft eval cases, one JSON line each, in a new file with mode 0600. Give it a path outside any git repository, such as `~/windfall-drafts.jsonl`: export says so when the file is in a git working tree, where `git add -A` would stage it. It never overwrites a file, and `--dry-run` only counts. A draft comes from a command that ran as proposed and exited 0, or from one you edited that exited 0: then your edit is the reference and the proposal a near miss. Cancelled and failed requests, and commands with no known exit status, are counted, not exported. `--since 2026-11-01` (a UTC day), `--mode panel` and `--decision edit` (or `run`) narrow the drafts. A draft holds the request and the command as the log stores them, secrets redacted, the risk classifier's level for the command that ran and the proposal's, the day, the mode, `"source": "outcome-log"` and notes on what a reviewer must add before it can join an eval file: a fixture and its setup, patterns, references checked in the sandbox, and made-up names in place of your own paths and names. It holds nothing the record does not, so no folder path and no file listing.
- Drafts hold your own requests and commands. They stay on your Mac, and they must not be committed as they are: a case made from one uses made-up names and a fixture, and you decide which of your requests may become cases. The [eval-cases skill](.claude/skills/eval-cases/SKILL.md) says how to turn one into a case.

## Privacy and stored data

With no `remote` entry in `config.json`, windfall opens no network connection, and the model runs on your Mac.

windfall keeps these files in `~/.windfall`, or in the folder that `export WINDFALL_HOME=DIR` names. Every file windfall writes there has mode 0600, and none is written through a symbolic link or a hard link. A folder windfall creates gets mode 0700, and so does any missing folder above it. When the folder is called `.windfall`, windfall takes group and other permissions away from it, so a `~/.windfall` an older version made with your default permissions is fixed; `history.jsonl` and `shell-tip-shown` from an older version are tightened to 0600 the next time windfall reads them. windfall never adds a permission: a `~/.windfall` you made read-only stays read-only, and saving fails. An access control list that a parent folder passes down and that allows access is removed from what windfall creates. A `WINDFALL_HOME` folder that already existed under another name, such as your home folder, keeps its mode, so give windfall a folder of its own. In such a folder windfall also leaves alone a `history.jsonl` or an `outcomes.jsonl` with lines that are not windfall's, an `outcomes-on` that is not an empty file of yours, and a `capture/` that holds anything but its session folders.

| Path | What it holds | How to remove it |
|---|---|---|
| `history.jsonl` | requests and the commands you approved that exited 0, the newest 2000, secrets redacted; destructive commands are never saved | delete the file; `--no-history` skips it, and the outcome log, for one request |
| `history.jsonl.lock` | empty; held while windfall adds an entry, so two shells that approve at once both keep theirs | by hand |
| `capture/` | windfall shell's last 20 outputs per terminal, at most 64 KB each, secrets redacted, in files only you can read | deleted when that shell exits; `wf forget` deletes all of it at once, and only the files windfall wrote there |
| `config.json` | your settings; windfall never writes it | by hand |
| `prewarm.lock` | the time of the last model load | by hand |
| `shell-tip-shown` | a marker for the daily windfall shell tip | by hand |
| `outcomes.jsonl` | only after `windfall outcomes on`: one line per proposal, cancelled and failed ones included, except private lines and requests with `--no-history`, the newest 5000: the request and the commands with secrets redacted, what you chose and the exit status (see [Outcome log](#outcome-log)) | `windfall outcomes forget`, which also deletes a temporary copy an interrupted write left |
| `outcomes.jsonl.lock` | empty; held while windfall writes the outcome log | by hand |
| `outcomes-on` | an empty marker: the outcome log is on while it exists | `windfall outcomes off` |

- Secret redaction replaces tokens of known shapes (GitHub, GitLab, Slack, OpenAI, Anthropic, AWS access keys, Stripe, Google, npm, Docker, Hugging Face, JWTs), private keys, passwords after the flags of common tools such as `--password`, `mysql -p` and `curl -u`, the password in a URL's `user:password@`, and values after names such as `password=`, `token:` or `API_KEY=`, with placeholders such as `<redacted-github-token>`, before anything is saved or sent to a remote model. It does not catch every secret: a variable named `DB_PASS` or `PW`, a token as a URL's user name (`https://TOKEN@host`), `ssh-keygen -N`, an unknown header, or a password written in a sentence stay as you typed them, so keep those out of requests, the more so with the outcome log on. When you ask for a command, your request, piped input and last command reach the on-device model as they are, and the command you run is never changed.
- The zsh integration keeps your last command line and its exit status in the shell (`WINDFALL_LAST_COMMAND` and `WINDFALL_LAST_STATUS`, unexported) and passes them only to `windfall` (which strips them before running any approved or rerun command), so other programs started from that shell do not inherit them. Lines that start with a space are left out.
- Commands that `wf` runs go into zsh's own history, like typed ones.
- On a remote call windfall sends the request with its context, after redaction: the current folder path, up to 20 file names, the git branch and whether it has uncommitted changes, the last command and its status, piped input, the retrieved examples (personal history included) and, for questions, the captured output.
- Captured output and piped input can hold text written to mislead the model. The risk classifier and your approval still decide what runs.

`wf forget` deletes captured output only, and `windfall outcomes forget` the outcome log only, not a drafts file you exported. To remove everything, run `brew uninstall windfall` or `make uninstall`, delete the windfall lines from `~/.zshrc`, delete `~/.windfall`, and delete any drafts file you exported with `windfall outcomes export`.

## Config and remote endpoints

`~/.windfall/config.json` is optional. Without it windfall uses the on-device model only. With a `remote` entry, windfall can send a request to an OpenAI-style Chat Completions endpoint when the on-device result still has errors, or every time:

```json
{
  "remote": {
    "baseURL": "http://127.0.0.1:1976/v1",
    "model": "pcc",
    "apiKeyEnv": null,
    "headers": {}
  },
  "escalate": "onFailure"
}
```

| Key | Default | Meaning |
|---|---|---|
| `remote.baseURL` | required | the API prefix, `https://` or `http://`; windfall appends `/chat/completions` |
| `remote.model` | `pcc` | the model name sent to the server; with `fm serve`, `pcc` (Private Cloud Compute) or `system` |
| `remote.apiKeyEnv` | none | the name of an environment variable whose value is sent as `Authorization: Bearer <value>`, over https or to this Mac only |
| `remote.headers` | `{}` | extra headers, sent as they are, over https or to this Mac only |
| `remote.provider` | from the host | the label windfall shows; `fm` for `127.0.0.1`, `localhost` and `::1` |
| `escalate` | `onFailure` | `never`, `onFailure` or `always`; ignored without `remote` |

- `--remote` (or `--cloud`) sends one request to the remote, whatever `escalate` says.
- Keep a key in the environment variable that `apiKeyEnv` names; windfall never stores its value. A key in `headers` sits in plain text in `config.json`.
- Use `https://` for any endpoint that is not on this Mac. Over `http://`, windfall sends the API key and `headers` only to this Mac: `localhost`, `127.0.0.0/8` or `::1`, read from the URL's host. Only these exact forms count: `localhost.`, `127.1`, `0x7f.1` and `::ffff:127.0.0.1` reach this Mac too but get no key. To another host it sends the request without them, unencrypted, and prints `plain http to HOST, so no API key or headers are sent; use https` once per run.
- Any other scheme, such as `ws://`, is refused and nothing is sent: windfall prints `The remote's baseURL uses ws://, so nothing is sent; use https (or http for this Mac).`
- windfall does not follow a redirect from the remote, since the key and headers would go to a URL it never checked. A redirect shows as `The remote model returned HTTP 307`; put the final URL in `baseURL`.
- windfall ignores unknown keys. It ignores a file it cannot parse, with a warning, and runs on-device only until you fix it.
- `windfall doctor` sends `GET <baseURL>/models`, with the key and headers on the same terms and without following a redirect, to check that the remote answers, and shows the same warning for a plain `http://` remote on another host or a scheme windfall refuses.

Apple's `fm serve` is the intended endpoint. Agree to its licence once with `sudo fm license`, then run `fm serve --port 1976` in a Terminal.app window. The `pcc` model refuses to run when `fm` was started from any other app, other terminals included, with "Private Cloud Compute is not available in this context". `windfall doctor` shows whether the licence is agreed and whether the remote answers.

## Troubleshooting

Run `windfall doctor` first. `wf -v request` shows the retrieved examples and every attempt, which helps when a command comes out wrong.

| Message | What to do |
|---|---|
| `Apple Intelligence is off. Turn it on in System Settings > Apple Intelligence & Siri.` | turn it on, then wait for the model to download |
| `The on-device model is still downloading or getting ready. Try again in a few minutes.` | wait, then run `windfall doctor` again |
| `This Mac does not support Apple Intelligence.` | windfall needs a Mac that supports Apple Intelligence |
| `windfall: no recipe library found, so commands get no examples. ...` | keep `windfall_WindfallRecall.bundle` next to the binary: run `brew reinstall windfall` or `make install` again, or export `WINDFALL_RECIPES_DIR` |
| `windfall: ignoring /Users/you/.windfall/config.json: ...` | fix the JSON; until then windfall runs on-device only |
| `on-device did not answer within 30 s` | the model stalled, often on a busy Mac; try again |
| `The request and its context are too long for the on-device model. Try a shorter request.` | shorten the request or the piped input |
| `no last command to fix. Load the zsh integration: ...` | add `eval "$(windfall init zsh)"` to `~/.zshrc` and open a new terminal |
| `--remote needs a "remote" entry in ...` | add a `remote` entry to `config.json` |
| `Could not reach the remote model: ...` or `The remote model returned HTTP <code>: ...` | check the endpoint with `windfall doctor`; for `pcc`, start `fm serve` from Terminal.app |
| `windfall: plain http to HOST, so no API key or headers are sent; use https` | change `remote.baseURL` to `https://`, or run the server on this Mac and use `127.0.0.1` |
| `The remote's baseURL uses ws://, so nothing is sent; ...` | change `remote.baseURL` to `https://`, or `http://127.0.0.1` for a server on this Mac |
| `The remote model returned HTTP 301` (or 302, 307, 308) | the server redirects; put the URL it redirects to in `remote.baseURL` |
| `... history.jsonl has N lines that are not windfall history, so windfall leaves it alone ...` | `WINDFALL_HOME` names a folder with a `history.jsonl` of its own; set `WINDFALL_HOME` to a folder for windfall alone |
| `... capture holds files windfall did not write, so windfall leaves it alone` | the same for a `capture/` folder; windfall shell then runs without capturing |
| `windfall shell: not a terminal`, or another reason from `windfall shell --check` | windfall shell needs a terminal, and does not start inside Emacs, with `TERM=dumb` or inside another windfall shell |
| the terminal stays in raw mode after `kill -9` of windfall shell | run `stty sane` |

## Limits

- The on-device model has a 4096-token context. Long piped input is cut to its first and last lines, and the folder listing and examples are trimmed to fit.
- The on-device model sometimes stalls when the Mac is busy. windfall gives up on a call after 30 seconds.
- The risk classifier reads the command text only. It does not look at the file system, so it cannot tell whether `mv` will overwrite something.
- Safe and caution commands need one keypress before they run, and destructive commands or commands with remaining lint errors require a typed "yes". Safe commands do not run without asking.
- If you confirm an edit that lowers or keeps the same risk in `wf`, it runs on Enter; edits that introduce lint errors or raise the risk ask again under the policy.
- Private Cloud Compute cannot be used directly from a third-party binary: it needs a managed entitlement that only Apple's own tools have. windfall reaches it only through `fm serve`.
- Commands you run from Ctrl-G are not added to personal history. windfall learns their exit status only for the outcome log, while it is on.
- `wf ?` reads only what the terminal showed, and keeps it only inside windfall shell; a program that writes to a file or draws a full screen is not seen. Answers on long output take longer: about 7 s on a 200-line build log against about 3 s on one line, under load.

## Contributing

[CONTRIBUTING.md](CONTRIBUTING.md) covers setup, tests, the checks a pull request needs, and the rules for changes behind feature switches and for eval data. Coding agents also read [AGENTS.md](AGENTS.md) and the skills in [.claude/skills/](.claude/skills/).

The measurement work has its own pages. [docs/eval.md](docs/eval.md) covers `windfall eval`, the suites, the sandbox runner, the execution grader, the VM tier, the baselines and the roadmap results. [docs/stand-in-models.md](docs/stand-in-models.md) covers `windfall-lab` and local stand-in models.

## Security

Report a vulnerability privately, as [SECURITY.md](SECURITY.md) describes, and not in a public issue.

## Licence

windfall is licensed under the Apache License 2.0; see [LICENSE](LICENSE). The bundled tldr-pages recipes are under CC BY 4.0, and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) has the notices for third-party material.
