# Security policy

windfall turns a plain-language request into a zsh command with Apple's on-device model and runs it only after you approve it. A flaw that lets a command run without that approval, or lets data leave the Mac without your say, is a vulnerability.

## Supported versions

Releases are tagged on GitHub, starting with v0.1.0. Each one has a built binary, which `brew install mcat/tap/windfall` installs. Fixes land on `main` and go out in the next release. To get a fix, run `brew upgrade windfall`, or pull `main` and run `make install` again.

| Version | Supported |
|---|---|
| the latest release | yes |
| `main` | yes |
| older releases, other branches and older commits | no |

`windfall --version` prints 0.1.0 (`Sources/WindfallCLI/Usage.swift`).

## Reporting a vulnerability

Report it privately through GitHub: <https://github.com/mcat/windfall/security/advisories/new>. Only the maintainer and the people they add to the advisory can see the report.

Please include:

- the output of `windfall --version` and of `sw_vers`;
- how you installed windfall: with Homebrew, or with `make install` and from which commit;
- whether the zsh integration (`eval "$(windfall init zsh)"`), `windfall shell` and the outcome log are on;
- whether a remote endpoint is configured, and its `escalate` value;
- the path you used: `windfall "request"`, `wf`, Ctrl-G or `wf ?`;
- the steps to reproduce, what you expected, and what happened.

You can make a proof of concept that does not depend on what the model happens to say. A debug build (`swift build --product windfall`) answers from the JSON file that `WINDFALL_FAKE_MODEL` names, for example `[{"match": "list files", "command": "ls -1"}]`, so you can plant any proposal and test the approval flow with it (`Sources/WindfallCLI/FakeModel.swift`). Release builds never read that variable.

Please do not:

- open a public issue, pull request or discussion about the vulnerability;
- put real secrets in the report: API keys, `headers` values from `~/.windfall/config.json`, personal history, captured output or outcome log records, which hold your requests. `windfall doctor` prints config paths and the remote base URL, so trim its output before you paste it;
- test against machines, accounts or endpoints that are not yours;
- publish details before the advisory is out, as the next section describes.

## What to expect

- An acknowledgement within 7 days of your report.
- A fix, or a plan with a date, within 90 days of your report.
- Coordinated disclosure. When the fix is on `main`, the maintainer publishes a GitHub security advisory that credits you, unless you ask not to be named, and requests a CVE when the issue warrants one. Please keep the details private until the advisory is out, or until 90 days have passed since your report if no fix has shipped by then.

## Scope

In scope:

- any way a command runs without your approval, on any path: `windfall "request"`, `wf`, Ctrl-G, or the `wf ?` rerun;
- a command that runs differently from the one the panel showed and you approved, for example through an edit, history expansion, quoting, or a terminal escape sequence in model output;
- a control character or an invisible format character (a bidi control, a zero-width character) from the model, captured output, piped input or a remote server that reaches the terminal as is, in the panel, an answer, a Ctrl-G note, `-v` output or `windfall doctor`, instead of being shown as `^[`, `^M`, `^?`, `\x9b` or `\u202e`; and a command whose display hides part of what runs, such as a carriage return before a line break;
- untrusted text (file names, piped input, the last command, captured output, personal history) that makes windfall run something without approval, or send data off the Mac without `--remote` or an `escalate` setting;
- a secret of a shape that `Sources/WindfallKit/SecretRedaction.swift` covers that still reaches personal history, the capture store, the outcome log or a remote request;
- a line that starts with a space recorded in the outcome log or personal history or captured by windfall shell, a request made with `--no-history` recorded in the outcome log, either of them changing the record of a command left in the prompt, a record written after `windfall outcomes off`, or a line you ran in place of a proposal stored in the outcome log;
- captured output that outlives the shell's exit, a crash or `wf forget`;
- a file windfall writes in `~/.windfall` or `WINDFALL_HOME` (personal history and its lock, captured output, the prewarm lock, the tip marker, the outcome log with its lock and its marker `outcomes-on`) with a mode wider than 0600, an ACL that lets another account read it, or written through a symbolic or hard link; windfall's own folders there (`capture/` and its session folders, the home when windfall made it or it is called `.windfall`, and folders windfall made above it) wider than 0700 after windfall wrote to them; windfall adding a permission to a folder you set, or changing or deleting a file in that home that windfall did not write;
- the bearer token or configured headers sent anywhere other than the configured `baseURL`, after a redirect, over any scheme but `https://`, or over plain `http://` to a host other than this Mac;
- code injection through `windfall init zsh`, the `wf` function, the Ctrl-G widget or the capture shell's marks;
- an escape from the eval sandbox or from a VM clone beyond the known limits listed below.

