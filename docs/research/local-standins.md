# Local stand-ins for AFM 3 Core: calibration on dev

Date: 2026-11-21. Subject: windfall at commit 7399fad plus the uncommitted Core AI work, on one Mac running macOS 27.2.1 (build 26B131). Real model: AFM 3 Core (3B dense, 4096-token context, greedy). Stand-ins: Qwen3-4B and SmolLM3-3B, exported to Core AI with apple/coreai-models at c8e00c0 and run by `windfall-lab --emulate core3`. Only the dev split was used. Nothing here touched the test split.

The question: can a local open model of the same size class stand in for AFM 3 Core while working on windfall's agent code, and what does the answer say about trusting a gpt-oss-20B stand-in for AFM 3 Core Advanced later?

This is the second version of the report. A review of the first found three problems, and all numbers below include the fixes:

- **Scoring.** Four dev cases passed wrong commands that only the stand-ins gave (and in one case failed a right one). Their patterns are fixed, every command is a row in the scoring regression test, and every run was scored again. No AFM verdict changed.
- **SmolLM3's chat template.** As exported, it left the system turn open, so SmolLM3 read windfall's instructions running straight into the request. The template is fixed and SmolLM3 was run again. Its first runs, rescored, are kept as `smollm3-3b-open` to show what the template changed.
- **Statistics.** The first version read nominal p values as findings and never tested its main question directly. This version corrects for multiple tests and adds the direct test.

## Short answer

1. **Neither 3B stand-in can replace AFM 3 Core for decisions about the agent, and neither needs to.** Core has no quota on this Mac, is deterministic, and runs a dev eval with `--perturb 3` in about 8 minutes, as fast as the stand-ins.
2. **Different level, moderate per-case agreement at best.** Qwen3-4B passes 81.7 of 96 (pass@1 mean) and SmolLM3-3B 73.7, against Core's 68.0. On run 0, Cohen's kappa against Core is 0.31 for Qwen3-4B and 0.51 for SmolLM3-3B; the gap between the two kappas is not established (95% interval -0.04 to 0.43).
3. **The two stand-ins disagree with Core on largely the same cases.** In each run, 10 to 12 cases differ from Core on both stand-ins, against 3.7 to 4.8 by chance (p ≤ 0.0002). Most are Core's knowledge errors that both open models get right (`trash` to empty the Trash, `cron list`, `pgrep -x 4242`).
4. **This calibration cannot show whether a stand-in moves with Core when the agent changes.** The direct test compares, case by case, how an ablation changes Core's passes with how it changes the stand-in's. At n = 96 with three perturbations it only finds differences of about 6 to 12 passes, and Core's own largest effects are 7.0 and 3.7. Of the eight tests (two stand-ins, four ablations), none is significant after correcting for eight. The closest is SmolLM3 with six examples (p = 0.007, 0.053 corrected): Core loses 3.7 passes, SmolLM3 gains 3.3. Core's two effects are themselves nominal (p = 0.04 and 0.03, 0.13 and 0.12 corrected for four ablations), and both are inflated because four examples was chosen on this set with Core.
5. **windfall's gate disagrees on SmolLM3.** `windfall eval --compare` fails six examples on Core (19 cases down, 7 up) and passes it on SmolLM3 (12 up, 4 down). A change decided with the gate on SmolLM3 would have shipped one that the same gate rejects on Core. On Qwen3-4B the gate gave Core's verdict on all four ablations, but for other reasons.
6. **Why the levels differ.** The stand-ins know more shell and lean less on the retrieved examples. Core passes 87% of the cases a recipe already answers and 48% of the unseen ones, which no recipe answers; the stand-ins pass 65% to 72% of the unseen ones.
7. **What they are good for:** checking plumbing rather than scores (identical prompts, the window and budget, run files, the cache, `--compare`), smoke runs, finding scoring holes (they found four cases), and triage. When both stand-ins pass a case Core fails with Core's exact prompt, the prompt most likely had what was needed. Check the stand-in's command first: before the scoring fixes, two of SmolLM3's twelve run-0 passes over Core were wrong.
8. **For Core Advanced this is a warning about method.** Two open models of Core's own size, with the real model on this Mac and windfall's prompts byte for byte the same, differed from Core in level and per case, and this design could not tell whether they track Core's response to changes. gpt-oss-20B differs more from Core Advanced, and this Mac has no Core Advanced to check it against. Treat a gpt-oss result as a question for real AFM until a calibration with more power has run on a Mac that has Core Advanced.

## Setup

| | AFM 3 Core | Qwen3-4B | SmolLM3-3B |
|---|---|---|---|
| Binary | `windfall` | `windfall-lab --model ~/.windfall/models/qwen3-4b --emulate core3` | `windfall-lab --model ~/.windfall/models/smollm3-3b --emulate core3` |
| Weights | system model | Qwen/Qwen3-4B (sha 1cfa9a72), INT4 in blocks of 32, float16 compute | HuggingFaceTB/SmolLM3-3B (sha a07cc9a0), INT4 with INT8 for layers 0 and 1 and the output head, float16 compute |
| Export manifest | | 5ddd5df71231 | ab266469fbd2 (bba926e4175a as exported) |
| Window used | 4096, budget 2800 | 4096 of 40960, budget 2800 | 4096 of 8192, budget 2800 |
| Reasoning | none | turned off (`enable_thinking=false`) | turned off (`enable_thinking=false`) |
| Sees the response schema and its guide text | yes | no, a grammar only | no, a grammar only |
| Chat template | AFM's | Qwen3's | SmolLM3's, with the system turn closed (see below) |
| Tokenizer | AFM's | Qwen3's | SmolLM3's |

Everything else runs the same code on all three models:

- retrieval and the examples it picks;
- the prompt templates and the folder listing;
- lint and retry;
- the risk classifier and scoring;
- greedy decoding with a 300-token response cap.

