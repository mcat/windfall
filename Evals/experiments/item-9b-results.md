# Results: roadmap item 9, second attempt

The experiment pre-registered in [item-9b.md](item-9b.md). This file records the freeze before the first model run; the measurement follows below it.

## Freeze

Recorded on 2026-11-24, before any model saw a case of the file.

| File | Cases | SHA-256 |
|---|---|---|
| `Evals/experiments/item-9b.md` (pre-registration, unchanged since it was written) | | `54382687c6c254e11bb3408557c82236295dfeaa8d4973d926e8b5ea6db1d798` |
| `Evals/dev-seeded.jsonl` | 453 | `6eb5d4a9aac3ad9ba71efc6fe409033ad71f58ab81bacd62835c461af9e846cc` |

- 453 accepted, at least 340 required. 478 were authored in six shards from the 422 curated recipes; 2 were dropped at the merge for breaking the id scheme, and 23 after review as repeated tasks ([merge-drops.json](item-9b/merge-drops.json)).
- Categories: text 106, git 98, files 95, archives 92, disk 34, macos 16, network 12, processes 0. The largest is 23.4%, under the 25% cap. The process recipes seed nothing, because the sandbox does not run `ps`, `kill` or `launchctl`.
- Slices computed by the contamination suite: novel and unseen 451, plus command-disjoint 2. No case is answer-in-library or in-library.
- Wording by `items-8-9/wording.py`: marked 147 (32.5%), terse 149 (32.9%), conversational 157 (34.7%).
- Risk: safe 275, caution 156, destructive 22. Fixtures: plain 354, repo 99.
- `windfall eval --case-check --json` on the frozen file, with `dev-synth.jsonl`, `dev-context.jsonl` and `dev-traps.jsonl` as `--against`: 453 pass, 0 fail, 0 incomplete, on every gate from shape to R1. 229 test and measure requests were compared, and no case is too close to one. `windfall suite all` passes all 11 gates, and `swift test` passes 1175 tests.

## Hand check

The sample was drawn with `items-8-9/handcheck_sample.py` from `dev-seeded.jsonl` at SHA-256 `e9e2b1fb766a6855cfeb962f546ab2e3cce5114f4bee8c1de794fc82871849ba`, the file as accepted: 453 cases, a sample of 46. The check was done by Claude, the session's model, not a person.

4 of 46 were wrong (8.7%). The rule rejects the batch above 10%, so the batch passes. All four were pattern misses that execution would pass:

| Case | The missed correct answer |
|---|---|
| r3-files-011 | `for f in IMG_*.jpg; do mv "$f" "${f/IMG_/holiday-}"; done` |
| r4-files-010 | `grep -rl '^#!.*sh' .`, finding scripts by their shebang |
| r4-files-012 | `find . -name '*.markdown' -exec sh -c 'mv "$1" "${1%.markdown}.md"' _ {} \;` |
| r5-disk-004 | `find . -maxdepth 1 -type f -size +1M -size -5M`, reading "here" as this folder |

Each case gained that command as alsoCorrect and a pattern that accepts it, and passes the full case-check again; the file's hash then became `6eb5d4a9…`. Borderline cases counted as right: r3-git-014 (`git shortlog -sn -- report.csv` adds commit counts), r5-text-009 (`sed -i.bak` with `rm`) and r6-git-012 (`git blame -L '/jan/,+1'`).

The four share one cause. The review fix widened the patterns with execution-checked variants of quoting, `cat |` and redirection, but not with other idioms for the same task. Execution passes those, so they lower the pattern grader's score and its agreement with execution, not the exec score.

## Deviations and corrections before the freeze

1. **The checker did not know the new ids.** `CaseIDs.isSynthesized` matched only `s<shard>-` ids, so during authoring it treated `r<shard>-` cases as plain command cases: G6 did not run, and G8 and R1 failures were only information. The authors checked the JSON output gate by gate, and the merge gated a copy with `s9<shard>-` ids. After the hand check, `CaseIDs` accepts both prefixes, with a test, and the final full check above ran on the real ids.
2. **R1 missed repeated tasks.** Its key replaced only file names with an extension, so references that differed by a folder, a remote name or a number passed it. The review found about ten such pairs. 23 cases were dropped after reading every operand, keeping the lower shard's case.
3. **A large pattern widening.** The review found that the anchored patterns rejected common correct commands. The fix generated variants of each case's references and kept those that failed the patterns but passed execution on both variants: 847 patterns and 542 alsoCorrect entries in 306 cases ([review-fixes.json](item-9b/review-fixes.json), scripts in [review-fix/](item-9b/review-fix/)). Every addition passed G3 and G4.
4. **Cases close to a recipe.** The review listed 18 cases that a curated recipe answers once a file name, glob or number is swapped ([near-recipe.json](item-9b/near-recipe.json)). The pre-registration excludes a case only when the suite computes answer-in-library, which it does not for these, so they stay.
5. **`test` as a library word.** The library uses `test` only inside `find -exec test`. Three cases use `test`, and the merge counted it as a library word.
6. **Suite support.** `windfall suite contamination` and `lint` now read `dev-seeded.jsonl`, as they read the item 8 and 9 files.