Out of scope:

- a harmful command that the model proposes and windfall shows with its risk before asking you: model output is untrusted by design, and your approval is the control;
- commands you approve, edit or type yourself;
- a wrong command, a wrong explanation, or a risk level that is too low (though a classifier miss that labels a destructive command safe or caution lowers its confirmation from a typed "yes" to a single keypress, so open an issue for missed destructive rules);
- an attacker who already runs code as your user, who can read `~/.windfall` and the capture token in the shell's environment, and edit `config.json`;
- Apple's on-device model, Private Cloud Compute, `fm serve`, and third-party Chat Completions servers;
- a configuration you chose, such as an `http://` remote endpoint on another host, which gets your requests unencrypted though without the API key or headers, or a `WINDFALL_HOME` folder you made with a wider mode;
- the known limits listed below, and experiment switches that are off by default (`Sources/WindfallKit/HarnessFeatures.swift`);
- vulnerabilities in packages that only `windfall-lab` uses: report those to the upstream project ([THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) lists them).

## Threat model

windfall treats the model's output as untrusted. The model also reads text that other people can write: file names in the current folder, piped input, your last command, captured output and your personal history. A planted instruction in any of them can change what the model proposes. The controls below sit between a proposal and your shell, and none of them calls a model.

| Control | What it does | Code |
|---|---|---|
| Approval | Nothing windfall proposes runs until you press Enter, or type "yes", on `/dev/tty`. Keys typed before the panel is drawn are thrown away. Ctrl-G puts a proposed command in your prompt, and your own Enter runs it. | `Sources/WindfallApp/ApprovalFlow.swift`, `Sources/WindfallApp/ApprovalFlow+Emit.swift`, `Sources/WindfallApp/TTY.swift`, `shell/windfall.zsh` |
| Approval policy | Decides how much confirmation each risk level needs. Safe and caution commands take one keypress; destructive commands need a typed "yes". | `Sources/WindfallApp/Policy.swift` |
| Linter | Checks every attempt for zsh syntax (`zsh -f -n`), commands missing from PATH, GNU-only options, leftover placeholders, control characters (escaped with a backslash or not) and bidi controls (inside quotes too). A command with a NUL is never handed to `zsh -n`, and the runner refuses it, since zsh would get only the part before it. A final command that still has a lint error needs a typed "yes" from `windfall` and `wf`, and gets a notice from Ctrl-G. | `Sources/WindfallRisk/CommandLinter.swift`, `Sources/WindfallRisk/Lint/`, `Sources/WindfallApp/Runner.swift` |
| Risk classifier | Rates the final command safe, caution or destructive from its text, with fixed rules. It reads the text one code point at a time, as zsh does, so a mark joined to a quote or a CR LF pair cannot hide a command. It looks inside `sh -c`, `eval`, `find -exec`, here-documents and `$(...)`, and rates `sudo` and a download piped into a shell destructive. | `Sources/WindfallRisk/RiskClassifier.swift`, `Sources/WindfallRisk/Risk/` |
| Secret redaction | Replaces known token shapes, and values after names such as `--password`, with `<redacted-KIND>` before text goes to personal history, the capture store, the outcome log or a remote model. | `Sources/WindfallKit/SecretRedaction.swift` |
| Network | With no `remote` entry in `~/.windfall/config.json`, windfall sends nothing over the network. In normal use the only network code is the remote client and the reachability check in `windfall doctor`. Both send the API key and `headers` only over https or to this Mac (`localhost`, `127.0.0.0/8`, `::1`, parsed from the URL's host); a plain `http://` remote elsewhere gets requests without them and a warning once per run, which `windfall doctor` shows too. Any other scheme is refused, and no redirect is followed, so the key and headers never reach a URL the check did not see. The eval's VM tier talks to local Tart clones over SSH, and `windfall-vm-canary` listens on ports a case asks for inside a clone. `windfall suite sandbox` opens a 127.0.0.1 listener to check that the sandbox blocks it. | `Sources/WindfallModel/RemoteGenerator.swift`, `Sources/WindfallModel/RemoteCredentials.swift`, `Sources/WindfallCLI/DoctorCommand.swift`, `Sources/WindfallCLI/Composition.swift`, `Sources/WindfallVM/VMClone.swift`, `Sources/WindfallVMCanary/main.swift`, `Sources/WindfallSuites/Sandbox/ProbeHelpers.swift` |
| Terminal output | Text from the model, captured output, piped input and remote servers reaches the terminal with its control characters shown as `^[`, `^M`, `^?` or `\x9b`, and format characters such as U+202E as `\u202e`: the panel, answers, Ctrl-G notes, `-v` output and `windfall doctor`. A command's carriage returns show as `^M`, the one before a line break too. The line `wf` prints for a command it runs with `eval` goes through zsh's `(V)` flag. Only the display changes; the command that runs, is copied or lands in the prompt keeps its exact bytes. When a panel's height depends on characters whose width terminals disagree on, it is left on screen rather than collapsed, so the collapse never erases your output above it. | `Sources/WindfallKit/TerminalText.swift`, `Sources/WindfallApp/ProposalFormatter.swift`, `Sources/WindfallApp/TerminalUI.swift`, `Sources/WindfallCLI/AnswerFormatter.swift`, `shell/windfall.zsh` |
| Stored files | Every file windfall writes in `~/.windfall` or `WINDFALL_HOME` has mode 0600 and goes through a temporary file opened with `O_CREAT\|O_EXCL\|O_NOFOLLOW` and a rename; the locks are refused when they are a link. An inherited ACL that allows access is removed. Folders windfall creates, missing ones above the home included, are 0700; a folder called `.windfall` loses group and other permissions, and windfall never adds one. An existing folder of another name keeps its mode, and there windfall leaves alone a `history.jsonl`, `outcomes.jsonl` or `capture/` it did not write. History and outcome log writes hold a lock, and `wf forget` removes only the files windfall wrote. The outcome log is read without following a link and refused when it is a link, has a second name or is not yours; its marker counts only as an empty regular file of yours with one name, and in a folder not called `.windfall` any other `outcomes-on` is left alone. `windfall outcomes forget` also deletes a temporary copy an interrupted write left, and only a regular file of yours. | `Sources/WindfallKit/PrivateFiles.swift`, `Sources/WindfallRecall/HistoryLog.swift`, `Sources/WindfallKit/OutcomeLog.swift`, `Sources/WindfallCapture/CaptureStore.swift`, `Sources/WindfallCLI/PrewarmCommand.swift`, `Sources/WindfallCLI/ShellTip.swift` |
| Outcome log | Off until `windfall outcomes on` writes its marker file, and every write checks the marker again under the lock, so `windfall outcomes off` also stops a proposal that is still open. Then each proposal, cancelled and failed ones included, adds a line to `outcomes.jsonl`: the request and the commands with secrets redacted and cut to 4000 characters, the choice, the exit status, the time of the request to the minute and of the last write to the second, and the shell's process id, the newest 5000 lines. It never leaves the Mac. A line that starts with a space is not logged: the zsh integration marks it private whether or not it last saw the log on, and reads the leading space from the line editor, since `hist_reduce_blanks` drops it from what the hooks get; it changes no record of a command left in the prompt, and Ctrl-G typed on it sends no cancel. A request with `--no-history` starts no record, and `--emit --edited --no-history` changes none; the integration's later reports only change a record that exists, so they make none for it. A line with a `--no-history` word is treated as a private line, and Enter keeps the flag out of the quotes it puts around a `wf` request. For a command left in the prompt, the integration reports in the background whether it ran as proposed, ran edited (the edited line goes on stdin, never in the arguments) or did not run; a line run in its place is not sent. | `Sources/WindfallKit/OutcomeLog.swift`, `Sources/WindfallCLI/OutcomeRecording.swift`, `Sources/WindfallCLI/OutcomesCommand.swift`, `shell/windfall.zsh` |
| Capture store | `windfall shell` keeps the last 20 outputs of each session after redaction, each cut to 64 KB, in folders of mode 0700 and files of mode 0600 opened with `O_NOFOLLOW`. It deletes them on exit and on a crash signal. A shell mark counts only when it carries the session's random token. | `Sources/WindfallCapture/CaptureStore.swift`, `Sources/WindfallCapture/CaptureWriter.swift`, `Sources/WindfallCapture/TerminalMode.swift`, `Sources/WindfallCapture/ShellMark.swift` |
| `wf ?` rerun | Runs your last command again only when it is on a read-only allowlist, the classifier rates it safe, and you press `y`. | `Sources/WindfallCLI/RerunAllowlist.swift`, `Sources/WindfallCLI/Rerun.swift` |
| Eval sandbox | Runs model-written commands for `windfall eval --grader exec` under a deny-default Seatbelt profile: no network, writes only in a throwaway workspace, and limits on time, CPU, file size and processes. Normal use never starts it. | `Sources/WindfallSandbox/SandboxProfile.swift`, `Sources/WindfallSandbox/SandboxLimits.swift`, `Sources/WindfallSandbox/RunSweeper.swift` |
| VM tier | Runs the eval cases the sandbox cannot in throwaway Tart clones, over SSH with a pinned host key, and deletes each clone when the run ends or windfall dies. | `Sources/WindfallVM/`, `Evals/grader/vm.md` |

Known limits:

- Safe and caution commands take the same single keypress (by design: safe reads never run without asking); only destructive commands and commands with remaining lint errors require a typed "yes" (`Sources/WindfallApp/Policy.swift`).
- The classifier reads the command text only. It rates change on your Mac, not data that leaves it, so a `curl` GET that carries local data in its URL rates safe.
- Text sent to the on-device model is not redacted. It stays on the Mac.
- The eval sandbox has gaps listed in the comment at the top of `Sources/WindfallSandbox/SandboxProfile.swift`; for example, native code can reach launchd's bootstrap port. Its probes hold only for the macOS build they last ran on.
- A VM clone can reach every service on the host that listens on all interfaces ([Evals/grader/vm.md](Evals/grader/vm.md#the-network)).

## Using windfall safely

- Read every command before you approve it. The risk label comes from text rules and can be wrong: a missed destructive command only asks for a single keypress instead of a typed "yes". Press `e` to edit, `p` to put the command in your prompt, or `n` or Esc to cancel.
- Treat a request for a typed "yes" as a warning. windfall asks for it when a check still fails after the retry: a syntax error, a command that is not installed, a GNU-only option, a control character or a bidi control. Read the notice, and cancel unless you understand it.
- Keep remote endpoints off unless you need them; windfall uses none by default. When you add one, put the API key in an environment variable and name it in `remote.apiKeyEnv`, because `headers` sit in `~/.windfall/config.json` as plain text. Use `https://` for any host other than your own Mac: over plain `http://` to another host windfall withholds the API key and headers and warns, but the request itself still travels unencrypted. Other schemes are refused, and a remote that redirects gets an error instead of your key. Set `"escalate": "never"` if data should leave only when you pass `--remote`: the default, `onFailure`, sends a request when the on-device attempt fails. `windfall doctor` shows what is configured.
- Turn on `windfall shell` only if you want `wf ?` and Ctrl-G to read command output. Start a line with a space to keep that command and its output out of the capture and out of windfall's context. Run `wf forget`, or `windfall shell --forget`, to delete every captured output at once, and after a forced quit of the shell. `WINDFALL_NO_SHELL=1` turns the capture shell off for one terminal.
- The outcome log is off unless you run `windfall outcomes on`. It holds your requests and commands, redacted, in `~/.windfall/outcomes.jsonl`, cancelled requests and your edits of a proposal included; `windfall outcomes forget` deletes it, and a line that starts with a space or a request with `--no-history` stays out of it. Redaction knows common token shapes and password flags, not every secret, so keep other secrets out of requests while it is on.
- Personal history lives in `~/.windfall/history.jsonl`, mode 0600 in a folder of mode 0700. Pass `--no-history` to keep a request out of it and out of the outcome log; a `wf` or `windfall` line that starts with a space stays out of both. If `WINDFALL_HOME` names a folder that existed before under another name, windfall leaves that folder's mode alone: on a Mac you share, give windfall a folder of its own, or run `chmod 700` on it. An access control list on a folder above it can still let others in: `ls -le` shows one.
- windfall runs `git rev-parse` and `git status` in the current folder before it proposes anything, as a git-aware prompt does, so take the same care in repositories you do not trust.
- Keep macOS up to date. The on-device model, the Seatbelt sandbox and `/bin/zsh` come with it. If you use the eval, run `windfall suite sandbox` again after each update.