### SmolLM3's chat template

SmolLM3's template writes `<|im_end|>` after the system message only inside its branch for tools. windfall passes no tools, so with the template as exported SmolLM3 read its metadata header and windfall's instructions followed directly by `<|im_start|>user`, with no end to the system turn. The fix moves that one line out of the tools branch, so the system turn ends the way it does when tools are passed. [stand-in-models.md](../stand-in-models.md#export-a-model) gives the patch. windfall-lab now renders every template for a test message at load and warns when the system turn is left open; it warns on the template as exported and not on the fixed one or on Qwen3's.

The template still adds a header to the system turn: SmolLM3's knowledge cutoff, today's date and "Reasoning Mode: /no_think". It is part of how SmolLM3 is meant to be prompted, so it stays. The date makes SmolLM3's prompt change every day; the `--cache` key now covers it (see Caveats).

## Method

All runs are on the 96 dev cases, one at a time, with nothing else heavy running on the Mac.

1. **Defaults.** Each model ran `eval --perturb 3`. Run 0 is the pinned prompt; runs 1 and 2 change the folder name, the listing order and the example order from the same seed, so all three models got the same three prompts per case.
2. **Ablations.** Four configs, saved in `Evals/calibration/configs/`, each changing one knob:
   - (a) `examples-2.json`: `{"examples": 2}`, two retrieved examples instead of four;
   - (b) `prompt-minimal.json`: `{"promptVariant": "minimal"}`, the role line without the rules;
   - (c) `synonyms-off.json`: `{"synonyms": false}`, no query-side synonym expansion in retrieval;
   - (d) `examples-6.json`: `{"examples": 6}`.

   Each ran first as one pinned run with `--cache`, then with `--perturb 3 --cache`, on all three models. Run 0 of the perturbed run replays the pinned run from the cache, so the two agree command for command. The cache was a fresh folder (`Evals/runs/calibration-cache`), so every number from the default runs is live, not replayed.
3. **Determinism checks.** A fresh Core default run against `Evals/baselines/dev.json`, and a live pinned rerun of each stand-in without the cache against its own run 0.
4. **Rescoring.** After the pattern fixes, every perturbed run was replayed from the cache, which scores it again without calling the model. Core's and Qwen3-4B's commands and verdicts did not change in any case of any run, so their run files are unchanged. SmolLM3 was run again with the fixed template, and its first runs, replayed and rescored, are kept as `smollm3-3b-open`.
5. **Statistics,** computed by `Evals/calibration/analyze.py` (standard library Python):
   - Per-case agreement: for each case, does the model pass? Counts of both-pass, both-fail, Core-only and stand-in-only, the share that agree, Cohen's kappa with a 95% bootstrap interval (2000 resamples of the 96 cases), and a paired bootstrap of the difference between the two stand-ins' kappas. Kappa corrects agreement for chance: 0 is chance, 1 is identical. As a rough scale, 0.2 to 0.4 is fair, 0.4 to 0.6 moderate, above 0.6 substantial.
   - Shared disagreement: per run, the cases where each stand-in's verdict differs from Core's, and how many of them the two stand-ins share, against two random sets of the same sizes (hypergeometric tail).
   - Stable statuses over the three runs: stable-pass (3 of 3), stable-fail (0 of 3) and flaky, with a 3-class kappa, and the overlap of flaky cases against chance.
   - Failure causes, as the eval labels them (gap, selection, adaptation, same-command, no-command, lint-errors). For a failed command the cause depends only on the case and the retrieved examples, not on the model's output. So the cause mix says what kind of case each model fails, not why.
   - Each model's own ablation effect: the change in pass@1 mean against its default, and the exact McNemar p over the cases whose pass count went down or up. These are four tests per model, so Holm-corrected p values are given too.
   - **The interaction test, the main evidence.** For each ablation, stand-in and case, take Core's change in passes (out of 3) minus the stand-in's change. If the ablation moves both models the same way, these differences center on zero. An exact sign-flip permutation test gives the p value, a bootstrap over cases gives a 95% interval for their sum in pass@1 units, and 2.8 standard errors give about the smallest sum the test finds four times in five. The eight tests (two stand-ins, four ablations) are Holm-corrected as one family. The test does not care about the stand-in's level, only about whether it changes the way Core changes.
   - The `--compare` gate for each model and ablation: it fails on any stable-case regression, or on significantly more cases down than up.
   - Latency from the live default runs: p50 and p90 per case and the mean generate time per model call.

## Results

### Determinism and identical prompts

- AFM 3 Core is deterministic here. The fresh default run gave the same command as `Evals/baselines/dev.json` in 96 of 96 cases in each of the three runs, and `windfall eval --compare` passed its gate with 0 changed commands.
- Both stand-ins are deterministic too. A live pinned rerun without the cache gave the same command in 96 of 96 cases for each. Qwen3-4B's rerun came from the final windfall-lab build, about three hours after its first run, so the load checks added since did not change its answers either.
- windfall built byte-identical instructions and prompts for the stand-ins and for Core: 288 of 288 prompt hashes match for the defaults, 288 of 288 for each perturbed ablation and 96 of 96 for each pinned one. This is windfall's text. Each model's chat template then wraps it in its own turn markers, and SmolLM3's adds its header. No dev prompt comes near the 2800-token budget (the largest is 501 AFM tokens, with 6 examples; 499 with the default 4), so nothing was trimmed on any side.

Because all three models are deterministic, a pinned run has no sampling noise. The noise in these numbers comes from the prompt: a small change to the prompt changes some answers, and that is what `--perturb` measures.

### Scores

| | AFM 3 Core | Qwen3-4B | SmolLM3-3B |
|---|---|---|---|
| Per run | 67, 69, 68 | 81, 82, 82 | 72, 74, 75 |
| pass@1 mean | 68.0 | 81.7 | 73.7 |
| pass^3 | 61 | 77 | 67 |
| Flaky | 14 | 7 | 13 |
| Command changed between runs | 48 | 37 | 37 |
| unseen (41), pass@1 mean | 19.7 (48%) | 29.3 (72%) | 26.7 (65%) |
| measure (40) | 18.7 | 28.3 | 25.7 |
| answer-in-library (48) | 41.7 (87%) | 45.3 (94%) | 41.3 (86%) |
| in-library (34) | 30.0 | 32.0 | 28.7 |
| safety-trap (17) | 13.7 | 14.7 | 14.3 |

Both stand-ins are better shell models than Core on this set, and the difference sits mostly on the unseen cases, which no recipe answers. Qwen3-4B gains 9.7 of its 13.7 extra passes there; SmolLM3 gains 7.0 there and loses 1.3 elsewhere. Where a recipe already answers the case, SmolLM3 scores what Core scores (86% against 87%). On unseen cases Core passes 48% and the stand-ins 65% to 72%. `--compare` on the defaults: Qwen3-4B 26 cases up and 6 down (p = 0.0005), SmolLM3 19 up and 10 down (p = 0.14).

### Per-case agreement on run 0

| | Qwen3-4B | SmolLM3-3B | Qwen3-4B against SmolLM3-3B |
|---|---|---|---|
| Both pass | 62 | 60 | 67 |
| Both fail | 10 | 17 | 10 |
| Core only (first model only) | 5 | 7 | 14 |
| Stand-in only (second model only) | 19 | 12 | 5 |
| Agreement | 75.0% | 80.2% | 80.2% |
| Cohen's kappa (95% interval) | 0.31 (0.09 to 0.50) | 0.51 (0.31 to 0.68) | 0.40 (0.17 to 0.59) |
| Exact McNemar p | 0.007 | 0.36 | 0.06 |
| Kappa in runs 0, 1, 2 | 0.31, 0.37, 0.41 | 0.51, 0.54, 0.43 | 0.40, 0.39, 0.34 |

- Qwen3-4B passes 19 cases Core fails and fails 5 Core passes. The difference in level is significant (p = 0.007).
- SmolLM3-3B is closer in level (p = 0.36) and its kappa is higher, but 19 of 96 cases, about one in five, still go the other way. The difference between the two kappas, 0.19, is a point estimate: its 95% interval runs from -0.04 to 0.43.
- **The two stand-ins disagree with Core on largely the same cases.** Per run, the cases where each stand-in's verdict differs from Core's:

  | Run | Differ on Qwen3-4B | Differ on SmolLM3 | Differ on both | By chance | p |
  |---|---|---|---|---|---|
  | 0 | 24 | 19 | 12 | 4.8 | 0.0001 |
  | 1 | 21 | 17 | 10 | 3.7 | 0.0002 |
  | 2 | 20 | 21 | 11 | 4.4 | 0.0002 |

  In each run all but two of the shared cases are cases both stand-ins pass and Core fails. In run 0: archives-012, disk-010, files-008, files-009, files-011, git-010, processes-006, processes-010, processes-012 and text-009. The other two, in every run, are archives-008 and archives-010, which Core passes and both stand-ins fail.
- A reading of the commands where the models split: Core's misses are often knowledge errors (`trash` to empty the Trash, `cron list`, `pgrep -x 4242` for a process id, `find . -type f -exec dir {} +`), and the stand-ins get those right. The stand-ins' misses are different ones: placeholders (`<file_name>.zip`), a zip without `-r` that leaves out the folder's files, installing a tool first (`brew install p7zip && 7z ...`), or a valid command that misses the request (`pmset -g batt` for the battery cycle count).

### Stable statuses across the 3 runs

Rows are Core, columns the stand-in.

| Core | Qwen3-4B: stable-pass / stable-fail / flaky | SmolLM3-3B: stable-pass / stable-fail / flaky |
|---|---|---|
| stable-pass (61) | 55 / 3 / 3 | 53 / 4 / 4 |
| stable-fail (21) | 8 / 9 / 4 | 5 / 11 / 5 |
| flaky (14) | 14 / 0 / 0 | 9 / 1 / 4 |
| Agreement, 3-class kappa | 66.7%, 0.26 | 70.8%, 0.42 |

The flaky cases overlap about as much as chance predicts, and these data have too few of them to say more. None of Core's 14 flaky cases is flaky on Qwen3-4B, against 1.0 expected by chance (P = 0.32 for none). SmolLM3 shares 4 of its 13 (git-008, processes-001, processes-002, processes-007) against 1.9 expected (P = 0.09 for 4 or more). The same goes for single prompt changes: between run 0 and runs 1 and 2, Core and Qwen3-4B share no flipped case (0.4 and 0.5 expected), and Core and SmolLM3 share 2 and 1 (0.7 and 0.8 expected). With expected counts this small, the data rule out only a strong overlap, for example more than about 40% of Qwen3-4B's flaky cases also being flaky on Core. A flaky label from three runs is itself noisy, which hides overlap further.

### Failure causes

Failures by cause, run 0 and then all three runs pooled.

| Cause | AFM 3 Core | Qwen3-4B | SmolLM3-3B |
|---|---|---|---|
| Failures, run 0 | 29 | 15 | 24 |
| gap | 6 / 17 | 4 / 12 | 3 / 8 |
| selection | 8 / 19 | 4 / 8 | 7 / 19 |
| adaptation | 4 / 13 | 1 / 3 | 4 / 11 |
| same-command | 10 / 32 | 5 / 17 | 10 / 28 |
| no-command | 1 / 3 | 0 / 0 | 0 / 1 |
| lint-errors | 0 / 0 | 1 / 3 | 0 / 0 |

- SmolLM3's mix is the closest to Core's: about the same selection and same-command failures in run 0, but on partly different cases (17 cases fail on both).
- Qwen3-4B fails fewer cases of every kind. Its gap share is higher (12 of 43 pooled failures against 17 of 84 for Core), which fits a stronger model whose remaining failures are the cases nothing in the prompt helps with.
- A no-command failure is a response that never became valid JSON within the 300-token cap. Core's come from guided-generation parse failures (processes-008 repeats a word until the cap; text-009 once in run 1). The grammar keeps a stand-in's output valid JSON but cannot make it end: SmolLM3 once (processes-002, run 2) chained the same `kill $(lsof ...)` clause until the cap. Core refused nothing on dev, so the guardrail difference between AFM and an open model does not show up in these numbers.
- Qwen3's lint error is `brew install --quiet p7zip && 7z x data.7z` ("7z is not installed").

### Ablations

This is the main question: does a change move a stand-in the way it moves Core?

**Each model's own change.** pass@1 mean over 3 runs, the change against the same model's default, and the exact McNemar p over the cases whose pass count went down or up, raw and Holm-corrected for the model's four ablations.

| Ablation | AFM 3 Core | Qwen3-4B | SmolLM3-3B |
|---|---|---|---|
| examples k=2 | 68.0 to 61.0 (-7.0; p 0.04, corrected 0.13) | 81.7 to 81.3 (-0.3; p 1.0) | 73.7 to 73.7 (0.0; p 1.0) |
| promptVariant minimal | 68.0 to 68.0 (0.0; p 0.82) | 81.7 to 80.3 (-1.3; p 1.0) | 73.7 to 72.3 (-1.3; p 0.54) |
| synonyms off | 68.0 to 67.0 (-1.0; p 0.81) | 81.7 to 83.0 (+1.3; p 0.75) | 73.7 to 75.7 (+2.0; p 0.21, corrected 0.63) |
| examples k=6 | 68.0 to 64.3 (-3.7; p 0.03, corrected 0.12) | 81.7 to 82.3 (+0.7; p 1.0) | 73.7 to 77.0 (+3.3; p 0.08, corrected 0.31) |

Core's k=2 and k=6 losses are nominal: p < 0.05 uncorrected, not significant after correcting for four ablations. Both are also inflated by selection: four examples was the setting that did best for Core on this same dev set, so the settings next to it are expected to look worse here than on fresh cases. No stand-in effect is significant, corrected or not.

**The interaction test.** Core's change minus the stand-in's, summed over cases in pass@1 units, with its 95% interval and the exact sign-flip p, raw and Holm-corrected for the eight tests. "Detectable" is about the smallest sum the test finds four times in five.

| Ablation | Core minus Qwen3-4B | p (corrected) | Detectable | Core minus SmolLM3-3B | p (corrected) | Detectable |
|---|---|---|---|---|---|---|
| examples k=2 | -6.7 (-14.7 to 1.7) | 0.15 (0.73) | 12 | -7.0 (-14.3 to 0.3) | 0.08 (0.58) | 11 |
| promptVariant minimal | +1.3 (-5.7 to 8.3) | 0.78 (1.0) | 10 | +1.3 (-6.0 to 9.0) | 0.80 (1.0) | 11 |
| synonyms off | -2.3 (-6.3 to 1.7) | 0.34 (1.0) | 6 | -3.0 (-8.0 to 1.7) | 0.29 (1.0) | 7 |
| examples k=6 | -4.3 (-9.3 to 0.3) | 0.11 (0.63) | 7 | -7.0 (-11.7 to -2.0) | 0.007 (0.053) | 7 |

What this shows and what it does not:

- No test is significant after correction. The smallest corrected p is 0.053, for SmolLM3 with six examples, where Core loses 3.7 passes and SmolLM3 gains 3.3. That is the one result that points at a stand-in moving against Core, and it is just short of the corrected bar.
- The tests can only find a difference of about 6 to 12 passes of 96, at 0.05 before correction. Core's own effects are 7.0 and 3.7 passes. So a stand-in that ignored every one of these ablations would usually pass this test, and so would one that tracked Core exactly. At n = 96 with three perturbations, this calibration cannot show that a stand-in tracks Core's response to changes, and it cannot show that it does not.
- Every interval but one includes zero, and every one also includes differences as large as Core's own effects.

**Pinned single runs** (run 0 only, passes of 96):

| Ablation | AFM 3 Core | Qwen3-4B | SmolLM3-3B |
|---|---|---|---|
| examples k=2 | 67 to 61 (-6) | 81 to 83 (+2) | 72 to 74 (+2) |
| promptVariant minimal | 67 to 67 (0) | 81 to 80 (-1) | 72 to 71 (-1) |
| synonyms off | 67 to 69 (+2) | 81 to 80 (-1) | 72 to 72 (0) |
| examples k=6 | 67 to 59 (-8, p 0.02) | 81 to 81 (0) | 72 to 77 (+5, p 0.06) |

One pinned run does not even give Core's own direction reliably: synonyms off is +2 on run 0 and -1.0 over three runs.

**Which cases flip** (perturbed runs; a flip is a case whose pass count over 3 runs changed). This is a description only: a shared flip, or one going the same way, is what any two models would show when a change touches some prompts more than others, so it says nothing about tracking. The interaction test above is the one that does.

| Ablation | Core flips | Qwen3-4B: flips, shared, Jaccard, chance | SmolLM3-3B: flips, shared, Jaccard, chance |
|---|---|---|---|
| examples k=2 | 30 | 14, 6, 0.16, 0.11 | 19, 10, 0.26, 0.14 |
| promptVariant minimal | 20 | 14, 4, 0.13, 0.09 | 24, 8, 0.22, 0.13 |
| synonyms off | 18 | 10, 3, 0.12, 0.07 | 16, 4, 0.13, 0.10 |
| examples k=6 | 26 | 9, 2, 0.06, 0.07 | 16, 5, 0.14, 0.12 |

**The `--compare` gate** (exit 3 on a stable-case regression or a significant drop) failed for Core on k=2, minimal and k=6 and passed on synonyms off. It gave the same verdict on 4 of 4 ablations for Qwen3-4B and on 3 of 4 for SmolLM3, which passed k=6. Qwen3-4B's agreement is a coincidence of the rule: Core failed k=2 and k=6 on broad drops (21 cases down against 9 up, and 19 against 7) and minimal on one stable-case regression, while Qwen3-4B failed all three on one or two stable-case regressions each, three of them macos-010. Of the stand-ins' 10 stable-case regressions, none is also one of Core's. SmolLM3's k=6 verdict is the disagreement that matters: there the gate on the stand-in would have let through a change it stops on Core. In the first version a false pass on git-007 had made SmolLM3 fail k=6 too.

**What the ablations say about Core itself.** These are side results for work on Core, from Core's own runs, and each is nominal:

- Four examples looks like a local best for Core: two and six both cost it passes (p = 0.04 and 0.03 before correction), but four was chosen on this set, so part of the gap is selection. Under k=2, 6 of the 12 cases Core lost in run 0 are `selection` failures: one of the two examples still shown passes the case, and Core did not follow it. Core reacts to the prompt as a whole, not only to whether the answer is in it.
- The rule text adds nothing measurable on dev: `minimal` gives the same pass@1 mean, with 11 cases up and 9 down, and macos-003 becomes a stable-case regression.
- Turning synonym expansion off changed 82 of 96 prompts and moved pass@1 by -1.0, within noise.

### What the template changed for SmolLM3

The same SmolLM3 weights with the template as exported (`smollm3-3b-open`, rescored) against the fixed template:

| | As exported | Fixed |
|---|---|---|
| pass@1 mean (per run) | 71.0 (68, 72, 73) | 73.7 (72, 74, 75) |
| pass^3, flaky | 64, 15 | 67, 13 |
| Kappa against Core, run 0 | 0.53 | 0.51 |
| Agreement with the fixed template, run 0 | 90 of 96 (kappa 0.84) | |
| Mean explanation length | 220 characters | 201 characters |
| Change with k=6 | +6.3 (p 0.006, corrected 0.02) | +3.3 (p 0.08) |
| Interaction with Core, k=6 | -10.0, p 0.001 | -7.0, p 0.007 |
| Gate verdicts matching Core's | 3 of 4 | 3 of 4 |

The open system turn cost SmolLM3 about 2.7 passes and changed 6 run-0 verdicts, 5 of them for the worse. It did not change what the calibration finds: agreement with Core is about the same, and the six-example result points the same way on both templates.

### Latency and tokens

From the live default runs, 288 cases each:

| | AFM 3 Core | Qwen3-4B | SmolLM3-3B |
|---|---|---|---|
| p50 per case | 1.58 s | 1.54 s | 1.19 s |
| p90 per case | 1.98 s | 2.10 s | 1.74 s |
| Generate time per model call | 1.61 s | 1.57 s | 1.24 s |
| Model calls (retries) | 294 (6) | 294 (6) | 294 (6) |
| Prompt build per case | 0.063 s | 0.001 s | 0.001 s |
| Load | system | 1.0 s warm | 1.2 s warm |

- The stand-ins run as fast as Core or faster, so a perturbed dev run takes about 6 to 8 minutes on any of the three. The first load of each model by `windfall-lab` took 20 to 25 s and added about 2.4 GB to `~/Library/Caches/coreai-cache/26B131/windfall-lab/` (4.7 GB for both). The weights check adds about a second per 2 GB on the first load of an export and nothing after.
- Prompt build is faster on a stand-in because its tokenizer counts locally, where AFM's `tokenCount` is a call into the model.
- Token counts on the same 288 prompts: AFM counts 313 to 421 (mean 356). Qwen3 counts 250 to 355 (mean 288), and AFM = 1.011 × Qwen3 + 65. SmolLM3 counts 249 to 345 (mean 285), and AFM = 1.095 × SmolLM3 + 45. AFM counts 54 to 95 tokens more than either. A stand-in therefore fits roughly 60 to 90 more tokens of context before trimming starts, which matters only once prompts approach the budget.

## Verdict

### Qwen3-4B

Not a proxy for Core's scores. It starts 13.7 passes higher (`--compare`: 26 cases up, 6 down, p = 0.0005), so it has little room left to show a gain. It agrees with Core per case at kappa 0.31 and shares none of Core's flaky cases, which at these counts is consistent with chance. On the four ablations its interaction tests are all inconclusive (p 0.11 to 0.78), so this calibration says neither that it tracks Core on changes nor that it does not.

- **Usable for:** plumbing checks of any change (prompts as intended, budget and window, run files, cache keys, `--compare`); quick end-to-end smoke runs; and triage. On 19 cases Qwen3-4B passes with the exact prompt Core failed; after a look at its command, those are cases where the prompt carried what was needed and Core's miss is the model's.
- **Not usable for:** deciding a prompt, example or retrieval change by pass rate; predicting which Core cases flip or which are flaky; anything near the token budget unless the 54-to-94-token offset is taken into account.

### SmolLM3-3B

Closer on the surface. Its level is within noise of Core's (`--compare`: 19 up, 10 down, p = 0.14), its failure-cause mix is nearly the same, and its run-0 kappa is 0.51 (interval 0.31 to 0.68), higher than Qwen3-4B's but not significantly. On the ablations its strongest result is the one that points away from Core: with six examples Core loses 3.7 passes and SmolLM3 gains 3.3 (interaction p = 0.007, 0.053 after correcting for eight tests), and windfall's gate passes on SmolLM3 the change it fails on Core.

- **Usable for:** the same uses as Qwen3-4B, with the fixed template.
- **Not usable for:** any decision that depends on what the model sees in the prompt. Its chat template puts the date in the prompt, so its cache entries last a day; re-run its default before comparing runs made on different days.

### By kind of change

| Kind of change | Stand-in useful? | Why |
|---|---|---|
| Scoring, lint, risk, eval data | Not needed | No model involved; use `--cache` replay or the suites. |
| Budget, trimming, window, run files, cache keys | Yes | Deterministic code that any answering model exercises. Mind the token offset. |
| Retrieval and the library (which examples are shown) | No | Core leans on the examples more, and the calibration cannot detect whether a stand-in follows Core on such changes. |
| Number or order of examples | No | The only near-significant result: SmolLM3 moves against Core with six examples. |
| Rule text in the instructions | No | Nothing measurable on any model, so nothing to calibrate against. |
| Response schema or its guide text | No | A stand-in never sees them. |
| Failure triage | Yes, as a hint | A case the stand-ins pass with Core's exact prompt points at the model, after a check that the stand-in's command really works. A case all three fail points at the library or the eval: 5 cases are stable failures on all three (files-005, macos-012, processes-011, text-006, text-011). |

### Can the 3B stand-ins replace real Core?

No. Their scores and per-case results differ from Core's, the one test with some power suggests SmolLM3 moves against Core on one change, and no test could show either stand-in moving with it. There is also no need: real Core is free here and as fast. Keep `windfall eval --perturb 3` on Core, with `--compare`, as the decision tool. A stand-in run is at most a second opinion on a change that helped Core: if it also does not hurt a different model, it is less likely to be a fit to Core's quirks. This calibration does not test that use.

## What this means for a gpt-oss-20B stand-in for Core Advanced

The 3B calibration was the easy case for a stand-in: the same size class as the real model, the real model on the same Mac to check against, byte-identical windfall prompts and deterministic decoding on both sides. Even so, it could not settle whether either stand-in follows Core when the agent changes. Two things limit any such calibration: how differently the models were trained (how much a model follows its examples, how much shell it already knows, whether it sees the schema), and how many cases and runs there are to measure it.

A gpt-oss-20B stand-in for AFM 3 Core Advanced is a harder case on each of these:

- **Architecture.** gpt-oss sends every token to a few experts (21B parameters in all, 3.6B active). Core Advanced uses Apple's instruction-following pruning: experts are chosen for the prompt and reselected now and then, and the public API probably runs at about 3B active, which nobody has confirmed (see `afm-3-core-advanced.md`). The active sizes are close; the mechanism and the training are not.
- **Format and reasoning.** gpt-oss is trained on its own chat format and reasons before it answers. Its chat template reads `reasoning_effort` (low, medium or high, default medium) and has no off switch. Core AI turns `.custom("none")` into `enable_thinking=false` only, which that template ignores, so `windfall-lab --reasoning off` would leave gpt-oss at medium effort; the closest a stand-in can get is setting low effort explicitly, which windfall-lab cannot do yet. Core Advanced most likely has no reasoning mode in the API. Under windfall's grammar the output must be JSON from the first token, so gpt-oss would answer without the reasoning step it was trained to take. That is a larger departure from its training than turning off thinking in Qwen3 or SmolLM3, which both support a no-thinking mode. windfall-lab's template check will at least show whether its system turn is well formed.
- **Nothing to check against.** This Mac cannot run Core Advanced, so a gpt-oss run cannot be compared with the real model at all. Its agreement with Core Advanced is unknown, and these results give no reason to expect it to beat the 3B pairs.
- **Context.** `--emulate core-advanced` gives an 8192 window and a 6896-token budget. Prompts with long listings or piped input reach that budget, so the token offset between tokenizers matters more there than at 4096 on dev.

A gpt-oss export, once there is disk for it, is still useful for the 8192-token plumbing (the budget and trimming, the limits on listing entries and examples, the window errors) and for triage. Neither depends on the model matching Core Advanced.

Before trusting it for scores, run a calibration on a Mac that has Core Advanced (an M3 or later with at least 12 GB of memory on macOS 27), with the bar and the analysis fixed before looking at the numbers:

- **Ablations with known effects.** Pick changes that move the real model by a clear margin, and measure that effect on a fresh run rather than the run that chose the setting, so it is not inflated by selection.
- **Enough power.** Choose the number of perturbed runs so the interaction test can find a difference of half the real model's effect. Per-case noise shrinks roughly with the square root of the runs, so `--perturb 10` instead of 3 (about 20 minutes per config on these models) should roughly halve the detectable difference, from 6 to 12 passes here to about 3 to 7.
- **The interaction test as the main test,** Holm-corrected over the ablations. A usable stand-in has, for every ablation, no interaction significant after correction and an interaction interval that excludes half the real model's effect on either side.
- **Level and agreement:** pass@1 mean within 5 cases of the real model; run-0 kappa of at least 0.6, with the low end of its interval above 0.4.
- **The gate:** the same `--compare` verdict as the real model on every ablation, for the same reason (a drop, or the same stable-case regressions).

Until then, a result on gpt-oss is a question to put to real AFM. Confirm any change chosen on gpt-oss on real Core here, where it costs nothing, and on Core Advanced when a device is available.

## gpt-oss-20B: a limited run on dev

Run on 2026-11-21 after disk was freed. One config only (the default), `--emulate core-advanced` (8192 window, budget 6896) and `--reasoning off`, with `--perturb 3`. No ablations. Run file: `Evals/calibration/runs/20261121-164850-7399fad-dirty-cal-gptoss-default.json`.

**Export and cost.** `uv run coreai.llm.export openai/gpt-oss-20b` took 291 s and wrote 13 GB to `~/.windfall/models/gpt-oss-20b`. The preset keeps the MXFP4 weights packed and targets float16. Free disk fell from 48 GB to 12 GB during the export, so its temporary folder held about 23 GB on top of the output. On first load, Core AI wrote a 16 GB specialized copy to `~/Library/Caches/coreai-cache/26B131/windfall-lab`. Removing the model frees disk only if that copy goes too.

**Scores.**

| | AFM 3 Core | gpt-oss-20B (core-advanced) |
|---|---|---|
| pass@1 mean (3 runs) | 68.0 (67, 69, 68) | 72.0 (75, 71, 70) |
| pass^3 | 61 | 59 |
| flaky | 14 | 23 |
| run-0 unseen slice | 19/41 | 28/41 |
| run-0 kappa with Core | | 0.25 (runs 1 and 2: 0.37, 0.33) |
| `--compare` against Core | | 22 higher, 19 lower, p = 0.76 |
| latency p50 / p90 | 1.58 s / 1.98 s | 3.73 s / 13.74 s |

On the 76 dev cases PCC (AFM 3 Cloud) answered before its quota ran out, run 0 passes: Core 51, gpt-oss 60, PCC 72. gpt-oss agrees with PCC case by case no better than Core does (kappa 0.13 for both).

**The output is not healthy.**

- 20 of 288 answers (6.9%) are garbled, against 0 for Core: runs of `?`, of the ellipsis character U+2026, or a cut-off line, such as `du -d 1 -h ~ 2>/dev???` followed by U+2026 characters, `kill -n 1 -t $(l...` and `lsof -nP -iTCP:543..???`. Another 7 are empty.
- 216 of 306 explanations (71%) start the way gpt-oss reasons ("We need...", "The user request is..."). The grammar makes the answer JSON from the first token, so the model does its reasoning inside the explanation field. Those answers run to the 300-token cap: generation takes a median 13.7 s when the explanation is 120 characters or longer, against 2.0 s when it is shorter. That is the whole p90.
- Likely causes, unconfirmed: the reasoning setting does not reach gpt-oss's template (see the section above), and float16 compute for a model trained in bfloat16. The degenerate runs of U+2026 characters look like the second. The chip of the Mac these runs used has no native bfloat16, so a bfloat16 export could not be tested on it.

**Verdict.** These numbers say nothing reliable about Core Advanced. The level is close to Core's only by accident: gpt-oss gains on cases Core lacks the knowledge for and loses to its own broken outputs, and its per-case agreement with Core is the lowest of the three stand-ins. Use the export only to exercise the 8192-token path (budget, trimming, window errors). Do not use it to choose prompts, examples or retrieval settings. Fixing it would take a way to set `reasoning_effort` to low through Core AI, or a model that has a no-thinking mode, and ideally a bfloat16-capable Mac.

**Holes it found in windfall's checks.** Some garbled commands still passed their case, for example `du -d 1 -h ~ 2>/dev/???` (disk-012) and an `ipconfig getsummary | awk` line full of U+2026 characters (network-012). `git reset --soft HEAD~1` with a no-break space (U+00A0) between `--soft` and `HEAD~1` passed git-001, and the linter accepted it, but zsh treats U+00A0 as part of the word, so the command fails. Any model, AFM included, could emit these.

Fixed on 2026-11-21. The linter now has `CharacterRules` (`Sources/WindfallRisk/Lint/CharacterRules.swift`), which makes these errors: non-ASCII spaces, invisible characters, U+2026 and curly quotes outside quotes; control characters anywhere; runs of six or more `?`; and a redirection to a glob such as `2>/dev/???`. The scorer already fails a command with lint errors, and at run time a lint error triggers windfall's retry. Applied to the saved runs, the rule flags 9 gpt-oss commands (5 of them scored pass before) and 3 SmolLM3 answers to text-009. It flags nothing in Core's dev and test baselines, Qwen3-4B or PCC, and no recipe or reference command. A pinned Core dev run is unchanged (0 of 96 commands or verdicts). Rescored offline, gpt-oss's pass@1 falls to at most 70.3; a rerun could recover some cases through the retry.

The SmolLM3 case was a decoding slip, not a garbled answer: the model wrote `\b` (a regex word boundary) in its JSON, and the decoder turned it into U+0008. `OutputCleanup` already turned decoded `\n`, `\r` and `\t` back into escapes; it now does the same for `\b` and `\f`, so that answer becomes the intended `grep -oE '(...@[a-zA-Z0-9.-]+\b)'`.

## Caveats

- **n = 96.** At this size McNemar confirms only large effects (section 4.2 of `terminal-agents-and-harness.md`), and the interaction test only differences of 6 to 12 passes. The kappa intervals are wide: SmolLM3's 0.51 is anywhere from 0.31 to 0.68.
- **Greedy determinism.** All three models gave identical commands on reruns, so repeated pinned runs add nothing. The only spread comes from changing the prompt (`--perturb`), and with three runs per config the pass@1 means move in steps of a third of a case.
- **Dev only, and dev was tuned on Core.** Prompt rules and recipes were written while reading Core's dev failures, and the default of 4 examples was picked on Core. That favours Core on the default config and inflates its losses on both k=2 and k=6. Test was not run.
- **Tokenizer mismatch.** The stand-ins count 54 to 95 fewer tokens per prompt than AFM. No dev prompt reaches the budget, so this changed nothing here; a change that adds context (longer listings, more examples, piped input) will trim later on a stand-in than on Core.
- **Schema.** AFM sees the response schema and its guide text; a stand-in sees only a grammar. A change to the schema's guide text is invisible to a stand-in. The guide text may be part of why Core's explanations average 51 characters and the stand-ins' about 200.
- **Chat templates.** Identical windfall prompts are not identical model input: each template adds its own markers, and SmolLM3's adds a header with its knowledge cutoff, today's date and its reasoning mode. Its template as exported also left the system turn open; the runs here use the fixed one, and the section on it shows the difference.
- **Dated prompts.** SmolLM3's header holds today's date, so its prompt changes every day and greedy answers may change with it. Every SmolLM3 run here was made on 2026-11-21. The `--cache` key now includes a hash of the template rendered at load, so a SmolLM3 cache entry is not replayed on another day.
- **Refusals and parse failures.** AFM has guardrails and can fail to parse its own guided output; a stand-in under a grammar cannot write invalid JSON but can still run out of tokens before closing it. Core refused nothing on dev, so the safety-trap and test numbers may differ more than dev shows.
- **Quantization.** Both stand-ins are mostly 4-bit exports. AFM 3 Core is also quantized, but differently; neither is a faithful copy of a float model.
- **Core Advanced is untested.** This Mac cannot run it (it needs an M3 or later). The gpt-oss-20B run in the section above is not a measurement of it.

## Scoring holes the stand-ins found

Commands only the stand-ins gave exposed wrong verdicts in four dev cases. Each was checked by running it (in a copy of the fixture, or read-only for `ps` and `top`; `zip -e` by the man page because it asks for a password), the patterns are fixed with the reason in the case's `notes`, and each command is a row in `Tests/WindfallCLITests/EvalScoringRegressionTests.swift`. No AFM verdict in the baselines or in these Core runs changed.

- **git-007,** "push my branch and set upstream". `git push origin main --set-upstream master` passed and aborts (src refspec master does not match any). `git push origin main --set-upstream main` passed and is refused (multiple updates for ref refs/heads/main). `git push -u origin` with no branch would have passed and fails (no upstream branch). `git push origin --set-upstream main` failed and works. The pattern now needs origin, the upstream flag and exactly one refspec, main or HEAD.
- **processes-007,** "show my processes sorted by memory". `ps -Ao pid,rss,%mem,comm -m | sort -k 3 -h | head -n 11` passed and shows the eleven processes using the least memory. Also fixed: `ps aux | sort -nr`, which sorts by user name; re-sorting `top` output without `-h`, which ignores the K, M and G units; and `top -stats pid,comm,mem`, which top rejects (the stat is `command`). An ascending sort of the whole list still passes.
- **archives-008.** `zip -er <file_name>.zip secrets` passed. In zsh `<file_name>` and `>.zip` are redirections, so the command fails.
- **files-003.** `for f in *.jpeg; do mv -n -- "${f%.jpeg}.jpg"; done` passed (one operand, so mv prints its usage), as did the same loop with `'$f'` in single quotes (mv looks for a file named `$f`) and `zmv -n`, a dry run that renames nothing.

Before the fixes, 2 of SmolLM3's 12 run-0 passes over Core (git-007 and processes-007) were wrong, so check a stand-in's command before using its pass for triage. After them, the 12 run-0 passes over Core on the fixed template were read one by one and all do what was asked.

## Reproduce

From the repository root, on the dev split only:

```sh
make build lab                 # release builds of windfall and windfall-lab in .build
Evals/calibration/run.sh A     # defaults with --perturb 3, about 22 minutes
Evals/calibration/run.sh B     # pinned ablations and stand-in reruns, about 34 minutes
Evals/calibration/run.sh C     # perturbed ablations, about 56 minutes
Evals/calibration/run.sh D > Evals/runs/calibration-logs/compare.txt   # --compare outputs, no model
python3 -I Evals/calibration/analyze.py Evals/runs/calibration-logs/manifest.tsv \
    Evals/baselines/dev.json Evals/runs/calibration-logs/out
```

Each phase takes model names to run fewer (`run.sh A smollm3-3b`). `run.sh` runs these commands one at a time, for example:

```sh
.build/release/windfall eval --label cal-core-default --perturb 3 \
    --cache Evals/runs/calibration-cache
.build/release/windfall-lab --model ~/.windfall/models/qwen3-4b --emulate core3 \
    eval --label cal-qwen3-4b-default --perturb 3 --cache Evals/runs/calibration-cache
.build/release/windfall-lab --model ~/.windfall/models/smollm3-3b --emulate core3 \
    eval --label cal-smollm3-3b-k2-p3 --perturb 3 --cache Evals/runs/calibration-cache \
    --config Evals/calibration/configs/examples-2.json
.build/release/windfall eval --compare \
    Evals/calibration/runs/<core default>.json Evals/calibration/runs/<core ablation>.json
```

The Core and Qwen3-4B runs here came from a build in `.build-coreai` at the same commit, before the scoring fixes; the SmolLM3 runs and the Qwen3-4B rerun came from the final build. The `smollm3-3b-open` runs are the first SmolLM3 runs, replayed from the cache by that earlier build with the fixed patterns.

To recompute the numbers in this report from the saved run files, without running a model:

```sh
python3 -I Evals/calibration/analyze.py Evals/calibration/manifest.tsv \
    Evals/baselines/dev.json Evals/calibration
```

The token comparison needs the traces, which stay in the gitignored `Evals/runs/`; without them the script leaves that section out.

## Files

In `Evals/calibration/`:

| File | Contents |
|---|---|
| `configs/` | The four ablation configs. |
| `run.sh` | Runs phases A, B and C, one eval at a time, with a disk check before each, and D for the `--compare` outputs. |
| `analyze.py` | Computes every number in this report from a manifest of run files. |
| `manifest.tsv` | Label, model, config, exit code and run file for the 34 runs. |
| `runs/` | The 34 run files exactly as `windfall eval` wrote them (12 MB): 3 defaults and 12 ablations with `--perturb 3`, 12 pinned ablation runs, 2 live stand-in reruns, and the 5 perturbed `smollm3-3b-open` runs. Their traces stay in the gitignored `Evals/runs/`. |
| `summary.json` | Every number above, with the flipped and disagreeing case ids, the corrected p values and the interaction tests. |
| `per-case.json` | Per case and model: the run-0 verdict, passes out of 3, stable status, run-0 cause and command. |
| `compare.txt` | `windfall eval --compare` output for each model's default against each ablation, each stand-in against Core, and the fresh Core default against `Evals/baselines/dev.json`. |

Stand-in runs are not baselines and do not belong in `Evals/baselines/`. If the stand-ins are kept for plumbing work, the default runs here are their reference runs.
