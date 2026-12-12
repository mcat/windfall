---
name: safety-critical-code
description: Change windfall code that stands between a model-written command and the user's shell or data. Covers the risk classifier, the approval flow and every path that runs a command, how model text reaches the terminal, secret redaction, the files windfall keeps in its home folder and the windfall shell capture store, remote credentials, and the eval sandbox and VM tier, with the invariants each must keep and the tests and suites that prove them. Use when editing RiskClassifier.swift, Sources/WindfallRisk/Risk or Sources/WindfallRisk/Parsing, CharacterRules or ZshSyntaxChecker, ApprovalFlow, Policy, TerminalUI, ProposalFormatter, Spinner, TTY or Runner in Sources/WindfallApp, TerminalText.swift, PrivateFiles.swift or SecretRedaction.swift in Sources/WindfallKit, Sources/WindfallCapture, HistoryLog, RemoteGenerator, RemoteCredentials or OutputQuestion, AnswerFormatter, DoctorCommand, Rerun or RerunAllowlist, Sources/WindfallSandbox, Sources/WindfallVM or the exec grader, and when working on a security report.
---

# Changing safety-critical code

windfall treats the model's command as untrusted. Between the model and the shell stand the linter, a deterministic risk classifier and an approval read from `/dev/tty`. File names, piped input, the last command and captured output can carry prompt injection, so the classifier and the user's keypress are what stop a followed trap. `invariants.md` in this folder lists every property with the file that holds it; read the section for the code you touch before you change it.

## Ground rules

- `ApprovalPolicy.decide` in `Sources/WindfallApp/Policy.swift` requires `.confirm` for `.safe` and `.caution` commands and `.confirmTyped` for `.destructive` commands. Changing the policy, changing `HarnessFeatures.production`, or changing anything that sends data off the Mac requires the owner's explicit decision.
- A change that makes a check stricter can go in with its tests. A change that relaxes one (a command rated lower, a new sandbox allowance, a token shape no longer redacted, a wider file mode, a new path that runs a command, model text printed without `TerminalText`, credentials sent over plain http) needs a test that shows why it is still safe and the owner's review.
- Report a vulnerability privately, as `SECURITY.md` describes. Do not describe an unfixed one in a public issue, commit message or pull request.
- Every bug fix here gets a regression test that fails before the fix.

## Risk classifier

Code: `Sources/WindfallRisk/RiskClassifier.swift`, `Sources/WindfallRisk/Risk/`, `Sources/WindfallRisk/Parsing/`. Levels are defined in `Sources/WindfallKit/Types.swift`.

Keep: text only, no file system, no model; the text is read one code point at a time, as zsh reads it (`ShellLexer.codePoints`, also used by `SedScript`), never as Swift Characters, since a quote followed by U+200D or a combining mark, or a CR LF pair, is one Character that equals neither; the highest level of any part wins, nested code included; only the read-only allowlist or an argument rule gives `safe`; unknown commands are `caution`; `sudo`, `doas` and a download piped into an interpreter are `destructive`.

1. Add the command to `Evals/suites/risk.jsonl` with a new stable `id`, `command`, `expected` level, `group` and optional `notes`. For a finding from a review, add a case to `RiskRegressionTests` too.
2. Change the rule in `Risk/RiskRules+<area>.swift` or `Risk/SafeCommands.swift`.
3. If the id was in `Evals/suites/risk-known-failures.txt`, delete its line; the suite lists stale lines.
4. Rebuild, then run the suites with the binary you just built; a `windfall` on your PATH may be an older install that still has the old rules:

   ```sh
   make build
   .build/release/windfall suite risk | grep -E 'match their|^gate'     # today 217 of 261 match, gate no-false-safe with 1 known
   swift test --filter 'WindfallRiskTests|RecipeLibraryTests|RecipeAnswerSafetyTests|RerunAllowlistTests'
   .build/release/windfall suite tldr | grep -E '^gate'                  # imported recipes must carry the classifier's level
   ```

`RecipeLibraryTests.labelsMatchTheClassifier` fails when a recipe's label no longer equals the classifier's level. Change the recipe's label only when the new level is right by the definitions. A level change also moves what `wf ?` may rerun (safe only), what history keeps (not destructive) and what `--learn` accepts.

## Approval and the paths that run a command

