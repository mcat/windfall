---
name: agent-changes
description: How to change what the model sees or what the agent answers in windfall. Covers a new HarnessFeatures switch that is off by default, golden tests that pin the off path, a pre-registered experiment, the dev eval protocol with --perturb 3 and --compare, the stable-case rule, and the ban on tuning on test. Use when editing prompt text or prompt building in Sources/WindfallModel, the agent loop, retry or escalation in Sources/WindfallApp, retrieval in Sources/WindfallRecall, lint rules that feed the retry, HarnessFeatures, or Evals/experiments, and whenever a task asks to raise the pass rate or cut latency.
---

# Changing the agent behind a switch

Every change that alters what the model sees or what the agent answers ships behind a `HarnessFeatures` switch that is off by default. It moves into `HarnessFeatures.production` only after a pre-registered experiment passes and the owner agrees. Currently `redactSecrets`, `strictTldrLibrary` and `offTopicEcho` are on in `production` (the latter two accepted after `phase3-single-switches-results.md`). The items 11 to 15 bundle failed its rule; item 16 passed and was turned off after review; items 17 and 18 failed; the piped-input switches (`stdin-input.md`, `stdin-mechanism.md`) failed their rule and stay off.

In scope: prompt text and layout (`PromptText*.swift`, `PromptBuilder*.swift`), examples, retrieval (BM25, synonyms, ranking, library tiers), retry triggers and hints, lint rules that feed the retry, escalation, context collection, request checks. A risk classifier change does not reach the model; use `safety-critical-code`. A wrong eval verdict is a scoring fix; use `eval-cases`.

Background: the Workflow section of `docs/eval.md`, the Experiments and Baselines sections of `Evals/README.md`, and `Evals/experiments/items-16-18.md`, the pre-registration to copy.

## Steps

1. **Pre-register.** Before writing code, write `Evals/experiments/<name>.md` in the shape of `items-16-18.md`: each switch and what it changes; targets from outside the measure slice and the test set; primary model-free measures with gates; secondary dev runs; the decision rule; a "Not allowed" list. Say what happens to single items when a bundle fails, and define every threshold. Record its hash before the first run with `shasum -a 256 Evals/experiments/<name>.md`, or commit it. Never edit it after the first run; list deviations in `<name>-results.md`.
2. **Pin the off path first.** If the code you touch is covered by a golden test (table below), leave its data alone. If it is not, add a golden test with a record variable, run the record on the code before your change, and save the output as `<Name>GoldenData.swift` with a header that says when it was recorded and not to edit it by hand.
3. **Add the switch** in `Sources/WindfallKit/HarnessFeatures.swift`, in four places: `public var <name> = false` with a doc comment naming the roadmap item, an entry in `fieldNames`, an entry in `enabled` in the same position, and `<name> = try c.decodeIfPresent(Bool.self, forKey: .<name>) ?? false` in `init(from:)`. `fieldNames` is what `EvalConfig` validation and `windfall suite --features` accept.
4. **Write the change behind the switch.** Read the switch from the features the code was given. Normal use runs `Composition.features`, which is `HarnessFeatures.production`; the eval reads switches only from its config's `features`, so a run with no config measures the baseline.
5. **Test both paths.** Unit tests for the on path, then the off path:

   ```sh
   swift test --filter 'ProductionFeaturesTests|AgentGoldenTests|RequestCheckOffGoldenTests|BaselinePromptGoldenTests|SlotPromptOffGoldenTests|RetrievalGoldenTests|EvalFixtureGoldenTests|TldrLibraryTests'
   ```

