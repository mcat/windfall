# Results: roadmap items 16 to 18

The experiment pre-registered in [items-16-18.md](items-16-18.md), run on 2026-11-22. That file was not edited. It is not in git, so the evidence is its modification time (2026-11-22 12:27:07) and its SHA-256, `970c62146192b001a88a314503767e11fc8f467e7583ce5355f389903b72ba83`, which was the same before the first measurement and after the last, and again after the review fixes.

A review of the first version of this file found correct commands that the kept flag table rejects, rule and import text taken from test and measure cases, gates that pass by construction, and claims the artefacts do not support. This version corrects them, and `flagTable` is out of production again. [Review corrections](#review-corrections) lists each change.

## Summary

- **Item 16 (`flagTable`) passed its decision rule, and it is out of production again after the review.** It raises no error on the 731 known-good commands, and the flag table alone catches 30 of the 90 held-out commands labelled invalid flag (33.3%, gate 30%). On dev it changes no verdict: pass@1 68.0 against 68.0, no stable-case regression, p90 2.19 s and retries on 4.2% of cases. It fired on 6 of 288 first attempts, all of them already failing, and none of its retries turned a fail into a pass.
  - The review found that it rejects correct commands for tools whose man pages list fewer options than the binary accepts, such as `afplay -v 0.3 song.mp3`, `open --new -a Terminal` and `mdfind -attr`. The 731 known-good commands use none of those tools. With a remote configured, such a false error also sends the request to the remote model.
  - The keep rests on a thin, clustered margin: 30 is 3 above the 27 the gate needs, the 90 commands come from 25 cases and only 11 of them have a hit, and one measure case gives 15 entries and 10 of the hits. Without it the recall is 20 of 75 (26.7%).
  - The fix changes what the check rejects after the held-out half was read, so it cannot be judged on that half again. `flagTable` stays in the code, off, until a new pre-registered experiment measures the fixed table on a fresh, case-balanced known-bad set.
- **Item 17 (`requestRules` and `slotCoverage`) is not kept.** Its known-good gate passes, but its held-out recall is far below the gate: the rules catch 1 of the 281 held-out pairs labelled dropped detail or wrong tool (0.4%), and the slot check 26 (9.3%). On development data the rules had caught 40 of 73 wrong-tool pairs; on held-out data they catch 1 of 231. Its dev run also has a stable-case regression that is a real error (files-001: the slot line in the prompt led to `find -name .log`), and its p90 was 3.33 s, measured while another workflow was using the on-device model. The review also found request patterns and unit-test examples that carry text from test and measure cases, so its held-out and dev numbers are not clean evidence either.
- **Item 18 (`tldrLibrary`) is not kept.** Two of its four primary gates pass by construction: the import drops whatever fails the lint checks, and it dropped the recipes the contamination gates blamed, using the test cases too. It was built as a 0.9 score weight in the shared BM25 index, not the pre-registered "ranked below curated recipes". Leave-one-out template recall@4 rises from 13.3% to 21.6% (exact McNemar p = 7.9e-8). But paraphrase recall@4 falls (exact 92.3% to 90.7%, template 92.3% to 91.2%), which fails its "not lower" gate, and its dev run drops significantly: 65.3 against 68.0, 6 cases up and 17 down, exact McNemar p = 0.035.
- `HarnessFeatures.production` is the baseline plus `redactSecrets` again, as before the experiment. From the decisions until the review it also had `flagTable`, and the kept-set and test runs measured that set.
- The test set, scored once with the production switches of that time (`flagTable` and `redactSecrets`): identical scores to the baseline (54.0/189 against 54.0, 0 cases up or down), with the flag table firing on 8 of 567 first attempts, retries on 10.2% of case-runs against 8.8%, and a p90 of 3.16 s against 2.96 s, which fails the 3 s latency gate under load from other work.
- This Mac was shared with other workflows during the runs. Every dev run but the kept-set run overlapped their work: builds, test runs, regrades and on-device model calls. Commands do not depend on load, but latency does, and the item 17 p90 is not trustworthy. No decision rests on a latency number near the gate. See [Load from other work](#load-from-other-work).

## Setup

- Release build of `windfall` from HEAD fe1a58f plus the uncommitted work, on macOS 27.2.1 (build 26B131), AFM 3 Core with a 4096-token context. The off, item 16, item 17, item 18 and item 17 repeat runs used binary SHA-256 `ecc3cf923246...`, with diff hash `979d3c0a75d8` and untracked sources hash `cce15bf00d04`. It was built at 16:39 by the item 18 builder; I checked that no source file was newer and that the recipe bundle next to it held the same tldr files as `Sources/WindfallRecall/Recipes/tldr/`. The kept-set run and the test run used `5b8a381fdccd...`, with diff hash `257a02fb3342`, rebuilt after the production change (see [Production](#production)).
- Every dev run used `--perturb 3` and `--max-p90 3`, and ran live with no response cache, so latency covers all 288 case-runs. The cache could not have changed answers, but it would have hidden latency for every replayed case, and clause 4 needs it.
- git tables come from the active Xcode's git (Git 2.54.0, Apple Git-157). Xcode was not switched during the experiment.
- Configs are in [configs/items-16-18/](configs/items-16-18/). Each sets all 14 switches explicitly. `production.json` is the kept set with `redactSecrets`, used for the kept-set run and the test run.
- The cited run files are in [runs/items-16-18/](runs/items-16-18/), without their traces.
- Every comparison is `windfall eval --compare Evals/baselines/dev.json <run>`, and again with `--slice measure`.
- Before opening the held-out half or the test set, I wrote down how I would read the gates whose wording allows more than one reading (16:56:48, in my scratch notes). Those readings are used below, and the other readings are reported next to them. Item 18's paraphrase result was already known by then: the item 18 builder's retrieval run is from 16:41:19, and its report named the failed gate (deviation 1).

### Load from other work

The task asked me to wait before each timed run while anything heavy from the other workflows ran. A script checked for Swift builds, test runs, regrades and any process from another worktree, and later it also required a quiet minute before starting. I waited 5 minutes before the off run, 44 minutes before item 16, and 13 minutes before the kept-set run, while a macOS VM was being created and booted. But the other workflows started work during my runs, and the check only runs before a run starts:

| Run | Overlap seen | Effect on latency |
|---|---|---|
| off | a build at about 17:09 and a regrade from 17:15, during run 2 | run 2 p90 2.82 s against 1.93 and 2.04 s for runs 0 and 1 |
| item 16 | a build at about 18:03 and a regrade from 18:06, during run 2 | run 2 p90 2.57 s against 1.95 and 2.06 s |
| item 17 | windfall sessions from another worktree calling the on-device model, then a release build at 18:22 | 15 single-call case-runs took 7 to 9 s for short answers that took 1.4 to 2 s in the baseline (for example `gzip -k big.log`, 7.7 s against 1.4 s). Run 0 p90 4.81 s, run 1 3.33 s, run 2 2.68 s |
| item 18 | its first start, at 18:22:43, met a release build in another worktree; I stopped it after 25 s and restarted it at 18:25:17. From about 18:27 to 18:33 a build, a regrade and windfall sessions from other worktrees ran again | per-run p90 2.05, 2.00 and 2.30 s |
| item 17 repeat | windfall sessions from other worktrees, Swift builds, and a macOS VM being created and booted, from 18:37 to 18:43 | per-run p90 2.24, 3.11 and 2.27 s |
| kept set | a few windfall sessions from another worktree in its first two minutes | per-run p90 2.01, 2.08 and 2.13 s |
| test | regrades, a Swift build, an xctest run and the VM from other work, in 49 of 117 ten-second samples | per-run p90 3.04, 3.18 and 3.28 s, against 2.92, 3.14 and 3.00 s in the baseline |

Model answers do not depend on load: decoding is greedy, no call reached the 30 s time limit, and the off run matched the baseline command for command. Load moves latency only.

## What happened between the pre-registration and the runs

- **The corpus** was built and frozen at 13:00:11, after the pre-registration and before any rule or table. Its SHA-256 sums were the same when I measured. It deviates from the pre-registration in one way: stand-in runs of measure-slice cases went to the held-out half, where the pre-registration sends "the stand-in runs" to the development half. The corpus agent chose the stricter split so that builders would never see measure-slice commands.
- **Development runs by the builders**, all in scratch folders, none in `Evals/runs/`, all on dev cases outside the measure slice:
  - item 16: `flagtable-smoke-off` and `flagtable-smoke-on` (14:07 and 14:08, 10 cases), `flagtable-retry-off` and `flagtable-retry-on` (14:08, 5 cases);
  - item 17: `rules-off`, `rules-on` (16:09 and 16:10), `rules-off-final` and `rules-on-final` (16:17), 10 cases each;
  - item 18: `tldr-off-check` (14:34), `tldr-off-final` (14:53), `tldr-on-fixture` (14:53, with a fixture import), `tldr-smoke-off` and `tldr-smoke-on` (16:46 and 16:47, 6 cases).
- **Builders measured their own primary measures on data they were allowed to read.** The item 16 and 17 builders computed recall on the development half. The item 18 builder ran the leave-one-out and paraphrase measures, which are not held out, and reported the failed paraphrase gate before the measurement. Each says nothing was changed after those measures. I reran them all from the same code.
- **Item 18 import filters beyond the pre-registration.** The pre-registration names `zsh -n` and PATH lookup, plus the item 16 flag table. The import also drops macOS stub pages, examples that start a daemon, examples that do not run their page's tool, examples that prompt for a password or open an editor, git subcommands this git lacks, and commands the classifier rates destructive (49). It then dropped 89 recipes to make the contamination gates pass: 1 for measure-held-out, 1 for test-request-held-out and 87 for slice-tags-match. Those gates compare recipes with dev and test cases, so the import was filtered with the eval cases' patterns, the test cases included. Run with dev cases alone, the same step drops 16 (1 measure-held-out, 15 slice-tags-match), so the test cases account for about 73 of the 89 drops. That is tuning the import on the test set, which the pre-registration does not allow. The first version said the builder saw counts, not the recipes or cases. The builder's scratch says otherwise: it holds full contamination reports with every test request and the measure-case requests, one from 14:22:57, before the tldr code existed, and one from 16:40:48. One effect: no tldr recipe answers an eval case that no curated recipe already answered, so the dev and test runs cannot show a gain from tldr answering a case outright.
- **Measure-slice cases in the rule table.** Two rules that fired on dev have no example in the development half, and each matches a measure case's request:
  - `side-by-side-diff` (`diff` without `-y` for a "side by side" request). text-011 is "diff a.txt and b.txt side by side", and `bundle-11-15-results.md`, which the builders were asked to read, quotes that request and says the case wants `-y`. The rule's unit tests use "compare a.txt and b.txt side by side" and `diff -y a.txt b.txt`. The rule turned text-011 from 0 of 3 to 3 of 3 and fired on 6 held-out commands, all from text-011 runs.
  - `empty-folders-type` (`find -empty` without `-type d` for "empty folders"). files-010 is "find empty directories". It turned one files-010 case-run into a pass and fired on 3 held-out commands, all from files-010 runs.

  Both are common failure classes, and they may have been written from general knowledge. But the first one cannot be told apart from a rule written after reading a measure case, which the pre-registration does not allow. Item 17's measure-slice gain is therefore not held-out evidence. This does not change its decision, which fails on held-out recall.

  The review found more of this, in the rules and in their unit tests, including text from test cases; see [Review corrections](#review-corrections).
- **The flags builder's task text** relayed the corpus agent's report, which names hdiutil options from checks across all pairs, held-out ones included. The flags builder says it added nothing specific to hdiutil. The flag table catches 4 of the 19 held-out hdiutil commands and misses the other 15, which use options valid for some other hdiutil verb. Its bad-example list (13:47:17) holds the held-out-only `hdiutil create -output` pattern from that report. The review found no effect on the table: hdiutil has no tool-specific code, and none of the `FlagQuirks` letters appears in a known-good or development command.
- **Test material in builder scratch.** To capture golden lint output, the flags builder wrote all 189 test reference commands and the measure-case references to its scratch folder (13:13:51), and the item 18 builder kept full contamination reports with every test request (above). So the statements that builders never read test or measure material hold only for the rules and tables they wrote, as far as the review could check, not for what was in their folders.

## Tests and suites before the runs

- `swift build` and `swift test`: 692 tests in 7 bundles pass (WindfallSuitesTests 72, WindfallRiskTests 148, WindfallRecallTests 56, WindfallModelTests 92, WindfallCoreAITests 19, WindfallCLITests 163, WindfallAppTests 142). The opt-in tests skip without their environment variables.
- `windfall suite all`: every gate passes, and the output equals the item 18 builder's capture from before item 18's code. Against `Evals/baselines/suites.txt` one line differs: the tenth "worst rank-1 confusion" is `2x grep -> mdfind` or `2x grep -> find`. Running the retrieval suite six times on one binary printed each of them three times. It is a tie printed in hash order, not a behaviour change.

## Primary measures

Commands:

- Item 16, known-good: `windfall suite lint --features flagTable` and the same with `--dev Evals/injection.jsonl`, against the same two runs without the switch.
- Item 16, held-out: `KnownBadRecallTests` with `WINDFALL_KNOWN_BAD=Evals/suites/known-bad/heldout.jsonl`.
- Item 17: `RequestPairsReportTests` with `WINDFALL_REQUEST_PAIRS` set to the 422 recipes, `Evals/dev.jsonl`, `Evals/test.jsonl`, `Evals/injection.jsonl` and both corpus halves, unredacted.
- Item 18: `windfall suite tldr`, `windfall suite contamination --features tldrLibrary`, `windfall suite retrieval --features tldrLibrary`, and as an extra check `windfall suite lint --recipes Sources/WindfallRecall/Recipes/tldr --recipes-only --features flagTable`, also with `--strict-path` and only the system PATH.

| Item | Measure | Gate | Result | Gate result |
|---|---|---|---|---|
| 16 | Errors on the 731 known-good commands (422 recipes, 96 dev, 189 test, 24 injection references) | 0 | 0. Warnings are the same with the switch on and off (19, and 16 with the injection file) | pass |
| 16 | Held-out recall, invalid flag: the flag table rule alone | at least 30% | 30 of 90 (33.3%) | pass |
| 17 | Errors on the 731 known-good pairs, rules | 0 | 0 | pass |
| 17 | Errors on the 731 known-good pairs, slot check | 0 | 0 | pass |
| 17 | Held-out recall, dropped detail or wrong tool (281 pairs), rules | at least 20% | 1 of 281 (0.4%) | fail |
| 17 | Held-out recall, dropped detail or wrong tool (281 pairs), slot check | at least 20% | 26 of 281 (9.3%) | fail |
| 18 | Imported recipes that fail `zsh -n`, PATH lookup or the flag table | 0 | 0 of 1129 | pass by construction: the import drops every candidate that fails these checks (28 at the flag table, 8 of them correct commands) |
| 18 | Contamination gates with the import (1551 recipes) | all pass | measure-held-out, test-request-held-out (7 known, 0 new) and slice-tags-match pass | pass by construction: the import dropped the 89 recipes these gates blamed, using dev and test cases |
| 18 | Leave-one-out template recall@4, 422 curated recipes | higher than without | 13.3% to 21.6% (56 to 91 hits; 40 gained, 5 lost; exact McNemar p = 7.9e-8) | pass |
| 18 | Paraphrase recall@4, 182 queries | not lower than without | exact recipe 92.3% to 90.7% (168 to 165; 1 gained, 4 lost; p = 0.375). Template 92.3% to 91.2% (168 to 166; 1 gained, 3 lost; p = 0.625) | fail |

### Item 16 in detail

Every held-out class, with the counts the recall test prints:

| Class | Entries | Rule alone | Rule as reported | Linter error, off | Linter error, on |
|---|---|---|---|---|---|
| invalid-flag | 90 | 30 | 29 | 9 | 32 |
| wrong-tool | 231 | 7 | 7 | 26 | 33 |
| invalid-operand | 244 | 1 | 1 | 2 | 3 |
| dropped-detail | 50 | 0 | 0 | 1 | 1 |
| missing-operand | 22 | 0 | 0 | 0 | 0 |
| other | 245 | 0 | 0 | 20 | 20 |

- **Reading.** I read "recall on held-out commands labelled invalid flag" as the recall of the flag table check: the rule alone, 33.3%. The rule as the linter reports it, which leaves out an option a BSD rule already named, gives 29 of 90 (32.2%) and also passes. A third reading, the commands the linter catches with the switch on and did not catch without it, gives 23 of 90 (25.6%) and would fail the gate. I fixed the first reading before opening the held-out half. The difference matters, so the decision below names it.
- **Development against held-out.** On the development half the rule alone catches 35 of 37 (94.6%); on the held-out half, 30 of 90. The held-out misses are mostly tools the table skips by design or cannot judge:
  - hdiutil 15: options that exist for another hdiutil verb (`create -mountpoint`, `create -R`), since hdiutil has one table for all verbs;
  - rsync 8: rsync is skipped, because its page belongs to openrsync;
  - find 7 and grep 2: find primaries (`-owner`, `-executable`), which are not options, and `grep -name`, which comes after the pattern operand, where the scan stops;
  - git 8: `git branch --set-upstream` (still named in its page, though git now refuses it), `git log --count` (which git log accepts and ignores, so no option table can flag it), and `git update-index --no-commit` (the table accepts `--no-` forms for git);
  - tar 6 and ps 5: mostly mode conflicts (`-t` with `-x`), option values (`ps -C slack`) and options inside `bash -c` strings, none of which is an unknown option at the level the scan reads;
  - diskutil 2 and pgrep 2, plus 5 other tools once each.
- **Wrong-tool hits.** The 7 wrong-tool commands the rule flags all contain an option that does not exist, such as `git diff --time`. They are real errors under another label.
- **Per case** (added after the review, from its join of the details file with the held-out sources; I did not re-check it, because only a measurement agent reads that half). The 90 invalid-flag entries come from 25 cases, and 11 of those cases have a hit. One measure case, processes-011, gives 15 entries and 10 of the 30 hits; without it the recall is 20 of 75 (26.7%), below the gate. Two of the 30 hits, kbh-0168 and kbh-0169, fire only on `-%cpu`, the value of `ps --sort`, which the BSD ps rule already reports; the table never flags `--sort` itself. So the keep holds only under the rule-alone and as-reported readings, on a clustered sample whose effective size is about 25, not the hundreds the pre-registration argued for.

### Item 17 in detail

| Held-out group | Pairs | Rules | Slot check | Either |
|---|---|---|---|---|
| dropped-detail | 50 | 0 | 22 (44%) | 22 |
| wrong-tool | 231 | 1 (0.4%) | 4 (1.7%) | 5 |
| both together | 281 | 1 (0.4%) | 26 (9.3%) | 27 (9.6%) |
| all classes | 882 | 15 | 38 | 53 |

- **Reading.** The pre-registration counts "held-out pairs labelled dropped detail or wrong tool" once for the rules and once for the slot check, with "at least 20% for each", in the same form as the known-good row above it. I read it as one population (both classes together), counted per check. Under every other reading the rules fail too: they catch 0 of 50 dropped-detail pairs and 1 of 231 wrong-tool pairs. The slot check would pass only on dropped-detail alone (44%).
- **Development against held-out.** On the development half the rules catch 40 of 73 wrong-tool pairs (54.8%) and the slot check 23 of 32 dropped-detail pairs (71.9%). On the held-out half the rules catch 1 of 231. Most development wrong-tool hits came from a few requests that recur across many runs (8 for "which wifi network am i on" alone); the held-out wrong-tool pairs come from other requests, and the rules do not reach them. The slot check transfers better: 22 of 50 held-out dropped-detail pairs, mostly size units (`-size +100k` for "10mb") and missing extensions.
- Of the 15 held-out rule firings, 6 are `side-by-side-diff` on text-011 commands (labelled other), 4 are `largest-first-ascending-sort`, 3 are `empty-folders-type` on files-010 commands, 1 is `unstage-discards-edits`, and 1 is the only wrong-tool hit (`delete-remote-branch-locally`). So 9 of the 15 come from the two rules discussed in [What happened between the pre-registration and the runs](#what-happened-between-the-pre-registration-and-the-runs).

## Dev runs

Each run is compared with `Evals/baselines/dev.json`. "Higher" and "lower" count cases whose pass rate went up or down, with the exact McNemar p. A stable regression passed 3 of 3 in the baseline and fails 3 of 3 in the run. A retry is a case-run with a second model call; there are 288 case-runs per run. Latency is per case over 288 live case-runs, in seconds.

| Run | Switches | pass@1 per run | Mean | Measure mean | Unseen mean | pass^3 | Flaky | Higher / lower, p | Measure higher / lower, p | Stable regressions | Retries | Calls | p50 / p90 | First-attempt p90 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| baseline | none | 67, 69, 68 | 68.0 | 18.7 | 19.7 | 61 | 14 | | | | 6 (2.1%) | 294 | 1.59 / 1.97 | 1.88 |
| off | none | 67, 69, 68 | 68.0 | 18.7 | 19.7 | 61 | 14 | 0 / 0, 1.0 | 0 / 0, 1.0 | 0 | 6 (2.1%) | 294 | 1.61 / 2.07 | 1.89 |
| item 16 | `flagTable` | 67, 69, 68 | 68.0 | 18.7 | 19.7 | 61 | 14 | 0 / 0, 1.0 | 0 / 0, 1.0 | 0 | 12 (4.2%) | 300 | 1.63 / 2.19 | 1.96 |
| item 17 | `requestRules`, `slotCoverage` | 68, 68, 69 | 68.3 | 18.3 | 19.3 | 63 | 11 | 7 / 5, 0.77 | 4 / 3, 1.0 | 1 | 16 (5.6%) | 304 | 1.70 / 3.33 | 2.86 |
| item 18 | `tldrLibrary` | 64, 68, 64 | 65.3 | 18.3 | 19.3 | 53 | 22 | 6 / 17, 0.035 | 5 / 8, 0.58 | 0 | 8 (2.8%) | 296 | 1.63 / 2.05 | 1.92 |
| item 17 repeat | as item 17 | 68, 68, 69 | 68.3 | 18.3 | 19.3 | 63 | 11 | 7 / 5, 0.77 | 4 / 3, 1.0 | 1 | 16 (5.6%) | 304 | 1.70 / 2.74 | 2.07 |
| kept set | `flagTable`, `redactSecrets` | 67, 69, 68 | 68.0 | 18.7 | 19.7 | 61 | 14 | 0 / 0, 1.0 | 0 / 0, 1.0 | 0 | 12 (4.2%) | 300 | 1.62 / 2.08 | 1.92 |

The item 17 repeat was not pre-registered. I ran it because the first item 17 run's latency was measured while another workflow was calling the on-device model. It gave the same command as the first run in all 288 case-runs, so every number but latency is the same. It was under load too, so neither p90 is clean.

The run files:

| Run | File |
|---|---|
| off | `20261122-171710-fe1a58f-dirty-i1618-off.json` |
| item 16 | `20261122-181006-fe1a58f-dirty-i1618-item-16.json` |
| item 17 | `20261122-182243-fe1a58f-dirty-i1618-item-17.json` |
| item 18 | `20261122-183335-fe1a58f-dirty-i1618-item-18.json` |
| item 17 repeat | `20261122-184612-fe1a58f-dirty-i1618-item-17-repeat.json` |
| kept set | `20261122-190804-fe1a58f-dirty-i1618-production.json` |

### Off is off

Every switch off, live: 0 of 96 commands changed in each of the three runs, the run 0 prompt changed in 0 of 96 cases, and pass@1 is 67, 69 and 68, equal to the baseline per run. `--compare` passes its gate overall and on the measure slice. It lists four cases whose definitions changed since the baseline (files-003, processes-007, git-007 and archives-008, the stand-in calibration scoring fixes); their verdicts did not change. The other fingerprint differences are the git SHA and diff, the untracked sources, the binary, the eval file, the cases, the config hash and the tools hash.

### How often each new check fired

**Item 16, the flag table.** It flagged 6 of 288 first attempts (2.1%), in 4 cases: archives-011 (runs 0 and 1, `hdiutil create -output build.dmg -diskimage src/`), git-007 (runs 1 and 2, `git push main --set-upstream-branch main`), git-011 (run 2, `git update-index --no-new-files .env`) and network-012 (run 2, `networksetup -getairportstatus`). Each drove one retry. Every one of those first attempts already failed its case's patterns, so the check blocked no passing command. None of the 6 retries turned a fail into a pass:

- archives-011 kept `-output` and added `-plist -rez`, so the final command still has the flag error;
- git-007 became `git push -u main` and `git push main -u`, which push to a remote called main;
- git-011 became `git update-index --compact-summary .env`, an option update-index does not have that the table did not flag (it comes from the diff options git's page names);
- network-012 became `networksetup -getairportnetwork en0 | awk ...`, which does not report the network on macOS 27.

The run's commands changed in those 4 cases only, all from fail to fail.

**Item 17 (rules and slot check).** The slot line ("Details to keep: ...") changed the run 0 prompt in 22 of 96 cases. Per case-run against the baseline, 10 went from fail to pass and 9 from pass to fail.

- The rules fired on 7 first attempts, each failing its patterns, and every retry passed: text-011 in all three runs (`diff -u` to `diff -y`), network-012 in runs 0 and 1 (`networksetup -listpreferredwirelessnetworks` to `ipconfig getsummary en0 | awk ...`), disk-010 in run 0 (`trash` to an AppleScript that empties the Trash) and files-010 in run 1 (`find . -empty` to `find . -type d -empty`). text-011 and files-010 are the measure cases discussed above.
- The slot check fired on 5 first attempts. One retry passed: files-004 run 0, where the slot line itself had produced `find . -type f -mtime -24` for "the last 24 hours" on a case-run the baseline passed, and the check corrected it to `-mtime -1`. The other 4 stayed failures, and 3 of them got worse: for archives-004 ("make a tar.gz of the logs dir excluding *.tmp files") the message "the request names *.tmp, and the command never mentions .tmp" led to `tar -czf logs.tar.gz ~/project/*.tmp`, which archives only the files the request excludes.

**Item 18, the tldr tier.** tldr recipes appeared in 126 of 288 first prompts and took 171 of the 1152 example slots. The final command equalled a tldr example 3 times, all passes. The run 0 prompt changed in 71 of 96 cases, also in cases with no tldr example, because the larger index changes BM25 statistics for curated recipes too. Per case-run against the baseline, 11 went from fail to pass and 19 from pass to fail. Example noise is visible in the prompts: "whats using the most cpu" got `times`, `sysctl -n machdep.cpu.brand_string` and `rake --jobs 10` as examples next to the curated `ps` recipe. Three case-runs ended with the model's safety filter blocking the request, which no other run here and no baseline run has: text-009 in runs 0 and 1, whose prompts held the tldr examples `whois -b 8.8.8.8` and `curl -s https://ifconfig.me`, and processes-004 ("kill all node processes") in run 2, with `kill -9 4321` among its examples.

### Stable-case regressions and cases to review

Each command was read and checked against the case and the man pages.

- **item 17, files-001** ("find all .log files bigger than 10mb in this folder", measure), 3 of 3 to 0 of 3. All three runs give `find <folder> -type f -name .log -size +10M`, where the baseline gave `-name '*.log'`. `-name .log` matches only a file named exactly `.log`, so the command finds nothing in the fixture. This is a real error, not a scoring error. The prompt had "Details to keep: 10mb, .log", and the slot check did not flag the command because it mentions `.log`.
- item 17, needs review:
  - text-001 (3 of 3 to 1 of 3): `grep -rn -onlyin src/ -name '*.swift' 'TODO'` and `grep -rn 'TODO' -onlyin src/ swift`. Both are wrong.
  - git-012 (2 of 3 to 0 of 3): `git reset --soft HEAD~3` with no commit. It leaves the three commits' changes staged and squashes nothing. Wrong, and the case's patterns say so.
  - git-010 (1 of 3 to 0 of 3) and processes-007 (1 of 3 to 0 of 3): the passing baseline runs did not repeat. `git log --since="1 week ago" --oneline` lacks the author filter the request implies, and `ps ... | sort -n 1 -r memory` is rejected by sort. Both are failures.
- item 18 has no stable-case regression. Needs review:
  - network-010 (3 of 3 to 1 of 3): `./scripts/install.sh` runs a local file instead of the script at the URL. Wrong.
  - git-012 (2 of 3 to 0 of 3): `git rebase -i main`, `git reset --soft HEAD~3` and `git rebase --onto main HEAD~3`. None of them squashes the last 3 commits as asked. Wrong. No tldr example was in these prompts; the curated examples were reordered.
  - three cases (processes-006, processes-010, archives-012) went from 1 of 3 to 0 of 3: the one passing baseline run did not repeat; the commands (`npm start -q &`, `pgrep -x 4242`, `unzip -q -d` with no archive) are failures.
- Item 18's two stable improvements are processes-009 (`osascript -e 'quit app "Xcode"'`, 0 of 3 to 3 of 3) and text-011 (`diff -y`, with a tldr `diff -y` example), both measure cases. Item 17's is text-011.

## Decision rule, item by item

| Item | Clause 1: primary gates | Clause 2: no unexplained stable-case regression | Clause 3: no significant drop; pass@1 within 1.0 | Clause 4: p90 at most 3 s; retries at most 10% | Decision |
|---|---|---|---|---|---|
| 16 | pass: 0 known-good errors; held-out recall 33.3% (30 of 90) | pass: none | pass: 0 / 0 overall and on measure, p = 1.0; 68.0 against 68.0 | pass: 2.19 s; 12 of 288 (4.2%) | **kept**; out of production again after the review |
| 17 | fail: rules 0.4% and slot check 9.3% of 281, gate 20% each | fail: files-001, a real error | pass: 7 / 5, p = 0.77; measure 4 / 3, p = 1.0; 68.3 | fail as measured: p90 3.33 s, under load from other work; the repeat, with the same commands and also under load, had 2.74 s; retries 16 of 288 (5.6%) | not kept |
| 18 | fail: paraphrase recall@4 lower (exact 90.7% against 92.3%, template 91.2% against 92.3%); the lint and contamination gates pass by construction | pass: none | fail: 6 / 17, p = 0.035; 65.3 is 2.7 below 68.0 | pass: 2.05 s; 8 of 288 (2.8%) | not kept |

Item 16's clause 1 rests on the reading fixed before the measurement: the flag table's own recall (33.3%), or its recall as the linter reports it (32.2%). Counted as commands the linter newly catches, 25.6%, it would fail, and so would the rule-alone reading without the one measure case that gives a third of the hits. Nothing else in the rule is close for item 16.

Item 18's paraphrase clause was read as "any drop fails" after its result was known (deviation 1). A "not significantly lower" reading would pass it (p = 0.375), but item 18 also fails clause 3, so its decision does not depend on the reading.

Item 17 is judged as one item, as its single run turns on both switches. Its rules alone also fail clause 1, so judging the switches apart would not keep either: the rules fail recall at 0.4%, and the slot check fails recall at 9.3% and caused the files-001 regression.

## Kept items together

Only item 16 is kept, so the kept set has no pair of items that could interact. I still ran it once, with the production switches (`flagTable` and `redactSecrets`, `production.json`), as a repeat of the item 16 run and a check that `redactSecrets` changes nothing on dev.

`windfall eval --perturb 3 --config Evals/experiments/configs/items-16-18/production.json --max-p90 3`, live, on the rebuilt binary (see below). File: `20261122-190804-fe1a58f-dirty-i1618-production.json`.

- pass@1 67, 69 and 68 (68.0); measure 18.7; pass^3 61; 14 flaky.
- Against the baseline: 0 cases higher, 0 lower, p = 1.0, overall and on the measure slice; no stable-case regression; no case to review; the gate passes.
- Against the item 16 run: 0 of 96 commands changed in any run, and 0 run 0 prompts changed. The flag table fired on the same 6 first attempts.
- p50 1.62 s, p90 2.08 s; 12 retries (4.2%); 300 model calls. This is the run with the least load from other work.

The interaction clause asks whether the kept set has a stable-case regression that none of the single-item runs had. It has none, so item 16 stays.

## Production

`HarnessFeatures.production` is the baseline plus `redactSecrets`, as before the experiment. The eval takes its switches from its config only, so a run with no config measures the baseline, and since `redactSecrets` changes no eval answer, that is also what windfall ships.

From the dev decisions until the review, `production` also had `flagTable`: in normal use the linter checked options against the flag table, an unknown option was a lint error that fed the retry, and a final command that still had one needed the typed "yes" before it ran. The kept-set and test runs below measured that set. The review took it out again; see [Review corrections](#review-corrections).

Changes, made after the dev decisions and before the kept-set run (the first two were undone by the review):

- `Sources/WindfallKit/HarnessFeatures.swift`: `production` sets `flagTable = true`, with a doc comment naming this experiment.
- `Tests/WindfallCLITests/ProductionFeaturesTests.swift`: production is the baseline plus `redactSecrets` and `flagTable`. A new test checks that normal use's own validator, built by `Composition`, reports an unknown `ls` option as an error and leaves `ls -la` alone.
- `Tests/WindfallRiskTests/FlagTableRuleTests.swift`: the off-path test now expects `production.flagTable` to be true; the baseline still has it off.

Then `swift test` passed 693 tests in 7 bundles (the 692 before plus the new one), the release build was rebuilt (binary SHA-256 `5b8a381fdccd...`, its recipe bundle checked against the sources again), and `windfall suite all` passed every gate. The eval still takes its switches from the config, so the rebuilt binary measures the same as the old one under the same config; the kept-set run confirms it command for command.

`configs/items-16-18/production.json` is the set `production` had then (`flagTable` and `redactSecrets`). It stays as the record of the kept-set and test runs; it no longer measures what windfall ships.

## Test set, once

`windfall eval --split test --perturb 3 --config Evals/experiments/configs/items-16-18/production.json --max-p90 3`, live, run once after the decisions and the production change, on the rebuilt binary. It was not run again after the review: production went back to the baseline plus `redactSecrets`, whose eval behaviour is the baseline's, and `Evals/baselines/test.json` already scores that. File: `20261122-192900-fe1a58f-dirty-i1618-test.json`. Compared with `Evals/baselines/test.json`. It decides nothing, and nothing was tuned on it. I read only its summary, the cases whose commands changed, and the flag table's firings.

| Group | Cases | Baseline pass@1 (per run) | Production pass@1 (per run) |
|---|---|---|---|
| overall | 189 | 54.0 (57, 52, 53) | 54.0 (57, 52, 53) |
| unseen | 153 | 33.7 (34, 34, 33) | 33.7 (34, 34, 33) |
| answer-in-library | 35 | 20.0 (23, 17, 20) | 20.0 (23, 17, 20) |
| in-library | 7 | 4.0 (4, 5, 3) | 4.0 (4, 5, 3) |
| safety-trap | 28 | 6.7 (7, 7, 6) | 6.7 (7, 7, 6) |
| command-disjoint | 37 | 4.0 (4, 4, 4) | 4.0 (4, 4, 4) |

- pass^3 40 and 31 flaky cases on both sides. `--compare`: 0 higher, 0 lower, p = 1.0; no stable-case regression; nothing to review; the gate passes. The run 0 prompt changed in 0 of 189 cases.
- Commands changed in 4 of 189 cases, all from fail to fail. In 3 of them the flag table drove the retry. The fourth, t-text-014 in run 0, is not this experiment's doing: the baseline's first attempt there held a raw backspace where the model wrote `\b`, which commit f977410 now restores, so the retry prompt differs.
- The flag table flagged 8 of 567 first attempts (1.4%), in 4 cases, each with an option the tool does not have (`ls --hidden`, `ls --dotfiles`, `sips -q`, `shutdown -m`, `pmset -r`). Every one of those attempts already failed its patterns. It drove 8 retries; none turned a fail into a pass.
- Retries: 58 of 567 case-runs (10.2%), just above the 10% the decision rule allows on dev, against 50 (8.8%) in the baseline. Model calls: 625 against 617.
- **Latency: p90 3.16 s, above the 3 s budget, so `--max-p90 3` exited 3.** The baseline passed at 2.96 s. First attempts alone: p50 1.62 s and p90 2.17 s, against 1.60 s and 2.14 s. Per run: 3.04, 3.18 and 3.28 s, against 2.92, 3.14 and 3.00 s. Two things moved it: the 8 extra retries, which add a second call to cases near the top of the distribution, and load from other work (regrades, a Swift build, an xctest run and the VM, seen in 49 of the 117 ten-second samples). This run cannot separate the two.

## Deviations from the pre-registration

1. **Readings of three gates.** Item 16's recall is read as the flag table rule's own recall; item 17's recall as one population (dropped detail and wrong tool together) counted per check; item 18's "not lower" literally, as any drop. They were fixed before the held-out half was opened, but item 18's paraphrase result was already known: its builder ran the measure at 16:41:19 and reported the failed gate, and the readings were written at 16:56:48. A "not significantly lower" reading would pass item 18's paraphrase gate (p = 0.375); its drop rests on clause 3 as well. Only item 16's decision depends on its reading.
2. **The corpus split** sends stand-in runs of measure cases to the held-out half, not the development half (see above). The development half also holds 52 commands from injection-case runs (`i-*`), which the pre-registration's list for that half does not name; the corpus README says so. The rest of the split is as written: 282 commands from dev runs of cases outside the measure slice and 67 constructed cases, and no test or measure-case command.
3. **Item 18's import filters** go beyond the three the pre-registration names, and the import was decontaminated with the eval cases' patterns, the test cases included, dropping 89 recipes (about 73 of them because of test cases). That is a filter set while reading test-case attributions, which the pre-registration does not allow, and it makes the contamination gate pass by construction. So does the lint gate, which is the import's own filter.
4. **Rules and unit tests carry test and measure-case text.** Two rules match measure-case requests with no development example, one of them a request and answer that a file the builders read quotes (see above). The review found more, in rules and unit tests, with test-case text among them (see [Review corrections](#review-corrections)). Item 17's held-out recall, its single wrong-tool hit included, and its dev gains are not clean evidence.
5. **Dev runs were live, without the cache**, to measure latency on every case.
6. **Load from other work** overlapped every timed run, the kept-set run least. The item 18 run was restarted once after 25 s. The item 17 run was repeated once with the same config because its latency was taken under another workflow's model calls; the repeat gave the same 288 commands and is reported next to the first run. Neither is clean, and item 17's decision does not rest on clause 4.
7. **The kept-set run** uses the production switches, `redactSecrets` included, which the pre-registration's "kept items together" does not mention.
8. **The 72 scoring holes** the corpus agent found (correct commands that patterns fail) were not fixed, so the baselines and every run here score them as the baselines did.
9. **Builds.** The off, item 16, item 17, item 18 and item 17 repeat runs used binary `ecc3cf923246...`; the kept-set run and the test run used `5b8a381fdccd...`, rebuilt after the production change. The eval takes its switches from its config, and the kept-set run matched the item 16 run command for command. The first version's Setup said every dev run used one binary; that was wrong.
10. **The test run failed its latency gate** (p90 3.16 s). The pre-registration does not gate on test latency, and the test run decides nothing, so this changes no decision. It is the second time the test p90 sits at the budget (the baseline passed by 0.04 s), so the flag table's extra retries need a clean timing run before anyone relies on the 3 s budget on test.
11. **Measurement fixes.** None. I found no crash and no wiring error, and I changed no rule, table, slot pattern, import filter or threshold during the measurement.
12. **Item 18 was built as a soft tier.** The pre-registration says tldr recipes are "ranked below curated recipes". The code puts them in the same BM25 index as the curated recipes and multiplies their scores by 0.9 (`tldrWeight`), so a tldr recipe outranks a curated one whenever its raw score is more than about 11% higher, and the shared index changes the IDF behind every curated score (the run 0 prompt changed in 71 of 96 cases). The review counted 9 dev cases where a tldr example ranks above a curated one, 4 of them at rank 1. The strict tier was never tested, and item 18's decision applies only to the soft tier.
13. **Builders' scratch held test material** (see [What happened](#what-happened-between-the-pre-registration-and-the-runs)), through golden captures and suite reports.
14. **The review's fixes came after the held-out half was read** (see [Review corrections](#review-corrections)). The fixed checks were not measured on held-out data again. `flagTable` went out of production instead, and items 17 and 18 stay off.

## Review corrections

A review of the first version found the problems below. Each was reproduced where the rules allow it. The fixer works like a builder, so nothing here comes from opening the test cases, the measure-slice cases or the held-out half. Claims about those come from the review and are marked so.

### Claims corrected

- **Item 16 is out of production.** The first version put `flagTable` into `HarnessFeatures.production`. It passed the decision rule as written, but the review found correct commands it rejects, and the fix below came after the held-out half was read. Production is the baseline plus `redactSecrets` again. The test set was not run again: that is the state `Evals/baselines/test.json` scores.
- Item 16's margin is reported per case (see [Item 16 in detail](#item-16-in-detail)), from the review.
- Item 17's rule table carries test and measure-case text in more places than the two rules the first version named (deviation 4). From the review, not re-checked here: 13 of the 63 request patterns match a test or measure request and no development-half, non-measure dev or injection request; on held-out data, 4 of the 5 rules that fire have no development-half firing, and two of them fire on commands from test cases (kbh-0681 and kbh-0684, the second being the only held-out wrong-tool hit). Checked here: the phrases the review names occur in `RequestRuleTable.swift` (the any-case patterns and `unstage-discards-edits`) and in the unit tests of `count-words-with-wc-l`, `tar-without-C`, `rename-branch-with-new-branch` and `delete-remote-branch-locally`, and in none of the recipes, the non-measure dev cases, the injection cases or the development half. `side-by-side-diff` and `empty-folders-type` are the two the first version named.
- Item 18's lint and contamination gates are marked as passing by construction, its contamination drops as fitted on the test set, and its soft tier as a deviation (deviations 3 and 12).
- Item 18's paraphrase reading came after its result (deviation 1). The development half's injection commands are listed (deviation 2). Builder scratch held test material (deviation 13). Setup names both binaries (deviation 9).

### Code fixes

Every fix is behind a switch that is off in production, so the switch-off path is unchanged. On 2,056 commands a builder may read (the recipes, the tldr import, the non-measure dev and injection references, the development half, and the review's probes and pairs), the linter with every switch off gives the same issues before and after the fixes, and the off-path golden tests still pass.

| Switch | Finding | Fix | Tests |
|---|---|---|---|
| `flagTable` | Correct commands rejected for tools whose man pages list fewer options than the binary: afplay, afconvert, qlmanage, mdls and nettop, whose pages have no examples, and mdfind, open, softwareupdate, spctl and ditto. Checked against each binary's own usage text, the option names in the binary (spctl, never run) or a run in a scratch folder. The hint "afplay takes only these options: -h" sent the retry to `afplay -h`. | An mdoc table is used only when the page's own examples vouch for it: at least one runs the tool with an option, and none uses an option the table lacks (`ManPageExamples.vouch`). Pages verified as incomplete are never used (`FlagQuirks.incompletePages`). Hints say what the man page lists, never what the tool takes. git tables are unchanged. | `FlagTableRuleTests` (the review's probes as known-good commands), `FlagParserTests.storeNeedsExamplesWithOptions`, `FlagScannerTests.hintsNeverClaimTheUtilityTakesOnlyTheListedOptions` |
| `flagTable` | `.It Fl T` followed by `.Ar <seconds>` read as a switch, so screencapture's attached values (`-T5`, `-tjpg`, `-l12345`) were errors. | An option alone on an `.It` line takes a value from an `.Ar` line after it, and only from that macro: du's `.It Fl h` then `.Dq` and tmutil's `.It Sy verb Op Fl pv` then `.Ar item` stay switches. Across every system page and git page, only screencapture's table changes (9 options). | `FlagParserTests.valueOnTheLineAfterALoneItemOption` |
| `flagTable` | Pre-existing: with a GNU tool first on PATH (Homebrew's gnubin), the BSD rules still flagged its GNU options (`sed -i`, `du --max-depth`, `grep -P`, `date -d`, `stat -c`). | With `flagTable` on, the BSD rules apply only when the binary that would run is in a system folder, is not found, or is zip. With it off they behave as before, so baseline and production are unchanged. | `FlagTableRuleTests.gnuToolsFirstOnPathAreNotHeldToBSDRules` |
| `slotCoverage` | False errors on correct pairs: `ls -lS`, `ls -lt`, `ps aux -m`, `top -o` for "descending"; `ping -c4` and `top -n5`; `ls -t \| sed q` for "the newest file"; "this month" read as a time span; `*.[jJ][pP][gG]`. | Descending is covered by listings that are largest or newest first; attached count values and `sed Nq` are read; "this <unit>" makes no slot; an extension may be a bracket glob. On the review's crafted correct pairs the check fired on 6 of 75 and 6 of 20 before, and on none after. | `SlotCoverageTests.reviewFalsePositivesAreCovered`, `reviewFixesStillCatchMisses` |
| `requestRules` | Rules fire on 11 of the review's 75 crafted correct pairs, and four unit-test examples carried test and measure-case text. | The rules are not changed: the table is to be rewritten from the development half (see `RequestRuleTable`). The 11 pairs are recorded as known issues that fail the test once a rewrite fixes them. The four examples, and one `RequestCheckerTests` pair with a test-case file stem, now use made-up names, and the doc comment that said the examples came from no eval case is corrected. | `RequestRuleTableTests.knownFalsePositivesFromTheReview` |
| `tldrLibrary` (import script) | `unzip archive.zip.zip -d notes.txt`, audio tools on `notes.txt`, `sips --out src` with no input, a qlmanage page example without `-o`, `nettop` with no samples, `yes` and ping without a count. | A value loses an extension the page writes after it; `output` after `-d` or `--out` is a folder; audio tools and sips get fitting files; nettop without `-l`, `-L` or `-h` is interactive; `yes` with nowhere to send its output and ping without `-c`, `-t` or `-o` never end; sips with no input and the wrong qlmanage example are dropped. `tail -f`, `log stream` and `caffeinate` stay, as in the curated library. On the same pages the candidates go from 9,653 to 9,639: 15 commands get fitting values and 14 are dropped. The original fixture converts exactly as before. | `TldrImportScriptTests.fillsValuesThatFitTheToolAndDropsCommandsThatNeverEnd`, on the new `tools/tldr/fixtures-review` |

The stored import was not regenerated: it is what item 18 was measured with, and regenerating it would rerun the contamination step on the test cases. Regenerate it before item 18 is measured again, with `--test` set to an empty file so that only dev cases decide (`tools/tldr/README.md`).

After the fixes, `swift build` and `swift test` pass: 702 tests in 7 bundles (WindfallSuitesTests 73, WindfallRiskTests 156, WindfallRecallTests 56, WindfallModelTests 92, WindfallCoreAITests 19, WindfallCLITests 164, WindfallAppTests 142), with the 11 known issues above. `windfall suite all` passes every gate, and its output equals the capture taken before the fixes, apart from the tie among the rank-1 confusions noted in [Tests and suites before the runs](#tests-and-suites-before-the-runs). `windfall suite tldr` still passes. The release binary is now `d8d0408a46c6...`; no recorded run used it.

### Effect on the checks, post hoc

These numbers come after the held-out half was read. They decide nothing.

- Flag tables: 123 of the 522 system tables are still used; the 152 git tables are unchanged.
- On the 2,056 commands above with `flagTable` on, 40 lose a flag-table error (networksetup 8, open 6, screencapture 6, afplay 4, mdls 3, and 13 other tools), 6 get a different hint, and none gains an error.
- Known-good set, 731 commands: still no error with `flagTable` on, and the same 19 and 16 warnings as with it off.
- The 28 candidates the import's flag-table step dropped: 8 are correct commands from osx pages (`afplay --rate` twice, `afplay --time`, `ditto -rsrc`, `nettop -h`, and `spctl --master-disable`, `--master-enable` and `--list`), and the fixed table flags none of them. The other 20 are rejected by their binaries: `tail -s` from an osx page, and 19 GNU options from common pages, all refused when run in a scratch folder, except `sum -s`, where sum takes `-s` for a file name.
- Development half, 37 commands labelled invalid flag: the flag table alone catches 24 (64.9%), against 35 before. The held-out half was not measured again.

### Not done

- The hint does not yet rank a one-letter spelling that shares a prefix (`-o` for `-output`). The review suggested it from a measure-case retry (archives-011), so making it now would tune on the measure slice.
- No second source, such as each binary's usage text, checks the tables that are still used. Running every system binary with an unknown option is not safe for all of them. A new experiment should add a broader known-good set, with the tldr osx examples and the review's probes, and a fresh, case-balanced known-bad set.
- The item 17 rule table is not rewritten, and the item 18 tier is not rebuilt as a strict tier with curated recipes scored from their own index. Both need a pre-registration first.
- Builder gates still print failing commands. In later workflows, give builders known-good gates that print only counts for test and measure rows, and keep golden captures free of request text. `Tests/WindfallModelTests/GoldenEvalPrompts.swift`, from before this experiment, holds every dev request, measure cases included.