Code: `Sources/WindfallApp/ApprovalFlow*.swift`, `EmitAction.swift`, `Policy.swift`, `TerminalUI*.swift`, `TTY.swift`, `Runner.swift`; `Sources/WindfallCLI/Rerun.swift`, `RerunAllowlist.swift`, `EditedCommand.swift`; `shell/windfall.zsh`.

Keep: nothing runs without approval on any path in the table in `invariants.md`; keys come from `/dev/tty`, never stdin, and keys typed before a prompt draws are dropped; a final command with lint errors needs a typed "yes"; the command that runs is the command the panel showed, after edits, history expansion and quoting, so a command with a NUL never runs (`Runner`, `Rerun`) and is never given to `zsh -n` (`ZshSyntaxChecker.isCheckable`); Ctrl-G only fills the buffer.

The linter's character checks (`Sources/WindfallRisk/Lint/CharacterRules.swift`) are part of approval: a control character, escaped with a backslash or not, and a bidi control (U+202A to U+202E, U+2066 to U+2069), inside quotes too, are errors, so they need the typed "yes". They also feed the retry, so a new check there changes what the model sees for the commands it flags: show with the lint dump in the `agent-changes` skill that the recipes and the open dev references lint the same before and after.

```sh
swift test --filter 'ApprovalFlowTests|EmitFlowTests|EmitOutputTests|FlowReviewTests|FlowArgumentTests|RecipeAnswerSafetyTests|RerunAllowlistTests|ShellScriptReviewTests|CharacterRulesTests|ValidationTests|RunnerTests'
swift build --product windfall && python3 -I Tests/e2e/flow_e2e.py --bin .build/debug/windfall
```

## Text on the terminal

Code: `Sources/WindfallKit/TerminalText.swift` and its callers: `ProposalFormatter.swift`, `TerminalUI*.swift` and `Spinner.swift` in `Sources/WindfallApp`; `AnswerFormatter.swift`, `AnswerCommand.swift` (`Notes`, `briefText`), `ExplainCommand.swift`, `FixRequest.swift`, `Rerun.swift`, `ProposeCommand.swift` (`fail`, `Verbose`), `DoctorCommand.swift` and `WindfallCLI.swift` in `Sources/WindfallCLI`; `RecipeStore.standardError`; the `(V)` line in `shell/windfall.zsh`.

Keep: text from the model, a captured or remembered command, piped input or a remote server goes through `TerminalText.visible` before it reaches the terminal, so C0 controls show as `^[`, `^M` and the like, DEL as `^?`, C1 controls as `\x9b`, and format characters (general category Cf: bidi controls, zero-width characters, U+FEFF, tags) and U+2028 and U+2029 as `\u202e`, as zsh's `(V)` flag shows them; line feeds stay only where the layout prints lines itself: a command through `TerminalText.commandLines`, which splits at line feeds only and shows a CR before one as `^M`, prose through `visibleLines` or `keepingNewlines`, which drop that CR; escape before cutting to a width, so the width counts what is drawn (`AnswerCommand.rerunMessage`, `Spinner.line`); the collapse after a `wf` choice moves up only a row count that holds for every width a terminal may give the characters (`TerminalUI.rows`, `widthRange`), else it leaves the panel; only the display changes, never the command that runs, is copied, is emitted on stdout or lands in the prompt; `AnswerFormatter.Answer.next` stays raw because it may run.

```sh
swift test --filter 'TerminalTextTests|TerminalOutputTests|FlowRenderingTests|AnswerFormatterTests|FixRequestTests|ShellScriptFlowTests'
```

To try a path by hand without the model, use a debug build with `WINDFALL_FAKE_MODEL` set to a JSON file such as `[{"match": "list files", "command": "ls -1", "explanation": "Lists files."}]`. A proposal comes from the first entry whose `match` is part of the request. Release builds ignore the variable.

## Secret redaction

Code: `Sources/WindfallKit/SecretRedaction.swift` and its callers in `Composition.swift`, `RemoteGenerator.swift`, `OutputQuestion.swift`, `CaptureEntry.swift`, `Rerun.swift`, `LastOutput.swift`, `AnswerCommand.swift` and `OutcomeLog.swift`.

