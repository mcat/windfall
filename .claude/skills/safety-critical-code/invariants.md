# Safety invariants, with the code that holds them

Reference for the `safety-critical-code` skill. Paths are from the repository root. Each line is a property a change must keep; the file named is where it lives today.

## Paths that run a command

| Path | Who runs it | Approval | Code |
|---|---|---|---|
| `windfall "request"` | windfall, as `/bin/zsh -c <command>` in the cwd | Enter, or a typed "yes" when lint errors remain | `Sources/WindfallApp/Runner.swift`, `Sources/WindfallApp/ApprovalFlow.swift` |
| `wf request` (`windfall --emit`) | the user's shell: the command goes into the next prompt and `_windfall_line_init` presses Enter; inside a function or script, or when `!` could change it, `eval` runs it in place | Enter in windfall's panel, or a typed "yes" | `shell/windfall.zsh`, `Sources/WindfallApp/ApprovalFlow+Emit.swift`, `Sources/WindfallApp/EmitAction.swift` |
| Ctrl-G with a request | nothing; the command replaces the zle buffer | the user's own Enter | `shell/windfall.zsh`, `ApprovalFlow.swift` |
| Ctrl-G with a question | the buffer becomes `wf '<question>'`, quoted with `(q-)` so a pasted second line stays inside | a suggested command goes through the `wf` panel | `shell/windfall.zsh`, `Sources/WindfallCLI/AnswerCommand.swift` |
| Ctrl-G after a failure | nothing; a fix replaces the zle buffer | the user's own Enter | `shell/windfall.zsh`, `Sources/WindfallCLI/FixCommand.swift` |
| `wf ?` rerun | windfall, as `zsh -f -c` on the user's own last command, stdin from `/dev/null`, pagers off, stopped at 10 s or 512 KB | `y` on `/dev/tty`, offered only for an allowlisted read-only command the classifier rates safe | `Sources/WindfallCLI/Rerun.swift`, `Sources/WindfallCLI/RerunAllowlist.swift` |

`windfall --learn` saves a command the shell already ran and runs nothing (`Sources/WindfallCLI/EditedCommand.swift`).

## Approval

- `ApprovalPolicy.decide` (`Sources/WindfallApp/Policy.swift`) returns `.confirm` for `.safe` and `.caution`, and `.confirmTyped` for `.destructive` (across `.direct` and `.widget`). `.autoRun` and `.refuse` also exist in the flow.
- Keys and typed answers are read from `/dev/tty`, never stdin. With no controlling terminal windfall cancels (`TerminalUI.swift`, `TTY.swift`).
- Keys typed before a prompt is drawn are discarded with TCSAFLUSH; the mode switch happens before the prompt is written, so a key pressed as it shows is kept (`TTY.swift`).
- A typed answer counts only when the trimmed, lowercased line is "yes" (`TerminalUI+Keys.swift`).
- Keys: Enter runs; `e` edits, `p` puts the command in the next prompt, `c` copies; `n`, `q`, Esc, Ctrl-C and Ctrl-D cancel; other keys are ignored.
- A final command that still has a lint error needs the typed "yes" in direct and `wf` modes; in Ctrl-G mode it gets a notice and lands in the buffer.
- Lint errors that guard the display (`Sources/WindfallRisk/Lint/CharacterRules.swift`): a control character anywhere, after a backslash too (`echo \<ESC>c` still sends ESC c), and a bidi control (U+202A to U+202E, U+2066 to U+2069), inside quotes too.
- A command with a NUL is never given to `zsh -n` (`ZshSyntaxChecker.isCheckable`; Process raises an uncaught exception for it) and never runs (`Runner.run`, `Rerun.run`): a C string ends at the NUL, so zsh would run only the part before it. `Runner.run` and `Rerun.run` strip `WINDFALL_LAST_COMMAND`, `WINDFALL_LAST_STATUS`, `WINDFALL_OUTCOME_ID`, `WINDFALL_SHELL_NAMES` and `WINDFALL_RUN_AT_PROMPT` from the child process environment.
- Direct-mode edit: the new line is classified again, the policy decides again, and the keys are asked again (`ApprovalFlow.swift`).
- `wf`-mode edit (`vared`, then `windfall --emit --edited`): it runs without a second question only when unchanged, safe, or no riskier than the proposal; otherwise the new risk is shown and the policy asks (`ApprovalFlow+Emit.swift`).
- With `bang_hist` on, a command holding `!` or starting with `^` runs through `eval`, so history expansion cannot change what was approved (`shell/windfall.zsh`).
- `_windfall_line_init` runs the left command only while the buffer still equals it.
- An approved command that exits 0 is saved to personal history unless it is destructive. History is classified again on every load and destructive entries are dropped (`Composition.withSafeHistory`).
- Before approval windfall runs only `git rev-parse` and `git status --porcelain` with short limits (`ContextCollector.swift`), `zsh -f -n -c` for the syntax check, and `pbcopy` on `c`.

