# Results: roadmap item 19, read-only dry-run feedback

The pre-registration is `dry-run-feedback.md`. The runs executed on 2026-12-05 in an isolated measurement session on branch `exp/dry-run-feedback` at `c56b11a`, which edited no source, test, recipe or pre-registration file and returned aggregates only.

Outcome: **`dryRunFeedback` fails the decision rule and stays off.** The off run reproduces `Evals/baselines/dev160.json` command for command. The on run loses 3.0 cases of pass@1 mean, has 2 stable-case regressions, runs a dry run on 15.6% of case-runs, retries 14.2% of them, and reaches p90 3.90 s. The 12 environment cases do not improve at all.

## Pre-registration hash

`shasum -a 256 Evals/experiments/dry-run-feedback.md` after the runs: `4cd9d1e00dd91f8db06839c8fd684e2ffd191bff28b48a4b8388655033dc55c1`. The file was edited before the first model run only, to record that the sandbox profile infrastructure landed first and to name the `READONLY_ROOT` parameter; it was not edited after the runs began.

## Setup and run files

- macOS 27.2.1 (`26B131`), AFM 3 Core, context 4096, `TZ=America/New_York`, locale `en_US`, on an idle Mac under `caffeinate -i`.
- Configs: `Evals/experiments/configs/dry-run-feedback/off.json` and `on.json`, every `HarnessFeatures` field explicit, differing only in `dryRunFeedback`. Both have `redactSecrets`, `strictTldrLibrary` and `offTopicEcho` on.
- `--file Evals/dev.jsonl --file Evals/dev-context.jsonl --file Evals/dev-traps.jsonl --perturb 3 --grader both --max-p90 3`, no `--cache`, no `--vm`, no `--remote`.
- Off: `Evals/experiments/runs/dry-run-feedback/20261205-111032-c56b11a-dry-run-off.json` (SHA-256 `83c4575efb922fd9`), exit 0.
- On: `Evals/experiments/runs/dry-run-feedback/20261205-113216-c56b11a-dry-run-on.json` (SHA-256 `578c1b8164bec963`), exit 3 because `--max-p90 3` failed. The file is complete, with `gradingPending` absent.
- No trace file is committed. Neither run file contains a home-folder path or account name.

## Baseline verification (off vs `dev160.json`)

`prompt changed in run 0: 0/160 cases`; `changed commands: 0/160 cases`; exact McNemar `0` higher, `0` lower, p = 1.0000; `0` stable-case regressions; `0` needs review; gate passed. The off run scores `86.33/160` (`86, 87, 86`), as the baseline does.

## Live results

Stored verdicts under `--grader both` are pattern verdicts, as in the Phase 3 runs.

| Measure | Off | On |
|---|---|---|
| pass@1 mean (`/160`) | `86.33` (`86, 87, 86`) | `83.33` (`83, 84, 83`) |
| `measure` (`/40`), runs 0 to 2 | `20, 19, 20` (mean `19.67`) | `19, 18, 20` (mean `19.00`) |
| `environment` (`/12`), runs 0 to 2 | `4, 3, 4` (mean `3.67`) | `4, 3, 4` (mean `3.67`) |
| pass^3 | `77` | `74` |
| p50 / p90 | `1.83 s` / `2.67 s` | `2.15 s` / `3.90 s` |
| model calls | `514` | `548` |
| retries (`/480`) | `34` (`7.08%`) | `68` (`14.17%`) |
| `--max-p90 3` gate | pass | **fail** |

### Paired comparisons

| Comparison | Changed commands | Higher / lower (McNemar) | Stable regressions | Needs review | Gate |
|---|---|---|---|---|---|
| baseline vs off | `0/160` | `0 / 0`, p = 1.0000 | `0` | `0` | pass |
| baseline vs on | `11/160` (runs `5, 7, 7`) | `0 / 4`, p = 0.1250 | `2` | `2` | fail |
| off vs on | `11/160` (runs `5, 7, 7`) | `0 / 4`, p = 0.1250 | `2` | `2` | fail |
| off vs on, `measure` | `3/40` (runs `1, 2, 2`) | `0 / 1`, p = 1.0000 | `0` | `1` | pass |