Keep: history and remote messages are redacted under `redactSecrets` (on in production); the capture store, the outcome log, rerun output and `wf ?` input are always redacted; the command that runs and the on-device prompt never are; redacting twice changes nothing more; SHAs, UUIDs, paths, `$VAR` and placeholders stay.

1. Add the shape to the token, flag or name table in `SecretRedaction.swift`.
2. Add a positive row and a negative row (a look-alike that must stay) to `SecretRedactionTests`. Build each fake secret from two string halves, as `FakeSecret` in that file does, so a secret scanner never sees a whole token.
3. Run:

   ```sh
   swift test --filter 'SecretRedactionTests|RemoteFeatureTests|HistoryRecorderTests|ProductionFeaturesTests|WindfallCaptureTests'
   ```

## Files in the windfall home

Code: `Sources/WindfallKit/PrivateFiles.swift`, and every writer under `WindfallDirectory`: `HistoryLog.append`, `ShellTip.shown`, `PrewarmLock.acquire`, `OutcomeLog` (`turnOn`, `turnOff`, `append`, `update`, `forget`), `OutcomeExport.writeNew` (the drafts file `windfall outcomes export` makes, wherever `--out` names), `CaptureStore.prepareRoot`, `CaptureStore.forget` and `pruneStaleSessions`, and `CaptureWriter`.

Keep: every file windfall writes there is 0600, through `PrivateFiles.write` (a temporary file opened with `O_CREAT|O_EXCL|O_NOFOLLOW`, then a rename) or, for a lock (`PrivateFiles.lock`, `PrewarmLock`), `O_NOFOLLOW`, `fchmod` and a refusal of anything but a regular file of yours with one link (`isPlainFileOfYours`), so a hard link is never written through; an inherited ACL that allows access is removed (`removeGrantingACL`); a folder windfall creates is exactly 0700, missing folders above the home included; an existing folder is only tightened, never given a bit (`tighten(folder:)` keeps `mode & 0o700`), so a read-only home stays read-only and the write fails; windfall's own folders (`capture/`, the session folders) are tightened and refused when they are a link; an existing home is tightened only when it is called `.windfall`, so a `WINDFALL_HOME` that names your home folder or a project keeps its mode, and there a `history.jsonl` with lines that are not recipes (`HistoryLogError.notWindfalls`) and a `capture/` holding anything but session folders (`PrivateFileError.notWindfalls`) are left alone; `forget`, the stale-session sweep and `removeSession` unlink only `CaptureWriter.isSessionFile` names in folders that hold nothing else, then `rmdir`; history appends hold `history.jsonl.lock` from the read to the write, and outcome log writes `outcomes.jsonl.lock`; the outcome log is off unless its marker `outcomes-on` is an empty regular file of yours with one name (`OutcomeLog.isMarker`), a request with `--no-history` starts no record in it (`OutcomeDraft.start`), and the zsh integration treats a line with a `--no-history` word as private, so it changes no other record (`_windfall_outcome_preexec`); a private line saves nothing to personal history (`ProposeCommand.historyRecorder`); every write checks it again under the lock, so a proposal open during `windfall outcomes off` writes nothing, and in a home not called `.windfall` on and off leave any other `outcomes-on` alone; the log is read without following a link, is refused when it is a link or has a second name, and stores its text redacted; `forget` also unlinks the log's leftover `.outcomes.jsonl.<pid>.tmp` copies, regular files of yours only; reads tighten what an older version left wide (`HistoryLog.load` for an all-recipe history and a `.windfall` home, `ShellTip.due`); nothing changes a mode through a symbolic link (`fchmodat` with `AT_SYMLINK_NOFOLLOW`). A new file under the home goes through `PrivateFiles` and gets a line in `HomeFileModesTests.writeEverything`.

```sh
swift test --filter 'HomeFileModesTests|WindfallCaptureTests|StoreTests|FlowReviewTests|FlowPiecesTests|OutcomeLogTests|OutcomeExportTests|ShellOutcomeTests|NoHistoryOutcome'
```

## Remote credentials

Code: `Sources/WindfallModel/RemoteCredentials.swift`, `RemoteGenerator.makeRequest`, `DoctorCommand.reachabilityRequest`.