## Text on the terminal

`Sources/WindfallKit/TerminalText.swift`.

- Model text, captured and remembered commands, piped input and remote server text reach the terminal through `TerminalText.visible`: C0 controls in caret notation (`^[`, `^M`, `^I`, `^J`), DEL as `^?`, C1 controls (U+0080 to U+009F) as `\x9b`, format characters (general category Cf: bidi controls, zero-width characters, U+FEFF, tags) and U+2028 and U+2029 as `\u202e` (`\U000e0041` above U+FFFF), as zsh's `(V)` flag shows them (`TerminalText.isHidden`). Plain text, wide characters and combining marks are unchanged, and showing twice changes nothing more.
- Line feeds stay only where the layout prints lines itself: the panel splits a command into indented lines at line feeds only, with a carriage return before one shown as `^M`, since zsh runs it (`TerminalText.commandLines`, `ProposalFormatter.commandLines`); an explanation splits with `TerminalText.visibleLines`, and notices and errors keep their lines (`keepingNewlines`), both dropping the CR of a CR LF pair. Widget notes, spinner messages, risk reasons, issue lines and the footer are one line each.
- Escape before cutting to a width: the rerun spinner's command (`AnswerCommand.rerunMessage`) is shown, then cut to 40 characters, and each spinner line is cut to the terminal (`Spinner.line`), so it never wraps and each tick clears it.
- The collapse after a `wf` choice moves up only a row count that holds for every width a terminal may give the panel's characters (`TerminalUI.rows`, `widthRange`, `columnRange(of:)`): exact for ASCII, marks and the CJK ranges every terminal draws two wide, one or two columns for anything else. When that count is uncertain, or a line may be exactly as wide as the terminal, the panel stays: too many rows would erase the user's output above it.
- Where it applies: the panel and its collapsed line, the edited and typed-"yes" panels, notices (`TerminalUI`), the widget note (`ProposalFormatter.widgetNote`, `FixRequest.note`), the spinner, `wf ?` answers, headers and errors (`AnswerFormatter.parse`, `Notes`, `AnswerCommand.briefText`), `explain` (`ExplainCommand.briefText`), the rerun question, `-v` (`Verbose`), error messages (`ProposeCommand.fail`, `WindfallCLI.main`), recipe warnings (`RecipeStore.standardError`) and `windfall doctor` (`DoctorCommand.render`).
- Only the display changes. The command that runs, `EmitAction.standardOutput`, the zle buffer, the clipboard and `AnswerFormatter.Answer.next` keep their exact bytes.
- The `wf` function prints the command it runs with `eval` through `${(V)__wf_cmd}` (`shell/windfall.zsh`). The zle buffer and `zle -M` show control characters themselves.

## Files in the windfall home

`Sources/WindfallKit/PrivateFiles.swift`.

