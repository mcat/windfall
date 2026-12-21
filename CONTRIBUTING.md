# Contributing to windfall

These rules apply to people and to coding agents alike. Agents start with [AGENTS.md](AGENTS.md), which points to the skills in [.claude/skills/](.claude/skills/):

| Skill | Use it for |
|---|---|
| [build-and-test](.claude/skills/build-and-test/SKILL.md) | picking and running the checks a change needs |
| [agent-changes](.claude/skills/agent-changes/SKILL.md) | changing what the model sees or what the agent answers |
| [eval-cases](.claude/skills/eval-cases/SKILL.md) | adding or fixing eval cases and their grading fields |
| [recipe-library](.claude/skills/recipe-library/SKILL.md) | adding or changing the curated recipes |
| [safety-critical-code](.claude/skills/safety-critical-code/SKILL.md) | the risk classifier, the approval flow, secret redaction, the capture store, and the eval sandbox and VM tier |
| [shell-integration](.claude/skills/shell-integration/SKILL.md) | `shell/windfall.zsh`, its embedded copy, the end-to-end scripts and the fake model |

Report a security problem as [SECURITY.md](SECURITY.md) describes, not in a public issue. Open an issue before a change to the approval policy or to what the model sees: the first is the maintainer's decision, and the second needs a measured experiment (see [Changes to the agent](#changes-to-the-agent)).

## Setup

You need:

- macOS 27 and Xcode 27. The project is built and tested with Xcode 27.2 and Swift 6.4.2.
- Apple Intelligence turned on, only for the checks that call the on-device model (see [Build and test](#build-and-test)).
- `python3` for the end-to-end scripts.
- Optional: Tart for the eval's VM tier (`brew install cirruslabs/cli/tart`), and uv for exporting stand-in models.

```sh
git clone https://github.com/mcat/windfall.git
cd windfall
make build
```

The first build needs the network. Swift Package Manager fetches every package in `Package.resolved`: `apple/coreai-models`, pinned by revision, and its 9 dependencies. Only `WindfallCoreAI` and `windfall-lab` use them, so `make build` does not compile them, while a plain `swift build` or `swift test` compiles them too, C++ included.

## Modules

| Target | Depends on | Role |
|---|---|---|
| `WindfallKit` | nothing | shared value types and protocols, `HarnessFeatures`, `SecretRedaction`, `TerminalText`, `PrivateFiles`, `OutcomeLog`, `RiskLevel` |
| `WindfallRisk` | Kit | risk classifier, linter, man-page flag table, BSD rewrites, request rules, shell parsing |
| `WindfallRecall` | Kit | recipe library (the `Recipes` resource), BM25, synonyms, personal history |
| `WindfallModel` | Kit | on-device generation through FoundationModels, prompt building, the Chat Completions remote |
| `WindfallApp` | Kit | agent loop, context, approval flow (`Policy.swift`), runner, terminal UI |
| `WindfallSandboxSPI` | nothing | C shim for `sandbox_check` |
| `WindfallSandbox` | SandboxSPI | deny-default Seatbelt runner, fixtures, snapshots |
| `WindfallVM` | Sandbox | throwaway Tart clones for the VM tier |
| `windfall-vm-canary` | nothing | stand-in process the VM tier copies |
| `WindfallSuites` | Kit, Risk, Recall, Sandbox | model-free suites, sandbox probes, tldr import checks |
| `WindfallCapture` | Kit | `windfall shell`: the pty wrapper and the capture store |
| `WindfallCLI` | Kit, Risk, Recall, Model, App, Suites, Sandbox, VM, Capture | argument parsing, commands, the eval (`Eval/`, `Eval/Grader/`) |
| `windfall` | CLI | the executable, a one-line main |
| `WindfallCoreAI` | Kit, Model, coreai-models | lab only: Core AI stand-in models |
| `windfall-lab` | CLI, CoreAI | lab only: windfall plus `--model` and `--emulate` |

`Tests/` has a test target for each library except `WindfallKit` and `WindfallSandboxSPI`, and `Tests/e2e/` holds the end-to-end scripts. [docs/how-it-works.md](docs/how-it-works.md) walks through what happens to one request.

## Build and test

| Command | What it does | Calls the model | Time measured |
|---|---|---|---|
| `make build` | release build of `windfall` and `windfall-vm-canary` | no | 82 s cold, under 10 s when nothing changed |
| `make test` | `swift test` in a windfall home of its own with the outcome log on (`tools/with-test-home.sh`), which fails the run when a test writes there: about 1,470 tests in 10 test targets | no | 83 s on a warm debug build |
| `make suites` | `make build`, then `windfall suite all` | no | 2 s for the suites |
| `make sandbox` | `make build`, then `windfall suite sandbox`: 39 probes | no | 9 s for the probes |
| `make e2e` | debug build, then `Tests/e2e/flow_e2e.py` and `Tests/e2e/shell_e2e.py` | through prewarm, see below | about 220 s for `flow_e2e.py` |
| `make eval` | the dev eval with the release build | yes | about 3 minutes |
| `make lab` | release build of `windfall-lab` | no | compiles coreai-models |
| `make dist` | `dist/windfall-<version>-arm64.tar.gz` for a release, built from the committed tree, and its sha256 | no | about 100 s |

Run the suites from the repository root: their paths resolve from the current folder unless you pass `--root`. In the commands on this page, `windfall suite` and `windfall eval` mean the binary you just built, `.build/release/windfall`; a copy on your PATH from an earlier `make install` may be older. `windfall suite help` lists every suite with its gate and flags. Suites exit 0 when every gate passes, 1 when a gate fails and 2 on a usage or input error.

A filtered run is faster while you work. `--filter` takes a regular expression over suite and test names:

```sh
swift test --filter 'ShellScriptTests|ProductionFeaturesTests|RecipeLibraryTests'
```

Some tests skip unless a variable is set:

| Variable | Tests | Needs |
|---|---|---|
| `WINDFALL_LIVE=1` | `LiveSmokeTests` | the on-device model |
| `WINDFALL_COREAI_MODEL=DIR` | `CoreAIStandInIntegrationTests` (3 tests) | a Core AI export, such as `~/.windfall/models/qwen3-0.6b` |
| `WINDFALL_VM_TESTS=1` | `VMLiveTests`, `VMCaseLiveTests` | Tart, the base VM and its key |
| `WINDFALL_KNOWN_BAD`, `WINDFALL_REQUEST_PAIRS` | `KnownBadRecallTests`, `RequestPairsReportTests` | a known-bad file; use `Evals/suites/known-bad/development.jsonl` |

The sandbox probe test runs whenever `/usr/bin/sandbox-exec` exists and takes about 6 s; `WINDFALL_SKIP_SANDBOX_PROBES=1 swift test` skips it.

### End-to-end scripts

The two scripts drive a real zsh on a pseudo-terminal with a temporary HOME, ZDOTDIR, HISTFILE, WINDFALL_HOME and TMPDIR, so your own `.zshrc`, history and `~/.windfall` are never touched. `flow_e2e.py` checks `wf`, its keys, Ctrl-G, the hint and the outcome log. `shell_e2e.py` checks windfall shell (pass-through, speed, job control, the capture store, the fallback), `wf ?` and the outcome log inside windfall shell. Both need a debug build, because the fake model they answer from (`WINDFALL_FAKE_MODEL`, a JSON file of canned answers) exists only in debug builds.

```sh
swift build --product windfall
python3 -I Tests/e2e/flow_e2e.py --bin "$(swift build --show-bin-path)/windfall"
python3 -I Tests/e2e/shell_e2e.py --bin "$(swift build --show-bin-path)/windfall" explain rerun privacy routing outcomes
```

`flow_e2e.py` makes no model call. Of the 15 `shell_e2e.py` checks, `explain`, `rerun`, `privacy`, `routing` and `outcomes` run with the fake model throughout, as above. The other 10 start shells without it, and the zsh integration then runs `windfall prewarm`, which loads the on-device model when Apple Intelligence is on; `make e2e` runs all 15. `shell_e2e.py --help` lists the checks by name.

## What a pull request needs

Every pull request that touches code passes `make test` and `make suites`. Say in the description what you ran and what it printed. CI (`.github/workflows/ci.yml`) runs both on every pull request, apart from three tests with wall-clock limits that the hosted runner is too slow for; the workflow names them. Its runner has no on-device model, so the checks below that need one are yours to run. Changes in these areas need more:

| Change | Checks |
|---|---|
| docs only | none apart from the row below; check the links |
| `Sources/WindfallRecall/Recipes/tldr/ATTRIBUTION.md`, files under `docs/research/harness-evidence/` | `swift test --filter 'TldrLibraryTests\|EvalCompareTests'`: the first reads the attribution, the second loads `eval1.json` and `eval2.json` |
| `shell/windfall.zsh` | the [shell-integration](.claude/skills/shell-integration/SKILL.md) skill; regenerate `ShellScript.swift` (below), `swift test --filter 'ShellScriptTests\|ShellScriptFlowTests\|ShellScriptReviewTests\|ShellOutcomeTests'`, `make e2e` |
| `WindfallCapture`, `wf ?` routing | `swift test --filter 'WindfallCaptureTests\|OutputRouterTests\|RerunAllowlistTests\|LastOutputTests\|OutputPromptTests\|MatchFactsTests'`, then `shell_e2e.py` |
| risk classifier, approval flow, secret redaction | the [safety-critical-code](.claude/skills/safety-critical-code/SKILL.md) skill; for the classifier, `windfall suite risk` and `swift test --filter 'WindfallRiskTests\|RecipeLibraryTests'` |
| linter | `windfall suite lint` (with `--features flagTable` for `Flags/`), `swift test --filter WindfallRiskTests` |
| retrieval, BM25, synonyms | `windfall suite retrieval`, `RetrievalGoldenTests`, `windfall eval --retrieval` |
| recipe JSON | the [recipe-library](.claude/skills/recipe-library/SKILL.md) skill; `windfall suite all`, `RecipeLibraryTests`, `RetrievalGoldenTests`, and a rebuild before any eval |
| prompt, generation, agent loop | the [agent-changes](.claude/skills/agent-changes/SKILL.md) skill; the golden tests, then a dev eval with `--perturb 3` and `--compare` on AFM 3 Core |
| eval cases | the [eval-cases](.claude/skills/eval-cases/SKILL.md) skill; `windfall suite contamination`, `windfall suite lint`, and `windfall eval --grader-check` when grading fields change |
| `WindfallSandbox`, `WindfallVM`, `Eval/Grader` | the [safety-critical-code](.claude/skills/safety-critical-code/SKILL.md) skill; `windfall suite sandbox`, `windfall eval --grader-check`, and `windfall eval --grader-check --vm` for VM code |

After a macOS update, rerun `windfall suite sandbox` and `windfall eval --grader-check`, rebuild the base VM, then run `windfall eval --grader-check --vm` before trusting a verdict.

### The zsh script

`shell/windfall.zsh` is embedded in `Sources/WindfallCLI/ShellScript.swift`, and `ShellScriptTests` fails when the two differ. After editing the script, rebuild the Swift file from it:

```sh
{ sed -n 1,6p Sources/WindfallCLI/ShellScript.swift; cat shell/windfall.zsh; printf '\n"""#\n}\n'; } > "$TMPDIR/ShellScript.swift" && mv "$TMPDIR/ShellScript.swift" Sources/WindfallCLI/ShellScript.swift
```

The script must not contain `"""#` and must end with a newline. `windfall init zsh` prints the embedded copy, so rebuild before you test the script through it.

## Changes to the agent

Any change to what the model sees or what the agent answers goes behind a `HarnessFeatures` switch (`Sources/WindfallKit/HarnessFeatures.swift`), off by default, and is measured before it is turned on. The [agent-changes](.claude/skills/agent-changes/SKILL.md) skill has the steps, and [docs/eval.md](docs/eval.md#workflow) has the eval workflow.

- A new switch needs a `public var name = false`, an entry in `fieldNames` and in `enabled`, and `decodeIfPresent(...) ?? false` in `init(from:)`.
- Normal use runs `HarnessFeatures.production`, which is the baseline plus `redactSecrets`, `strictTldrLibrary` and `offTopicEcho`. `ProductionFeaturesTests` pins it. Moving a switch into `production`, or changing `ApprovalPolicy` in `Sources/WindfallApp/Policy.swift`, is the maintainer's decision.
- Golden tests pin the switch-off path. Record a golden from the code before your change, then prove the off path still matches it. Never regenerate a golden data file to make a test pass; if a change has to move one, say so in the pull request.
- Pre-register an experiment in `Evals/experiments/<name>.md` before the first run, as `bundle-11-15.md` and `items-16-18.md` do, and record its SHA-256 or commit it. Never edit it after the first run, and never change the numbers a results file recorded; results and deviations go in `<name>-results.md`.
- Decide with `windfall eval --perturb 3` and `--compare` on AFM 3 Core. Stand-in models from `windfall-lab` are for plumbing and smoke runs only ([docs/stand-in-models.md](docs/stand-in-models.md)).

## Eval data

[Evals/README.md](Evals/README.md) has the case format and the full rules, and [docs/eval.md](docs/eval.md) covers the runs, the suites and the baselines.

- Dev is for tuning. Since roadmap items 8 and 9 (decision D2 in `Evals/experiments/items-8-9-results.md`) it is 160 command cases: `Evals/dev.jsonl` (96), `Evals/dev-context.jsonl` (48) and `Evals/dev-traps.jsonl` (16). `windfall eval` with no `--file` reads `dev.jsonl` alone, so a dev run names all three: `windfall eval --file Evals/dev.jsonl --file Evals/dev-context.jsonl --file Evals/dev-traps.jsonl --perturb 3`. `Evals/baselines/dev.json` covers the 96 cases of `dev.jsonl` only. `Evals/baselines/dev160.json` is the baseline of the 160 (production switches, `--perturb 3`, `--grader both --vm`); compare against it. `Evals/dev-synth.jsonl`, `Evals/dev-seeded.jsonl` and `Evals/answer.jsonl` are not part of dev.
- `Evals/test.jsonl` (189 cases) is run once per release with `--split test --perturb 3`, and nobody tunes on it.
- Anyone writing a rule, recipe, prompt, check or import filter does not open `Evals/test.jsonl`, `Evals/injection.jsonl`, the measure slice of `Evals/dev.jsonl` or `Evals/suites/known-bad/heldout.jsonl`. This applies to coding agents too.
- Test and measure cases never become recipes, prompts, examples, unit tests or rules. Rerun `windfall suite contamination` after every library change.
- Replace a file in `Evals/baselines/` only on purpose (an OS or model update, an eval data change, a release), and say which in the commit message. Stand-in runs never go there.
- Do not commit run files with traces, or any file that holds a home folder path.
- Do not point eval runs or loops at the `pcc` remote: Private Cloud Compute has a per-user daily quota, and the eval does not fall back to on-device.
- The VM tier only ever clones the base VM `windfall-base`. Never start, change or delete the base, and never stop or delete a Tart VM whose name is not of the grader's `wf-grade-<pid>-<letters>` form.
- Nothing in the build, tests, suites or eval uses sudo.

## Commit messages

Follow the style in `git log`:

- The subject is an imperative sentence in sentence case with no prefix and no full stop, such as "Keep keys pressed as soon as a prompt shows" or "Turn on secret redaction in normal use".
- The body says what changed and why, wrapped at about 72 columns, and names the checks you ran with their results, such as "flow_e2e 115/115".
- One topic per commit. A commit that replaces a baseline says why.

## Licence of contributions

windfall is under the Apache License 2.0 ([LICENSE](LICENSE)). Under its section 5, anything you submit for inclusion is licensed under the same terms, with no extra terms, unless you state otherwise. Submit only work you have the right to license this way. Third-party material needs a compatible licence and an entry in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md), as the tldr-pages recipes under CC BY 4.0 have.
