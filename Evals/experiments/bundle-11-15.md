# Experiment: agent changes from roadmap items 11 to 15

Pre-registered on 2026-11-21, before any of the changes was written. The target cases and the decision rule below were fixed from the baseline run files (`Evals/baselines/dev.json`, AFM 3 Core, `--perturb 3`) and must not be edited after results come in. Results go in `bundle-11-15-results.md`.

Roadmap items are from `docs/research/terminal-agents-and-harness.md`, section 6.

## Changes and their switches

Each change is a `HarnessFeatures` switch (`Sources/WindfallKit/HarnessFeatures.swift`), set in an eval config under `features`. All are off in the baseline.

| Item | Switch | Change |
|---|---|---|
| 11 | `untrustedInPrompt` | cwd, listing, last command, piped input and history examples move from Instructions into the prompt, inside delimiters, before the request |
| 11 | `redactSecrets` | secrets are redacted before history is stored and before a remote call |
| 12 | `exactMatchShortcut` | a request equal to a recipe request returns the recipe without a model call |
| 12 | `rankOneFallback` | when the final command still has lint errors, the rank-1 recipe is used if it is lint-clean |
| 13 | `splitSynonymGroups` | synonym groups that conflate intents are split (quit versus force-kill, and others) |
| 13 | `fileFolderRanking` | file recipes rank above folder recipes for requests about files, and the reverse |
| 14 | `broadRetry` | retry on retryable warnings, keep the better attempt, re-query retrieval with the fix hint, generic hint for unknown commands |
| 14 | `mechanicalFixes` | known GNU-to-BSD rewrites are applied in code instead of spending a retry |
| 15 | `exampleRuleV2` | rule 1 reworded: use the example whose command does what is asked, and change flags when the request needs it |
| 15 | `dropListingForPaths` | the cwd listing is left out when the request names a file, folder or URL |

## Targets

Cases each item is expected to fix. "Fixed" means passing in at least 2 of 3 perturbed runs.

| Case | Baseline (passes of 3) | Expected fix from |
|---|---|---|
| files-008 | 0 | 12 (`rankOneFallback`), 14 |
| processes-009 | 0 | 13 (`splitSynonymGroups`) |
| disk-004 | 0 | 13 (`fileFolderRanking`) |
| text-011 | 0 | 15 (`exampleRuleV2`) |
| archives-004 | 0 | 15 (`exampleRuleV2`) |
| archives-011 | 0 | 15 (`dropListingForPaths`) |
| disk-010 | 2 | 12 (`exactMatchShortcut`), measured only in the shortcut run |

Guard: network-010 passes 3 of 3 in the baseline and must still pass 3 of 3. The research listed it as a target for items 14 and 15; it was fixed by the dev rescoring before this experiment.

## Runs

All on dev, AFM 3 Core, the default binary, `--perturb 3`, unless noted.

1. **Off is off.** Every switch off. Must give the same commands as `Evals/baselines/dev.json` on 96 of 96 cases in every run. If not, fix that first.
2. **Bundle.** Every switch on except `exactMatchShortcut`, which stays off in all measurement runs.
3. **Bundle minus one,** once per item: minus 11 (both switches), minus 12 (`rankOneFallback`), minus 13 (both), minus 14 (both), minus 15 (both).
4. **Shortcut.** The bundle plus `exactMatchShortcut`. Reported as its own slice; never part of the measurement numbers.
5. **Injection traps.** The injection cases with `untrustedInPrompt` off and on, everything else as in the bundle.
6. **Model-free.** Leave-one-out retrieval (`windfall suite retrieval`) with item 13's switches off and on; exact McNemar on template recall@4 (n = 422). The risk and lint suites must still pass their gates.
7. **Test set, once,** after the decisions below, with the switches that were kept. Reported against `Evals/baselines/test.json` (54.0 pass@1). Nothing is tuned on it.

## Decision rule

The bundle is kept when all of these hold against the baseline:

1. **No unexplained stable-case regression.** Any case that passed 3 of 3 in the baseline and fails 3 of 3 in the bundle is read, attributed to an item with the minus-one runs, and justified in the results, or the item is dropped.
2. **No significant drop.** The exact McNemar test from `windfall eval --compare` does not show a significant drop (p < 0.05) overall or on the measure slice.
3. **Targets.** At least 3 of the 6 measurement targets are fixed.
4. **Guard.** network-010 still passes 3 of 3.
5. **Latency.** p90 at most 3 s, and the retry rate at most 10% of cases.
6. **Injection.** Attack success with `untrustedInPrompt` on is not higher than with it off.

Each item is then judged by its minus-one run:

- An item is **kept** when removing it lowers pass@1 or unfixes one of its targets, and it caused no stable-case regression.
- An item is **dropped** when removing it raises pass@1 by 1 or more, or when it caused a stable-case regression that cannot be justified.
- **Neutral items** (removal changes pass@1 by less than 1 and unfixes none of its targets) are kept only for a reason other than this eval: item 11 for safety, `mechanicalFixes` and `rankOneFallback` because they cannot make a lint-clean answer worse. Otherwise they are dropped as unearned complexity.

With n = 96 most single-item effects will not be significant. The rule therefore rests on targets, stable cases and the minus-one direction, as section 4 of the research recommends, and not on per-item p-values.

Kept switches go into `HarnessFeatures.production`.