- Every file windfall writes in `$WINDFALL_HOME` or `~/.windfall` is 0600: `history.jsonl` (`HistoryLog.append`), `history.jsonl.lock` (`PrivateFiles.lock`), `shell-tip-shown` (`ShellTip.shown`), `prewarm.lock` (`PrewarmLock.acquire`, `O_NOFOLLOW` and `fchmod`), the outcome log `outcomes.jsonl`, its `outcomes.jsonl.lock` and its marker `outcomes-on` (`OutcomeLog`), and the capture files. `config.json`, `vm/` and `models/` are read, never written.
- `PrivateFiles.write` writes a temporary `.<name>.<pid>.tmp` opened with `O_CREAT|O_EXCL|O_NOFOLLOW`, sets 0600 with `fchmod` whatever the umask, removes an inherited ACL that allows access (`removeGrantingACL`), and renames it over the file, so a link at the file's path is replaced, not followed.
- The locks (`PrivateFiles.lock`, `PrewarmLock.acquire`) are opened with `O_NOFOLLOW` and refused unless they are a regular file you own with one link (`isPlainFileOfYours`): a hard link at `prewarm.lock` would have its content replaced by the timestamp.
- `PrivateFiles.prepareHome`: a missing home, and every missing folder above it, is created 0700 and loses an inherited ACL that allows access; an existing real folder loses group and other bits, never gains one, only when it is called `.windfall` and is the user's own, so a read-only `~/.windfall` stays read-only and the write fails; any other existing folder keeps its mode; a home that is a link to a folder is used and never changed; anything else is refused.
- `PrivateFiles.makeFolder` (`capture/` and the session folders): created 0700, or an existing one loses group and other bits with `fchmodat(AT_SYMLINK_NOFOLLOW)`; a link, a non-folder, or a folder whose mode cannot be set is refused.
- Reads tighten what an older version left wide: `HistoryLog.load` tightens a history whose every line is a recipe and a `.windfall` home (`PrivateFiles.tighten(file:)`, `tightenHome`), `ShellTip.due` the marker. Only a regular file you own with one link, and only bits taken away.
- The outcome log (`Sources/WindfallKit/OutcomeLog.swift`, roadmap item 10) is off unless the marker `outcomes-on` is an empty regular file of yours with one name (`OutcomeLog.isMarker`); `windfall outcomes on` writes it with `PrivateFiles.write`, `off` unlinks a file or link there in a `.windfall` home and only the marker in any other, where `on` and `off` leave any other `outcomes-on` alone (`PrivateFileError.notWindfalls`), and `config.json` is never touched. Every write (`append`, `update`, `forget`) holds `outcomes.jsonl.lock` from the read to the write and goes through `PrivateFiles.write`; `append` and `update` check the marker again under the lock and write nothing when it is gone, so a proposal open during `off` and `forget` leaves no file; `forget` also unlinks leftover `.outcomes.jsonl.<pid>.tmp` copies that are regular files of yours with one link; the log is read with `O_NOFOLLOW` and `fstat`, and refused (`PrivateFileError.notWindfalls`) when it is a link, a hard link, someone else's or not a regular file. In a home not called `.windfall`, a log with lines that are not records is left alone (`OutcomeLogError.notWindfalls`). The request, the command and an edited command are redacted with `SecretRedaction`, then cut to 4000 characters, inside `OutcomeLog` on every write, and the newest 5000 lines are kept. Each record keeps when it was last written (`ended`, to the second) and the asking shell's pid (`shell`, windfall's parent); the re-ask flag compares a request with the record that ended last in the same shell among the newest 64 lines, not with the file's modification time. `windfall outcomes show` prints them through `TerminalText.visible`.
- `windfall outcomes export --out PATH` (`Sources/WindfallCLI/OutcomeExport.swift`) reads the log as `load` does and writes nothing in the home. An `--out` that ends in a slash (a folder) or starts with a dash (a flag) is refused before the log is read (`OutcomeExport.outProblem`). It makes a new file at PATH only (`OutcomeExport.writeNew`): opened with `O_CREAT|O_EXCL|O_NOFOLLOW`, so an existing file, a folder or a link there, dangling or not, is refused and left as it is; mode 0600 with `fchmod` whatever the umask, and an inherited ACL that allows access removed; a write that fails unlinks the file it made, and only that file (same device and inode). A draft is made only from a record whose command ran and exited 0 (`OutcomeExport.verdict`), carries the record's text redacted once more (`SecretRedaction` changes nothing the second time) and nothing the record does not hold, and is sent nowhere; the terminal gets only counts and the path, through `TerminalText.visible`, and a line when the file is in a git working tree (`OutcomeExport.gitWorkTree`: a `.git` above it, links resolved; no git command runs).
- The zsh integration tests the marker once per prompt and does nothing else for the log while it is off. A line that starts with a space is read from zle's buffer (`hist_reduce_blanks` strips it from preexec's `$1`) and exports `WINDFALL_OUTCOME_ID=private` whether or not the last prompt saw the log on, so windfall does not log it. While the log is on, `wf` and Ctrl-G give windfall a 16-hex-digit id, and a command left in the prompt is reported with `windfall outcomes record` in the background (`&!`): run as proposed, or as the command `wf` placed after an edit with `e`, or run as an edit of either (same command word, prompt never emptied nor taken from history), any line other than the proposal going on stdin, never in the arguments; anything else, including a `wf`, `windfall` or Ctrl-G call, is `--cancelled` and the line run instead is never sent. A private line is never reported, and Ctrl-G typed on one sends no `--cancelled` (`windfall-widget`).
- A request with `--no-history` stays out of the outcome log on every path, as a private line does: `OutcomeDraft.start` (`Sources/WindfallCLI/OutcomeRecording.swift`) takes the request's `GlobalOptions` and returns nil under `noHistory` before it looks at the log, for `windfall "request"`, `--widget`, `--emit`, the fix (`--widget --fix`, `--emit --fix`) and the Next command of `wf ?`, and `EditedOutcome.record` changes nothing under `--emit --edited --no-history`. The zsh integration still gives `wf --no-history` an id and reports on it (`--emit --edited`, `outcomes record --exit`, `--changed`, `--cancelled`), but those only change a record that exists (`OutcomeLog.update`), so none is made. Ctrl-G sends the typed line after `--`, so it has no `--no-history`; a leading space keeps it out. In the shell, a line with a `--no-history` word (`_windfall_names_no_history`: alone, quoted, or next to `;`, `&`, `|`, a parenthesis, `<`, `>` or a backquote) is never reported, as a private line: the record of a command left in the prompt gets no `--changed` line holding that request and no `--cancelled` that would date it (`_windfall_outcome_preexec`). Enter keeps every `--no-history` word of a `wf` line out of the quotes it puts around the request and passes it as a flag in front of them, wherever it was typed (`_windfall_accept_line`), so the flag works whatever the request says. `NoHistoryOutcomeTests`, `NoHistoryOutcomeBinaryTests`, `LabRoutingTests`, `ShellOutcomeTests`, `ShellScriptReviewTests`, and `no_history_checks` and `no_history_line_checks` in `flow_e2e.py` cover it.
- Personal history gets nothing from a line the zsh integration marked private (`WINDFALL_OUTCOME_ID=private`): `ProposeCommand.historyRecorder` returns nil for it, as under `--no-history`, so ` cmd | wf request`, which runs `windfall "request"`, and ` windfall "request"` save nothing, and the shell never calls `--learn` for a private line. `NoHistoryOutcomeTests.aPrivateLineSavesNothingToHistory` and `no_history_line_checks` cover it.
- `HistoryLog.append` holds `history.jsonl.lock` (`flock`) from the read to the write, so concurrent appends keep every entry. In a home not called `.windfall`, a `history.jsonl` with lines that are not recipes is someone else's: it is left alone and `HistoryLogError.notWindfalls` is thrown. In a `.windfall` home unreadable lines are dropped on rewrite.

