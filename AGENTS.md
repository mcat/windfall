# Agent guide for windfall

windfall is a macOS 27 terminal agent: Apple's on-device model (FoundationModels) turns a plain-language request into one zsh command, and the user approves it before it runs. Around that sit a zsh integration (`wf`, Ctrl-G, `wf ?`), an opt-in capture shell, a recipe library with BM25 retrieval, a linter and a deterministic risk classifier, and an eval made of live runs on the on-device model, model-free suites, a Seatbelt sandbox grader and a Tart VM tier.

Start with `CONTRIBUTING.md` for setup and the module map, `docs/eval.md` and `Evals/README.md` for measurement, and `SECURITY.md` for the threat model and private reporting.

## Commands

Run from the repository root; suites and the eval resolve paths from the current folder.

```sh
make build                                   # release windfall and windfall-vm-canary, about 80 s cold
swift build --product windfall               # debug build, needed for e2e and the fake model
swift test --filter 'ShellScriptTests|RecipeLibraryTests'   # a few suites, 5 to 15 s on a warm build
make test > "$TMPDIR/test.log" 2>&1        # all 1,499 tests, under 2 min warm; read the log only with the next line
grep -E 'Test run with|(Sources|Tests)/[^ ]*\.swift:[0-9]+:[0-9]+: error:|Test [A-Za-z0-9_]+\(.*\) failed after' "$TMPDIR/test.log" | grep -v 'Test case passing'
make build && .build/release/windfall suite all | grep -E '^gate|gates pass'   # make suites, gate lines only: risk, retrieval, lint, contamination
make sandbox                                 # 39 sandbox probes; rerun after every macOS update
python3 -I Tests/e2e/flow_e2e.py --bin .build/debug/windfall   # wf and Ctrl-G on a pty, fake model
```

After `make build` the binary is `.build/release/windfall`; run that one for `suite` and `eval`, since a `windfall` on your PATH may be an older install. The raw `make test` log prints every case of `Evals/injection.jsonl`, request included, because Swift Testing prints the arguments of parameterized tests, and `suite all` prints clipped test requests in its contamination report, so read both only through these `grep` filters. Live evals, `windfall "request"`, `wf`, `windfall prewarm` and most of `make e2e` call the on-device model; the `build-and-test` skill lists what needs Apple Intelligence or the VM.

## Hard rules

- No session opens, greps, diffs or summarizes `Evals/test.jsonl`, `Evals/injection.jsonl`, the measure slice of `Evals/dev.jsonl` or `Evals/suites/known-bad/heldout.jsonl` unless the owner assigned it as the measurement session or as the author of those cases. A session that has seen their contents, or per-case output of runs on them, writes no recipe, rule, prompt, table, check or import filter. Read dev with `jq -c 'select(.slices | index("measure") | not)' Evals/dev.jsonl`. Dev is 160 command cases since items 8 and 9: `Evals/dev.jsonl` (96) with `Evals/dev-context.jsonl` (48) and `Evals/dev-traps.jsonl` (16), which hold no measure case and which anyone may read. `Evals/dev-synth.jsonl` and `Evals/dev-seeded.jsonl` hold synthesized cases left out of dev, and anyone may read them too. An eval of dev names all three with `--file` (`docs/eval.md`), and `Evals/baselines/dev.json` covers `dev.jsonl` only.
- Never tune on test, and never turn test or measure cases into recipes, prompts, examples, unit tests or rules.
- A change to what the model sees or what the agent answers goes behind a `HarnessFeatures` switch that is off by default, with a pre-registered experiment. `HarnessFeatures.production` and `ApprovalPolicy.decide` are the owner's decisions.
- Never regenerate a golden data file to make a test pass. When one fails, the off path moved.
- Never edit a pre-registration in `Evals/experiments/` after its first run, and never change the numbers a results file recorded; add deviations and corrections as new notes in the results file.
- No model calls, live eval runs, `fm serve` or PCC runs unless the owner asked for that run. PCC has a daily quota.
- No sudo, on the host or in a VM. Never start, change or delete the `windfall-base` VM, or any VM not named `wf-grade-<pid>-<six letters>`. Only the grader makes clones: skip the hand clones (`tart clone windfall-base wf-grade-check-<name>`) in "How to rerun" of `Evals/grader/validation.md`.
- `shell/windfall.zsh` and its embedded copy in `Sources/WindfallCLI/ShellScript.swift` stay byte-identical.
- Never commit run traces, `Evals/.cache`, or any file that holds a home folder path, an account name or other personal data.
- Report vulnerabilities privately as `SECURITY.md` describes, not in a public issue or pull request.
- Docs follow the existing style: sentence-case headings, straight quotes, no em dashes, plain words.

## Skills

Each skill is a `SKILL.md` under `.claude/skills/<name>/`. Claude Code loads them by their descriptions; other agents can read the files directly.

| Skill | Use it when |
|---|---|
| `build-and-test` | choosing or running builds, tests, suites or e2e scripts, and before calling a change tested |
| `agent-changes` | changing prompts, retrieval, retry, lint rules that feed the retry, or anything else the model sees; adding a `HarnessFeatures` switch; planning an eval experiment |
| `eval-cases` | adding or fixing cases in `Evals/*.jsonl`, their patterns or grading fields, or a scoring fix |
| `recipe-library` | adding or changing recipes in `Sources/WindfallRecall/Recipes`, or the tldr import |
| `safety-critical-code` | touching the risk classifier, approval, secret redaction, the capture store, the eval sandbox or the VM tier |
| `shell-integration` | editing `shell/windfall.zsh`, the e2e scripts or the fake model |