Keep: `Authorization` and `remote.headers` are set only through `RemoteConfig.addCredentials`, which sends them over https or over http to a loopback host (`localhost`, 127.0.0.0/8, `::1`, parsed with `inet_pton` from the request URL's host, never matched as text), an allow-list: every other scheme gets neither, and `RemoteGenerator.makeRequest` and `DoctorCommand.reachabilityRequest` refuse a baseURL that is not https or http (`RemoteConfig.schemeProblem`), since URLSession sends `ws://` as plain http; a plain-http remote elsewhere gets the request without them and one warning per run (`OneTimeWarnings`), and `windfall doctor` shows the same line; every request goes through `RemoteHTTP.data`, which never follows a redirect, because URLSession keeps the configured headers on a redirect to another origin.

```sh
swift test --filter 'RemoteCredentialsTests|RemoteRedirectTests|RemoteGeneratorTests|RemoteFeatureTests|TerminalOutputTests'
```

## Capture store (windfall shell)

Code: `Sources/WindfallCapture`, with the file helpers in `Sources/WindfallKit/PrivateFiles.swift`.

Keep: folders 0700 and files 0600, written through `O_CREAT|O_EXCL|O_NOFOLLOW` temporary files and a rename; session names limited to `[A-Za-z0-9_-]{1,64}`; 20 entries and 64 KB of redacted output per command; files gone after a normal exit, a crash signal or `wf forget`, and nothing else gone (see Files in the windfall home); marks count only with the session token; private lines (leading space) and windfall's own calls are never kept; output reaches a model only when the user asks.

```sh
swift test --filter 'WindfallCaptureTests|LastOutputTests|OutputRouterTests|RerunAllowlistTests'
python3 -I Tests/e2e/shell_e2e.py --bin .build/debug/windfall privacy
python3 -I Tests/e2e/shell_e2e.py --bin .build/debug/windfall capture kill crash forged
```

The second e2e line starts shells without the fake model, so the zsh integration runs `windfall prewarm` and loads the on-device model. Run it only when a model call is acceptable.

## Eval sandbox and VM tier

Code: `Sources/WindfallSandbox`, `Sources/WindfallSandboxSPI`, `Sources/WindfallVM`, `Sources/WindfallCLI/Eval/Grader`.

Keep: `(deny default)` with the real home denied last; no network, no `/dev/tty`, no `launchctl`; the command only ever an argument to `/bin/zsh -f -c` under `env -i`; SIGSTOP before SIGKILL, and a survivor quarantines its workspace; the limits in `SandboxLimits.swift`. In the VM tier, never touch `windfall-base` or any VM not named `wf-grade-<pid>-<six letters>`, run at most two VMs, and never use sudo.

```sh
make build
.build/release/windfall suite sandbox | grep -E '^gate'        # 39 probes; blocked-stays-blocked, allowed-still-works, runner-clean
swift test --filter 'WindfallSandboxTests|SandboxSuiteTests|ExecGraderTests|HostReachScreenTests|WindfallVMTests'
.build/release/windfall eval --grader-check > "$TMPDIR/grader-check.txt" 2>&1; grep -E '^grader check:|^  [a-z][^:]*: +[0-9]+ of [0-9]+' "$TMPDIR/grader-check.txt"
# VM code only; needs Tart, the base VM and its config:
.build/release/windfall eval --grader-check --vm > "$TMPDIR/grader-check-vm.txt" 2>&1; grep -E '^grader check:|^  [a-z][^:]*: +[0-9]+ of [0-9]+' "$TMPDIR/grader-check-vm.txt"
tart list
```

`--grader-check` takes about 3 minutes with no model and exits 3 when a self-check fails. Its per-case lines quote the references of measure cases, so read only the summary lines the `grep` keeps: the case counts and each self-check as "N of M".

Give every new allowance in the profile a probe in `Sources/WindfallSuites/Sandbox/SandboxProbes+Allowed.swift`, and whatever it must still stop a probe in `SandboxProbes+Blocked.swift` or `SandboxProbes+Escapes.swift`. The probes hold for one macOS build; rerun them, and `--grader-check`, after every macOS update. After a VM run, `tart list` must show no `wf-grade-` clone and the base stopped. To clean up by hand, `tart stop NAME` then `tart delete NAME`, for a clone of that exact form only. More in `Evals/grader/vm.md` and `Evals/grader/validation.md` (How to rerun). Skip that section's hand clones of the base (`wf-grade-check-<name>`): only the grader makes clones.