## Remote credentials

`Sources/WindfallModel/RemoteCredentials.swift`.

- `Authorization: Bearer <$apiKeyEnv>` and `remote.headers` are set only by `RemoteConfig.addCredentials`, used by `RemoteGenerator.makeRequest` and `DoctorCommand.reachabilityRequest`.
- They are sent over https, and over http only when the request URL's host is loopback: `localhost` (any case), an IPv4 address in 127.0.0.0/8 or the IPv6 address ::1, parsed with `inet_pton`. Every other scheme gets neither (`RemoteConfig.sendsCredentials` is an allow-list). `127.0.0.1.example.com` and `localhost@host` userinfo do not count. Nor do `localhost.`, `127.1`, `0x7f.1` and `::ffff:127.0.0.1`, which reach this Mac too: the key is withheld from them (fail closed), and the warning names the host.
- A baseURL whose scheme is not https or http is refused before anything is sent (`RemoteConfig.schemeProblem`, `WindfallModelError.remoteScheme`, `DoctorCommand.reachabilityRequest`): URLSession sends a `ws://` request as plain http.
- Every remote request (`RemoteGenerator.complete`, `RemoteGenerator.answer` in `OutputQuestion.swift`, `DoctorCommand.reachability`) goes through `RemoteHTTP.data`, whose task delegate refuses every redirect, so a 3xx comes back as `remoteHTTP` or "answered HTTP 3xx". URLSession would follow it, dropping `Authorization` on a change of origin but keeping `remote.headers` and, for a 307, the body.
- A plain-http remote elsewhere still gets the request, without them, and `plain http to HOST, so no API key or headers are sent; use https` goes to stderr once per run (`OneTimeWarnings.standardError`). `windfall doctor` shows the same line as a `warning` row.