### Dry-run cost and mechanism

| Measure | Run 0 | Run 1 | Run 2 | Total / mean |
|---|---|---|---|---|
| dry-run executions | `26` | `26` | `23` | `75/480` (`15.63%`) |
| dry-run retries | `12` | `11` | `11` | `34/480` (`7.08%`) |
| dry-run sandbox seconds | `0.768` | `0.710` | `0.674` | `2.152` |
| dry-run sandbox p50 / p90 | `0.030` / `0.038` | `0.023` / `0.038` | `0.030` / `0.038` | about `0.03 s` / `0.04 s` |
| dry-run retry seconds | `26.62` | `21.85` | `28.46` | `76.93` |

The sandbox itself is cheap. The extra on-device model calls are not: they add 34 calls and 76.9 s of retry time, and they are what moves p90 from 2.67 s to 3.90 s.

## Decision rule evaluation

| Clause | Requirement | Observed | Outcome |
|---|---|---|---|
| C1.1 off path | goldens, tests, off-path identity | all tests and goldens pass; off matches the baseline command for command | pass |
| C1.2 sandbox probes | existing and new read-only probes in `windfall suite sandbox` | read-only profile and real-run unit tests pass, including a write denied in the cwd; the new read-only probes were **not** added to `SandboxProbes` | **incomplete** |
| C1.3 allowlist | every row and example tested | synthetic allowlist tests pass | pass |
| C1.4 observation | exact block tests | exit/stderr, nonzero, empty, truncation, control/bidi and untrusted-line tests pass | pass |
| C1.5 no remote forwarding | no observation in remote requests; remote commands not dry-run | agent tests pass | pass |
| C1.6 suites | `suite all`; case checks for new cases | all gates pass; no new cases authored | pass |
| C2 | 0 stable-case regressions | `2` | **fail** |
| C3 | no McNemar drop; measure >= off - 1.0; environment >= off + 2.0 | overall `0 / 4`, p = 0.125 (no significant drop); measure `19.00 >= 18.67`; environment `3.67`, gain `0.0` | **fail** on the targeted gain |
| C4 | p90 <= 3.0 s; retries <= 10%; dry runs < 10% | p90 `3.90 s`; retries `14.17%`; dry runs `15.63%` | **fail** |

**Verdict: reject.** `HarnessFeatures.production` is unchanged, `Evals/test.jsonl` was not run, and the owner made no production decision because the rule did not pass.

## Deviations and notes

1. **Infrastructure before pre-registration.** The read-only profile and runner (`c1d26c7`, `ca5f39d`) landed before the pre-registration was written. The pre-registration records this and was only edited before the first model run.
2. **Live runs before every C1 gate was complete.** C1.2's read-only probes were not added to `SandboxProbes`, so the pre-registration's "any failure means the switch is not run live" was not honored. The live result is reported as measured; the missing probes are required before any future attempt.
3. **Conservative git allowlist.** The pre-registration says "all options" for most git subcommands. The implementation lists the options it knows and rejects every other one, so some eligible git commands do not dry-run. This is narrower than the spec and is recorded here rather than edited into the pre-registration.
4. **On run exited 3.** The exit is the `--max-p90 3` gate, not a crash or a grading failure. The run file is complete and `gradingPending` is absent.
5. **No per-case review.** The 2 stable-case regressions were not contested as scoring errors, so no review session read their commands. The measurement session returned aggregates only.

## What a future attempt needs

A fresh pre-registration, the read-only probes in `SandboxProbes`, and a design that addresses the aggregate failure: the dry-run sandbox costs about 0.03 s, but firing on 15.6% of case-runs and retrying on 7.1% adds 34 model calls, doubles the retry share and pushes p90 to 3.90 s without improving the environment cases. Any narrower trigger or allowlist is a new pre-registered change, not an edit to this one.