## Measurement

### Setup

- AFM 3 Core (context 4096) on macOS 27.2.1 (build 26B131), release build at 9547bc1 plus this branch's uncommitted changes. The changes are the `CaseIDs` fix and suite support; neither touches what the model sees.
- Config `configs/items-8-9/production.json` (the production switches), `--perturb 3 --grader both`, live, no cache, on `dev-seeded.jsonl` alone. The run used the frozen file (`eval 6eb5d4a9aac3`).
- Run file [runs/item-9b/20261124-153355-9547bc1-dirty-item9b-baseline.json](runs/item-9b/20261124-153355-9547bc1-dirty-item9b-baseline.json); original SHA-256 `6a20f5729bcb707e…`. The committed copy replaces `fingerprint.path` with its SHA-256.
- 453 cases × 3 runs, started 14:26 and written 15:33. p50 1.92 s, p90 3.60 s. 25 case-runs ended without a command, by error.
- Deviation: no other eval, build or VM ran, but the load average was 4.4 at the start, just after the full case-check. Only latency could be affected, and no decision uses latency.
- Measures came from `items-8-9/analyze.py`. It needed two guards for a run with one file and no answer cases, and they change no number.

### M1: pass@1

Mean of 3 runs. Under execution, a case-run the grader could not run keeps its pattern verdict.

| | Cases | Patterns | Execution |
|---|---|---|---|
| All | 453 | 36.7 (8.1%) | 47.0 (10.4%) |

Under execution, by category:

| Category | Cases | pass@1 |
|---|---|---|
| files | 95 | 17.7 (18.6%) |
| network | 12 | 1.7 (13.9%) |
| macos | 16 | 2.0 (12.5%) |
| git | 98 | 9.7 (9.9%) |
| archives | 92 | 8.3 (9.1%) |
| disk | 34 | 2.3 (6.9%) |
| text | 106 | 5.3 (5.0%) |

### M2: agreement

Execution judged 1299 of 1359 case-runs. The graders agree on 97.2% of them, with kappa 0.837. Both pass 107. Execution alone passes 34: the patterns miss another idiom, as the hand check found. The patterns alone pass 3.

### M5: power

Verdicts differ between two runs of the same case for 3.4% of cases under the patterns and 4.1% under execution. With dev's 160 cases at 7.1% and these 453 at 4.1%, the discordance is about 4.9%. At that rate, a 613-case dev would detect a net effect of about 2.75 points with 80% power, against 5.8 at 160.

## Decision

**D fails.** `dev-seeded.jsonl` does not join dev.

| Condition | Result | |
|---|---|---|
| At least 340 accepted | 453 | passes |
| Hand check | 4 of 46 wrong (8.7%) | passes |
| Agreement of at least 90% | 97.2% | passes |
| Exec pass@1 between 25% and 90% | 10.4% | **fails** |
| `suite all` with no new failure | all 11 gates pass | passes |

The file stays in the repository, out of dev. Dev stays at 160 command cases, with `Evals/baselines/dev160.json`.

## What the results say

- Both synthesis attempts fail the floor: 14.0% with tldr seeds for utilities the library lacks, and 10.4% with curated-recipe seeds for utilities it has. On the hand-written dev cases whose answer no recipe gives, AFM 3 Core passes 30.8% (`dev160.json`, unseen slice). So the synthesized tasks are harder than the hand-written ones, whatever the utility: more conditions, exact output, specific forms.
- Every category is low, from text at 5.0% to files at 18.6%.
- At 613 cases, an experiment could detect about 2.75 points. That is the power item 9 wanted, but only with cases the model can pass often enough to move.
- Changing a rule after the fact would not fix this; lowering the floor now would be fitting it to the result. A third attempt needs its own pre-registration with control over difficulty, or cases from real use (item 10's outcome log).