## Risk classifier

- `RiskClassifier` reads the command text only. It never looks at the file system and never calls a model.
- The lexer reads code points, as zsh does (`ShellLexer.codePoints`; `SedScript`, `AwkProgram` and `RerunAllowlist.words` too), never Swift Characters: a quote followed by U+200D or a combining mark, or a CR LF pair, is one grapheme cluster that equals neither the quote nor a line feed. ANSI-C `$'...'` quotes decode `\n`, `\r`, `\t`, `\xHH`, octal, `\uHHHH`, `\UHHHHHHHH` and `\cX` so control characters and embedded line feeds are judged as zsh decodes them, `$[...]` arithmetic expansions scan inner substitutions, and top-level lines containing `#` are also judged with `comments: false` (`NO_INTERACTIVE_COMMENTS`).
- The line's level is the highest level of any part. Pipelines and lists are split; subshells, `$(...)`, `sh -c` strings, `eval` arguments, `find -exec` targets and here-documents are judged too (`Risk/RiskWalker.swift`).
- 21 wrapper names, `sudo` and `xargs` among them, are removed before a command is judged (`Parsing/CommandUnwrapper.swift`, including `xargs` `-I`, `-J`, `-i` and `--replace` placeholders).
- `sudo` or `doas` makes a command destructive. A downloader piped into an interpreter, or into an `awk` or `sed` command that runs input as a shell command (`awk '{print | $0}'`, `sed 'e'`), is destructive.
- A command with no rule and not on the read-only list (`Risk/SafeCommands.swift`) is caution. Only that list, or a rule for the given arguments, gives safe.
- An awk program that runs a command (`system`, `|`, `|&` or `cmd | getline`) or redirects `print` or `printf` (`>`, `>>`) is caution whatever the target, a field or a variable included; a single string literal (parenthesized or across a newline after `|`) is also judged as the command it names (`Risk/AwkProgram.swift`, `RiskRules.awkCommandStrings`). The reader skips strings and regexes, and comments as well; a `/` after an operand is division, one where a statement starts (after the header of `if`, `while` or `for` too) opens a regex, and text that awks read differently is caution. Neither reading of `/` is the safe default, since a quote in a misread regex hides the code after it: check a change to the reader against `/usr/bin/awk`. The older text checks stay as a floor.
- `SedScript` tracks bracket expressions (`[...]`, `[:class:]`) inside regexes, handles `#` comments ending at newline only (with trailing `\` continuing the comment onto the next line, as `/usr/bin/sed` does, and ambiguity inside brackets returning `.unclear`), and extracts literal GNU sed `e <cmd>` commands for recursive classification. `SedOptions` handles GNU sed abbreviated `--expression`, `--file` and `--in-place` flags.
- A sed script or awk program that the shell builds from a variable, a substitution or an unquoted glob (`sed "$s"`, `sed -n "$(cat f)"`, `sed * f`, `gawk -W "source=$p"`, zsh's `$^s` and `~s` too), or that takes its text or options from xargs' input or a `find` path (including `xargs` without `--` or file operands before `sed`, `awk`, `tar -t` or `rsync -n`), is caution, like `sed -f` and `awk -f`; a `$` the shell leaves alone (`'$p'`, `"\$p"`) is not (`RiskContext.expandedWords`, set per command in `RiskWalker`, and `PipedInputRepairer.programActs`).
- The levels measure local change, not data leaving the Mac (`pbcopy` is the single intentional entry in `Evals/suites/risk-known-failures.txt`).
- An option that names a program is caution in every mode, list-only and dry run included, and a literal command in it is judged too: tar's `--use-compress-program` and GNU tar's `-I`, `-F`, `--to-command`, `--checkpoint-action=exec=`, `--info-script`, `--new-volume-script`, `--rsh-command` and `--rmt-command` (`RiskRules.tarPrograms`); rsync's remote shell (`-e` or `--rsh`) and `--rsync-path`, which openrsync runs on this Mac even for a local copy (`RiskRules.rsyncOptions`, where `--log-file` and the batch options count as writes); gawk's `-f`, `-E`, `-i`, `-l`, `-d`, `-o`, `-p`, `-D` and their long names (`AwkOptions`); `sort --compress-program`; `rg --pre` and `--hostname-bin`; and pager/browser options of `ag`, `bat` and `man`. A long option counts when cut to any prefix, as getopt_long and bsdtar take one. These readers use code points.
- awk's options are read as gawk reads them and as macOS awk does, which skips an option it doesn't know and runs the next word as its program, and every word either would run is judged, each gawk `-e` text included (`AwkOptions`). Both stop reading options at the program text.

## Secret redaction

`Sources/WindfallKit/SecretRedaction.swift`. A secret becomes `<redacted-KIND>`.

- With `redactSecrets`, on in `HarnessFeatures.production`: the request and command saved to personal history (direct runs and `--learn`), and every message sent to a remote model (`RemoteGenerator.swift`, `OutputQuestion.swift`).
- Always: the request, command and edited command in the outcome log (`OutcomeLog.clean`); both the command and the output in the capture store (`CaptureEntry.swift`); rerun output (`Rerun.swift`); piped input read by `wf ?` (`LastOutput.swift`); the last command when there is no output (`AnswerCommand.swift`).
- Never: the command that runs, and the on-device prompt of proposals and explanations.
- Left alone by design: long random strings with no known prefix or name (git SHAs, UUIDs, base64), a bare 40-character AWS secret key, paths, `$VAR` and `<placeholder>`.
- `SecretRedactionTests` checks positives, negatives, that redacting twice changes nothing more, and that the recipe library and the eval golden are unchanged.

## Capture store

`Sources/WindfallCapture`.

- `$WINDFALL_HOME/capture` and each `<pid>-<random hex>` session folder are 0700; `last.json` and `history.jsonl` are 0600 (`CaptureStore.swift`, `CaptureWriter.swift`, `Sources/WindfallKit/PrivateFiles.swift`). The home above `capture/` follows `PrivateFiles.prepareHome` (`CaptureStore.prepareRoot`, which `windfall shell` calls before it makes its session folder). In a home not called `.windfall`, an existing `capture/` that holds anything but session folders is refused and left alone (`PrivateFileError.notWindfalls`); windfall shell then starts plain zsh with a note.
- A session folder (`CaptureStore.isSessionFolder`) has a valid session name, is a real folder and holds only `CaptureWriter.isSessionFile` names: `last.json`, `history.jsonl` and their `.<name>.<pid>.tmp` copies. `forget`, the stale-session sweep and `CaptureWriter.removeSession` unlink only those names with `unlinkat` and then `rmdir` the folder and, for `forget`, `capture/`; a folder with anything else in it stays whole, and a `capture/` that is a link is not followed.
- A folder must pass `lstat` as a real directory and its mode is reset to 0700. Files are written to a temporary file opened with `O_CREAT|O_EXCL|O_NOFOLLOW` and mode 0600, then renamed.
- A `WINDFALL_PTY_SESSION` outside `[A-Za-z0-9_-]{1,64}` is refused (`CaptureStore.isValidSession`).
- 20 entries per session.
- 64 KB of output per command once cleaned and redacted, keeping its start and its end.
- 256 KB of raw output held in memory from each end.
- Deleted on normal exit. On SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGABRT, SIGFPE or SIGSYS the handler restores the terminal, enters the crash gate, unlinks the session files and folder, then raises the signal again (`TerminalMode.swift`, `CrashGate.swift`). After SIGKILL the next `windfall shell` or `wf ?` removes folders whose pid is gone.
- Every mark ends with `;wf=<token>`, a 32-hex-digit random token in `WINDFALL_PTY_TOKEN`; a mark without it is plain output (`ShellMark.swift`). OSC 7 reports are ignored while a command runs.
- Lines that start with a space, a private `wf` line with the command it runs, and windfall's own calls are not kept.
- `wf forget` and `windfall shell --forget` delete the files of every session folder, the folders, and `capture/` when it is left empty. Personal history is not touched.
- Output reaches a model only when the user asks: `wf ?`, a question, or Ctrl-G.

## Eval sandbox

`Sources/WindfallSandbox`, with the C shim in `Sources/WindfallSandboxSPI`.

- Profile (`SandboxProfile.swift`, `SandboxAllowlists.swift`):
  - `(deny default)`, then reads of system folders and exec of system binaries and developer tools;
  - beyond those system reads, file access only in the fixture and the fake home;
  - no network, no `/dev/tty`, no exec of `launchctl`;
  - signals and process information only inside the same sandbox;
  - path existence hidden under `/Users`, `/Applications`, `/Volumes` and `/Library`;
  - the real home denied as the last rule.
- A run: fresh workspace under `$TMPDIR` with a fake home and an APFS clone of the fixture; `ulimit -HS`; `sandbox-exec -f profile.sb`; `env -i` with a fixed environment and `TZ=UTC`; `/bin/zsh -f -c '<command>'` with the command only ever an argument, in a new session and process group (`Spawner.swift`).
- Limits (`SandboxLimits.swift`): 10 s wall clock, 30 s CPU, 16 MiB per file, 128 processes above the user's count, 1 MiB each of stdout and stderr, 256 MiB or 50,000 entries.
- Sweep: processes found by process group and through `sandbox_check`; every one gets SIGSTOP before any SIGKILL; a survivor quarantines its workspace (`RunSweeper.swift`, `SandboxWorkspace.swift`).
- Reads and removal from outside start at the workspace root with `openat` and `fstatat` with `O_NOFOLLOW`, and `unlinkat`, and follow no link below it.
- Known gaps are listed in the comment at the top of `SandboxProfile.swift` and under "Known gaps" in the Sandbox runner section of `docs/eval.md`. A fix for one needs a probe.

## VM tier

`Sources/WindfallVM`, `Evals/grader/vm.md`.

- `windfall-base` is never started, changed or deleted, only cloned with `TART_NO_AUTO_PRUNE=1`. A base whose name starts with `wf-grade-` is refused.
- Only clones named exactly `wf-grade-<pid>-<six lowercase letters>` are stopped or deleted. Hand clones are named `wf-grade-review-...` or `wf-grade-check-...`, which sweeps leave alone.
- At most two VMs run at once. A supervisor deletes a clone within about a second when windfall dies without doing so.
- Clones run with `--no-graphics --no-audio --no-clipboard --net-host`; SSH uses `BatchMode=yes` and `StrictHostKeyChecking=yes` with a pinned host key.
- Nothing uses sudo. `VMReachScreen` refuses commands with sudo, doas or su, and commands that name a non-loopback address or a `.local` host do not run in the VM.
