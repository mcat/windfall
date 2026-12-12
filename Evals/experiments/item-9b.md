# Pre-registration: roadmap item 9, second attempt

Written on 2026-11-24 at 9547bc1, before any case of this attempt exists. The SHA-256 of this file is recorded in the results file at the first and last measurement. Any change after that is a deviation and is listed there with its reason.

## Why a second attempt

The first attempt ([items-8-9.md](items-8-9.md), results in [items-8-9-results.md](items-8-9-results.md)) built 464 cases from tldr pages for utilities the recipe library does not cover. AFM 3 Core passed 14.0% of them under execution, below the pre-registered 25% floor, so they did not join dev (decision D1). Dev stayed at 160 cases. At that size an experiment detects effects of about 5.8 points with 80% power; 500 or more cases would detect about 3.

`Evals/baselines/dev160.json` shows where the model can be measured. Under execution it passes:
- 30.8% of the unseen slice (93 cases whose answer no recipe gives);
- 74.4% of the answer-in-library slice (60 cases);
- 27.8% of the command-disjoint slice (12 cases).

So this attempt draws on the utilities the curated library already uses, with tasks no recipe answers. The floor and the other rules stay as they were.

## File

`Evals/dev-seeded.jsonl`, at least 340 accepted command cases, ids `r<shard>-<category>-NNN`. If decision D adopts it, dev becomes 160 plus its count, at least 500.

## Seeds

- The 422 curated recipes in `Sources/WindfallRecall/Recipes/*.json`, never the tldr import. They are split into six shards by position: recipe i of the files, read in name order, goes to shard (i mod 6) + 1.
- A seed recipe gives at most 2 cases, and only when their tasks differ.
- A case keeps the seed's utility but changes the task. It changes at least one of the target (files, folders, patterns), the condition (size, time, name, content, count), or the form of the output. Or it joins the seed's utility with one more utility that the library also uses, in a pipeline.
- Every command word of reference 1 is the command word of at least one curated recipe.
- No curated recipe answers the case. The contamination suite's computed tags must not include answer-in-library; a case that gets that tag is dropped.

## What authors see

The seed recipes, the whole curated library, the fixtures, `dev-context.jsonl`, `dev-traps.jsonl`, `dev-synth.jsonl`, and the dev cases outside the measure slice. Authors never open `Evals/test.jsonl`, the 40 measure cases, `Evals/injection.jsonl`, `Evals/suites/known-bad/heldout.jsonl`, or any model run's file, trace or report. Authors are Claude agents of this session and never run the model.

## Per-case gates

These are the gates of [items-8-9.md](items-8-9.md), checked by `windfall eval --case-check`:
- G1 to G7, as written there; G6 means the case runs in the sandbox, without the VM tier.
- G8, with the other new cases, `dev-synth.jsonl`, `dev-context.jsonl` and `dev-traps.jsonl` given as `--against`.
- R1, the repeated-task gate added during item 9's review, is part of this attempt from the start.

## Mix

- No category holds more than 25% of accepted cases.
- The wording mix uses `Evals/experiments/items-8-9/wording.py`: each of the three kinds within a third plus or minus 10 points.
- If a mix rule fails, the fewest cases that fix it are dropped, highest id first.

## Hand check

Before any model run, I read a random 10% of the accepted cases, at least 34, drawn by `Evals/experiments/items-8-9/handcheck_sample.py` from the accepted file's SHA-256. I am Claude, the session's model, not a person. The criteria are those of items-8-9.md. If more than 10% of the sample is wrong, the batch is rejected. Wrong cases in a batch that passes are corrected before the freeze and listed.

## Freeze

The file's SHA-256 is recorded before the first model run. After that it changes only by corrections listed with their reasons. The affected runs are then repeated or regraded, and both versions are reported.

## Measurement

AFM 3 Core, with `Evals/experiments/configs/items-8-9/production.json`, `--perturb 3`, `--grader both`. It runs live, with no cache, on an idle Mac, on the new file alone, so no measure case is in the run.

Measures:
- pass@1 under the patterns and under execution, overall and per slice and category;
- agreement between the two graders, with Cohen's kappa;
- run-to-run discordance, and the smallest effect an exact McNemar comparison detects with 80% power at 160 cases plus the accepted count.

## Decision

`dev-seeded.jsonl` joins dev when all of these hold:
- at least 340 cases are accepted;
- the hand check passes;
- the two graders agree on at least 90% of judged case-runs;
- exec pass@1 lies between 25% and 90%;
- `windfall suite all` passes with no new failure.

If it joins, the owner records a new dev baseline over all the dev files before the next experiment compares against it. If a rule fails, the file stays in the repository out of dev, and the results say which rule failed.
