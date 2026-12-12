---
name: build-and-test
description: Pick and run the checks a windfall change needs. Covers make build, swift test with filters, the model-free suites, the pty end-to-end scripts, how long each takes, and which commands call the on-device model or need the Tart VM. Use before running any build, test, suite or e2e script in this repo, when deciding what a change must pass, and before saying a change is tested.
---

# Building and testing windfall

Run everything from the repository root. Suite and eval paths resolve from the current folder. Times below come from one Mac on 2026-11-23 with other jobs running, so treat them as rough.

## Toolchain

- macOS 27 and Xcode 27 or its command line tools. `Package.swift` is swift-tools 6.2 with `platforms: [.macOS("27.0")]`.
- The first build fetches the packages pinned in `Package.resolved` into `.build/checkouts`, so it needs the network.
- SwiftPM locks `.build`. A second build prints "Another instance of SwiftPM ... is already running" and waits. Let it wait; do not kill the other process or delete `.build`.

## Commands

| Command | What it does | Time |
|---|---|---|
| `make build` | release `windfall` and `windfall-vm-canary` | about 80 s cold, under 10 s with no change |
| `swift build --product windfall` | debug build; the fake model exists only here | about 5 s warm |
| `swift test --filter '<regex>'` | the matching Swift Testing suites; the regex runs over module, suite and test names | 5 to 15 s on a warm build |
| `make test` | `swift test` in a windfall home of its own (`tools/with-test-home.sh`): 1,472 tests in 10 test bundles | 75 to 115 s on a warm build |
| `make suites` | `make build`, then `windfall suite all` | the suites take about 2 s |
| `make sandbox` | `make build`, then `windfall suite sandbox` (39 probes) | about 9 s |
| `make e2e` | debug build, then both pty scripts | `flow_e2e.py` about 220 s |
| `make lab` | release `windfall-lab` | slow: compiles coreai-models, swift-transformers and xgrammar (C++) |

After `make build` the binary is `.build/release/windfall`; the debug one is `.build/debug/windfall`. Where a doc says `windfall suite ...` or `windfall eval ...`, run `make build` after a code change and then `.build/release/windfall`. A `windfall` on your PATH may be an older install: an old copy answers `suite sandbox` with "unknown suite sandbox" (exit 2), and `suite risk` on it checks the old classifier, not your change. `make install` copies into `~/.local/bin` and is not a check. `make suites` and `make sandbox` build first.

`swift test` and `swift build` with no product also compile the lab dependencies (coreai-models and its C++), which `make build` skips. Only `WindfallCoreAI` and `windfall-lab` use them.

## Checks by change

- Docs only (`README.md`, `docs/`, `Evals/*.md`): nothing, apart from two files that tests read. `TldrLibraryTests` reads `Sources/WindfallRecall/Recipes/tldr/ATTRIBUTION.md` and `EvalCompareTests` loads `docs/research/harness-evidence/eval1.json` and `eval2.json`; after editing either, run `swift test --filter 'TldrLibraryTests|EvalCompareTests'`.
- `shell/windfall.zsh`: the `shell-integration` skill.
- `Sources/WindfallCapture` or `wf ?` routing: `swift test --filter 'WindfallCaptureTests|OutputRouterTests|RerunAllowlistTests|LastOutputTests|OutputPromptTests|MatchFactsTests'`, then the `shell_e2e.py` checks below.
- Risk classifier: `windfall suite risk` and `swift test --filter 'WindfallRiskTests|RecipeLibraryTests'`.
- Linter: `windfall suite lint`, `swift test --filter WindfallRiskTests`, and a lint dump before and after (`agent-changes` skill).
- Retrieval, BM25 or synonyms: `windfall suite retrieval` and `swift test --filter RetrievalGoldenTests`.
- Recipe JSON: the `recipe-library` skill.
- Eval cases or grading fields: the `eval-cases` skill.
- Prompt, generation, agent loop or retry: the `agent-changes` skill.
- `Sources/WindfallSandbox`, `Sources/WindfallVM` or `Sources/WindfallCLI/Eval/Grader`: `windfall suite sandbox`, then `windfall eval --grader-check`, and `--grader-check --vm` for VM code.
- Approval, redaction or the capture store: the `safety-critical-code` skill.
- Any change, before a pull request: `make test` and `make suites`, read through the filters below:

  ```sh
  make test > "$TMPDIR/test.log" 2>&1
  grep -E 'Test run with|(Sources|Tests)/[^ ]*\.swift:[0-9]+:[0-9]+: error:|Test [A-Za-z0-9_]+\(.*\) failed after' "$TMPDIR/test.log" | grep -v 'Test case passing'
  make build && .build/release/windfall suite all | grep -E '^gate|gates pass'
  ```

## What needs more than a build

| Needs | Commands |
|---|---|
| Nothing but a build | `swift test` (gated tests skip), `windfall suite ...`, `windfall eval --compare`, `--regrade`, `--grader-check`, `--retrieval`, `windfall doctor`, `flow_e2e.py` |
| Apple Intelligence on (on-device model) | `windfall "request"`, `wf`, `windfall prewarm`, `make eval`, any live `windfall eval`, `--cache` on a miss, `WINDFALL_LIVE=1` tests, and `shell_e2e.py` (see pitfalls) |
| Tart, the base VM, `~/.windfall/vm/config.json`, `windfall-vm-canary` | `--vm` with `--grader exec` or `both`, `--regrade`, `--grader-check` or `--case-check`; `WINDFALL_VM_TESTS=1` tests |
| A Core AI export under `~/.windfall/models` | `windfall-lab --model DIR ...`, `WINDFALL_COREAI_MODEL=DIR` tests |
| The owner's `fm serve` from Terminal.app | any remote with model `pcc` |