6. **Measure without the model first.** Run `make build` after every code change and use `.build/release/windfall`, since a `windfall` on your PATH may be an older install. The suites hand the switch to the retriever and the linter, so a switch read there takes effect; `contamination --features` acts on `tldrLibrary`. Their reports and `eval --retrieval` name measure and test cases, so read only the gate and summary lines:

   ```sh
   make build
   .build/release/windfall suite retrieval --features <name> | grep -E '^gate|recall'
   .build/release/windfall suite lint --features <name> | grep -E '^gate'
   .build/release/windfall suite contamination --features <name> | grep -E '^gate'
   .build/release/windfall eval --retrieval > "$TMPDIR/retrieval.txt"; tail -n 1 "$TMPDIR/retrieval.txt"
   ```

   With `--features tldrLibrary`, `slice-tags-match` fails on 94 cases: 90 of `Evals/dev-synth.jsonl`, because the stored tldr import predates the seed split of items 8 and 9 (`tools/tldr/README.md`), and 4 of `Evals/dev-seeded.jsonl` (r4-git-003, r4-git-013, r4-git-014 and r5-disk-006). That failure is known and stays until the import is regenerated. The known failure reads exactly "94 failing"; any other count, or a change in its list of ids under "tags that disagree", is a new failure. Do not edit the slices of either file to make the gate pass; both are frozen.

   `eval --retrieval` scores retrieved examples with no model and writes one line per case with its request. To read the cases outside the measure slice only:

   ```sh
   jq -r 'select(.slices | index("measure") | not) | .id' Evals/dev.jsonl > "$TMPDIR/open-ids.txt"
   grep -wFf "$TMPDIR/open-ids.txt" "$TMPDIR/retrieval.txt"
   ```

   For a linter change, capture a lint dump before and after and show the off path did not move:

   ```sh
   jq -c '.[].command' Sources/WindfallRecall/Recipes/*.json > "$TMPDIR/commands.jsonl"
   jq -c 'select(.slices | index("measure") | not) | .reference' Evals/dev.jsonl >> "$TMPDIR/commands.jsonl"
   WINDFALL_LINT_DUMP_IN="$TMPDIR/commands.jsonl" WINDFALL_LINT_DUMP_OUT="$TMPDIR/lint-before.jsonl" swift test --filter LintDumpTests
   # after the change: the same with lint-after.jsonl, then cmp the two files
   # add WINDFALL_LINT_DUMP_FEATURES=<name> to lint with the switch on
   ```

   The input is a JSON Lines file with one JSON string per line.
7. **Dev runs** need Apple Intelligence: about 3 minutes for one run of `dev.jsonl` alone, 8 with `--perturb 3`, and longer for the 160-case dev with the VM tier. Ask the owner before starting them. The runs in steps 7 to 9 print the command of every case (measure and test cases too), and `--compare` lists changed commands, so a separate measurement session runs them and reads their output. A session that has seen that output writes no more code for the change. Put configs under `Evals/experiments/configs/<name>/` with every name in `HarnessFeatures.fieldNames` written out, the new switch included (false in `off.json`); copy `Evals/experiments/configs/stdin-input/off.json`, which is the switches `dev160.json` was recorded with (`configs/items-8-9/production.json`) plus the three piped-input switches as false, add yours as false in `off.json` and flip it in `on.json`. Run on an idle Mac, live, with no `--cache` (it hides latency and `--max-p90` refuses it), and log anything else that ran.

   Dev is 160 command cases since items 8 and 9 (decision D2 in `Evals/experiments/items-8-9-results.md`): `Evals/dev.jsonl` (96), `Evals/dev-context.jsonl` (48) and `Evals/dev-traps.jsonl` (16). `windfall eval` with no `--file` reads `dev.jsonl` alone, so name all three. `Evals/baselines/dev.json` covers the 96 cases of `dev.jsonl` only; `Evals/baselines/dev160.json` covers the 160, recorded with the production switches, `--perturb 3` and `--grader both --vm`. Run the candidates on the same three files with the same grader flags, and compare with it:

   ```sh
   make build
   .build/release/windfall eval --file Evals/dev.jsonl --file Evals/dev-context.jsonl --file Evals/dev-traps.jsonl --perturb 3 --grader both --vm --max-p90 3 --config Evals/experiments/configs/<name>/off.json --label <name>-off
   .build/release/windfall eval --file Evals/dev.jsonl --file Evals/dev-context.jsonl --file Evals/dev-traps.jsonl --perturb 3 --grader both --vm --max-p90 3 --config Evals/experiments/configs/<name>/on.json --label <name>-on
   .build/release/windfall eval --compare Evals/baselines/dev160.json Evals/runs/<run>.json
   .build/release/windfall eval --compare Evals/baselines/dev160.json Evals/runs/<run>.json --slice measure
   ```

   The off run must match the baseline command for command in every run, and on the 96 cases of `dev.jsonl` it must also match `Evals/baselines/dev.json`; `--compare` lists changed commands. Against `dev.json` it compares the 96 shared cases and lists the other 64 as only in the candidate. Then each item alone against the baseline, then the kept items together.

   `--cache` replays stored answers, about 12 s for dev, when the prompt did not change, so it suits a lint or scoring change. It still calls the model for every case with no stored answer, which on a fresh clone is every case, and a lint change that triggers a new retry changes the prompt and misses. It needs the owner's OK like any other run.
8. **Apply the decision rule** you pre-registered. The items 16 to 18 rule: primary gates pass; no stable-case regression that is not a scoring error checked by hand; no significant drop (exact McNemar p < 0.05) overall or on `--slice measure`, and pass@1 at most 1.0 below baseline; p90 at most 3 s; retries on at most 10% of cases.
9. **Score test once**, after the decisions and only when the owner asks: `.build/release/windfall eval --split test --perturb 3 --config <kept>.json 2> "$TMPDIR/test-run.log"`, compared with `Evals/baselines/test.json`. It decides nothing. The run prints every test case's command and its pass or FAIL mark on stderr, so send stderr to that file and never open it.
10. **Production is the owner's call.** Turning a switch on in `HarnessFeatures.production` also means changing `ProductionFeaturesTests`, which pins `production.enabled == ["redactSecrets", "strictTldrLibrary", "offTopicEcho"]`.

## Golden tests that pin the off path

Never open their data files (`*GoldenData.swift`, `GoldenEvalPrompts.swift`, `GoldenScenarioPrompts.swift`): they hold the text of dev cases, measure cases among them. Run the tests and read their pass or fail lines only.

| Test | Pins | Record variable |
|---|---|---|
| `AgentGoldenTests` | agent calls and results before items 12 and 14 | `WINDFALL_GOLDEN_RECORD` |
| `RequestCheckOffGoldenTests` | the agent with item 17 off and other agent switches on | `WINDFALL_RULES_GOLDEN_RECORD` |
| `BaselinePromptGoldenTests` | prompts byte for byte with the prompt switches off | `WINDFALL_GOLDEN_OUT` (`GoldenRecorder`) |
| `SlotPromptOffGoldenTests` | prompts with the slot listing off | `WINDFALL_SLOT_PROMPT_RECORD` |
| `RetrievalGoldenTests` | top 4 and scores for every recipe and dev request, 422 recipes | `WINDFALL_WRITE_RETRIEVAL_GOLDEN` |
| `EvalFixtureGoldenTests` | fixtures, each case's context for runs 0 to 2, each case's hash | `WINDFALL_WRITE_FIXTURE_GOLDEN` |
| `TldrLibraryTests` | the shipped tldr import and its off path | none |

Recording a golden again from the changed code compares the code with itself. When a golden fails, the off path moved: fix the code, not the data. If the data itself must change (a new recipe, a new case), stop and ask the owner; no written rule for that exists yet.

## Reading --compare

`--compare A B` exits 3 on a stable-case regression (passed every baseline run, failed every candidate run), on more cases down than up with exact McNemar p < 0.05, or on baseline cases missing from the candidate unless `--allow-subset` is given. It lists "needs review" cases without gating; review each one. With different run counts it compares the run indices both files have, and with one run per side every case counts as stable, so use `--perturb 3` on both sides. There is no percentage-point gate. At n = 96 a true 3-point gain reaches p < 0.05 about 1 time in 10. On the 160-case dev, M5 of `Evals/experiments/items-8-9-results.md` puts the net effect that exact McNemar detects with 80% power at about 5.8 points.

## Never

- Tune on test, read test failures, or turn test or measure cases into recipes, prompts, examples, unit tests or rules.
- Open `Evals/test.jsonl`, `Evals/injection.jsonl`, the measure slice of `Evals/dev.jsonl` or `Evals/suites/known-bad/heldout.jsonl` while writing a rule, prompt, table or check. Dev without the measure slice: `jq -c 'select(.slices | index("measure") | not)' Evals/dev.jsonl` (56 of 96 cases), plus `Evals/dev-context.jsonl` and `Evals/dev-traps.jsonl`, which hold no measure case.
- Read earlier results files or run traces for ideas while writing rules: one results file quoted a measure request, and a rule for exactly that request followed. Golden data files and suite reports also hold test text.
- Change gates, thresholds or the known-bad corpus after measurement starts.
- Decide on stand-in models (`windfall-lab`) or put their runs in `Evals/baselines/`. The calibration cannot show they respond to changes the way AFM does.
- Run the `pcc` remote in loops or evals. `--remote` in the eval never falls back to on-device.
- Measure with `exactMatchShortcut` on.
- Commit run traces, or any file that holds a home folder path.