Do not run model calls, live evals, `fm` or PCC unless the owner asked for that run. PCC has a per-user daily quota, and a dev run against it once stopped after 76 cases when the quota ran out. `windfall doctor` generates nothing; with a remote configured it sends one GET to `{baseURL}/models`.

## Opt-in test variables

| Variable | Turns on |
|---|---|
| `WINDFALL_LIVE=1` | `LiveSmokeTests` against the real on-device model |
| `WINDFALL_VM_TESTS=1` | `VMLiveTests` and `VMCaseLiveTests`; they boot clones |
| `WINDFALL_COREAI_MODEL=DIR` | `CoreAIStandInIntegrationTests` (3 tests); the other `WindfallCoreAITests` run without it |
| `WINDFALL_KNOWN_BAD`, `WINDFALL_REQUEST_PAIRS` | recall reports on a known-bad file; use `Evals/suites/known-bad/development.jsonl` only |
| `WINDFALL_LINT_DUMP_IN` with `WINDFALL_LINT_DUMP_OUT` | `LintDumpTests`: lint a JSON Lines file of commands |
| `WINDFALL_SKIP_SANDBOX_PROBES=1` | skips the 6 s sandbox probe test |

Record variables (`WINDFALL_GOLDEN_RECORD`, `WINDFALL_GOLDEN_OUT`, `WINDFALL_SLOT_PROMPT_RECORD`, `WINDFALL_RULES_GOLDEN_RECORD`, `WINDFALL_WRITE_RETRIEVAL_GOLDEN`, `WINDFALL_WRITE_FIXTURE_GOLDEN`) write golden source files instead of checking them. Never set one to make a failing test pass.

## End-to-end scripts

Both scripts drive a real zsh on a pseudo-terminal with a temporary HOME, ZDOTDIR, HISTFILE, WINDFALL_HOME and TMPDIR, so your own `.zshrc`, history and `~/.windfall` are not touched. Both need the debug build, because `FakeModel` is compiled only under `#if DEBUG`; a release binary ignores `WINDFALL_FAKE_MODEL` and would call the real model.

```sh
swift build --product windfall
python3 -I Tests/e2e/flow_e2e.py --bin .build/debug/windfall                  # wf, keys, Ctrl-G, hint, outcome log: 134 checks, no model
python3 -I Tests/e2e/shell_e2e.py --bin .build/debug/windfall explain rerun privacy routing outcomes   # the fake-model checks
python3 -I Tests/e2e/shell_e2e.py --help                                     # names of all 15 checks
```

## Pitfalls

- `make e2e` is not model-free. `shell_e2e.py` sets no `WINDFALL_PREWARM=0`, and 10 of its 15 checks (passthrough, speed, less, resize, jobs, capture, kill, fallback, forged, crash) start shells without `WINDFALL_FAKE_MODEL`. The zsh integration then runs `windfall prewarm`, which sends a one-token request to the on-device model. Run those checks only when a model call is acceptable.
- `make test` runs `swift test` through `tools/with-test-home.sh`, which sets `WINDFALL_HOME` to a new `.windfall` folder with the outcome log on and fails the run, with a line that starts "Test run with its own windfall home failed", when a test left anything there. It unsets `WINDFALL_OUTCOME_ID`, which a zsh line that starts with a space exports and which makes windfall start no record, so the check holds whatever line started the run. A test that runs a command which reads or writes the windfall home (`labMain`, `Composition`, the flow commands) passes `TemporaryHome().environment` (`Tests/WindfallCLITests/TemporaryHome.swift`). A plain `swift test --filter` uses the home your environment names; `tools/with-test-home.sh swift test --filter '<regex>'` gives it the same check.
- `RequestRuleTableTests.knownFalsePositivesFromTheReview` reports 11 known issues through `withKnownIssue`. The run still passes.
- Swift Testing prints the arguments of parameterized tests, and `InjectionCasesTests` passes every case of `Evals/injection.jsonl`, payload included, so `make test` puts that file into the log. An agent's shell tool returns the whole output, so send the log to a file and read it only through the `grep` above, which keeps the "Test run with" lines, compile errors and the names of failed tests. A session that writes rules, recipes, prompts or checks never opens the raw log.
- The same holds for suites: the contamination section prints clipped test requests, and the lint report prints test references that fail. `.build/release/windfall suite all | grep -E '^gate|gates pass'` shows the gates alone.
- Suites exit 0 when every gate passes, 1 when one fails, 2 on a usage or input error. `windfall eval` exits 0, 1 on an error, 2 on a usage error, 3 when a gate fails.
- The binaries read recipes from the bundle copied at build time; the suites read `Sources/WindfallRecall/Recipes`. Rebuild before a manual check or an eval after editing recipe JSON.
- `windfall eval` writes run files and traces to `Evals/runs/` (gitignored). Never commit a trace or any file holding a home folder path.

Contributor docs: `CONTRIBUTING.md`, `docs/eval.md`, `Evals/README.md`.
