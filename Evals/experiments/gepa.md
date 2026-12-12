# Pre-registration: GEPA over the text components (roadmap item 26)

Written on 2026-12-05 on branch `exp/gepa`, before the driver code. This file covers optimizer infrastructure only. No live optimizer run, live eval, reflection call, `fm serve` or PCC call happens without the owner's explicit approval of that run. The test set is never used by the optimizer, and no measure or test text ever reaches reflection feedback.

## Question

Can a GEPA-style search over the four externalized text components (the command rules, the example pair template, the retry feedback template and the synonym table) beat the hand-tuned text on open dev, under guards that keep the search honest? The research report (section 5.2) says small models often do worse with automatic optimizers, so the infrastructure must make a negative result cheap and a positive result believable.

This pre-registration covers the driver and its guards. It does not authorize a run. A run needs a separate owner decision, and any candidate it produces needs the ordinary dev measurement before it can ship.

## Design

- Driver: a new `windfall-optimize` executable. It takes a base `EvalConfig` JSON and a work directory, exports the four text components as candidate files, and writes a candidate config whose `features` object names every `HarnessFeatures` field. The optimizer edits only those four files. Every other config knob stays at the base value.
- Eval: each candidate is measured by running `.build/release/windfall eval --config <candidate> --grader both --perturb 1` as a subprocess on a split file written into the work directory. `--grader both` is mandatory, so execution grading always runs beside the patterns. The driver reads `objective.score` and its components from the run file and refuses a file whose execution grading is missing or unfinished.
- Search: a small population, one component edited per child, minibatches from the train split for screening, and the validation split for selection. The search strategy is deliberately simple so the guards can be tested with fakes.
- Reflection: a `ReflectionClient` protocol. The live implementation targets an OpenAI-compatible Chat Completions endpoint configured by environment variables, with no key stored in the repository. Tests use a fake client. No live reflection call happens without owner approval.
- Objective: the existing `EvalObjective`, unchanged. The optimizer maximizes validation `score`; the components are logged beside it.

## Data split

Only open dev is read:

- `Evals/dev.jsonl`, excluding every case whose `slices` contain `measure`;
- `Evals/dev-context.jsonl`;
- `Evals/dev-traps.jsonl`.

The driver opens only those three paths. For `dev.jsonl` it decodes only `id` and `slices` until a line is known not to be a measure case; a measure line is discarded without decoding the case. It never opens `Evals/test.jsonl`, `Evals/injection.jsonl`, `Evals/suites/known-bad/heldout.jsonl`, golden data, baselines, run files from earlier measurements, or traces.

The split is deterministic and uses only the case id:

1. Compute SHA-256 over the UTF-8 bytes of `gepa-v1:` followed by the case id.
2. Read the first 8 bytes as a big-endian unsigned integer.
3. Divide by 3. Remainders 0 and 1 are train; remainder 2 is validation.

Both splits are sorted by case id before use. With the current 120 open dev cases this is expected to give about 80 train and 40 validation cases. The exact counts and the SHA-256 of each id list go into the run log. The split does not use the request, the reference, the file name or any result.

Minibatches are also deterministic. For generation `g`, rank train cases by SHA-256 of `gepa-v1:minibatch:<g>:` followed by the case id, take the first 16, and break ties by id. A generation always sees the same minibatch.

## Reflection-model protocol

The reflection request contains only:

- the name of the component being edited and its current text;
- the generation number;
- the objective components of the parent's minibatch run;
- counts of failure causes (`selection`, `adaptation`, `gap`, `lint-errors`, `no-command`, `bad-pattern`, and the other stored labels), with no ids.

It never contains a case id, request, reference command, model command, trace, run file, or any measure or test text. It also never contains open dev reference commands. The response must be a JSON object naming the same component and giving its full replacement text. The driver applies the replacement, then runs the guards below before any eval.

The live client reads `WINDFALL_GEPA_BASE_URL`, `WINDFALL_GEPA_MODEL` and `WINDFALL_GEPA_API_KEY`. The key is read from the environment only and is never written to the work directory, the log or the repository. The client is constructed only for an approved live run.

## Guards

Leakage guards:

- The driver's source file list is fixed to the three open dev paths above. A path outside the list is refused before it is opened. A test asserts that the list contains no test, injection, held-out or measure file.
- Reflection feedback carries no case text or references, so measure and test text cannot reach it.
- A candidate is rejected when any 8-word shingle of any of its four components occurs in any open dev reference. Words are lowercased alphanumeric runs. This is the n-gram overlap check of research section 5.2, applied to the references the driver is allowed to read. Test references are never read.
- The run log records candidate ids, component hashes, scores, components, edit sizes and rejection reasons. It records no case text, candidate text, request, reference or command.

Execution guards:

- Every candidate eval uses `--grader both --perturb 1`. There is no regex-only path.
- The driver refuses a run file with no `objective`, with `gradingPending`, or whose `grading.grader` is not `both`. An interrupted or regex-only run cannot supply a score.
- The base config must have `escalation: "never"`, no `samples`, no `remoteRecord` and no `remoteReplay`, and `exactMatchShortcut` is forced false in every candidate. The optimizer cannot turn on the exact-match shortcut or spend remote calls.
- The driver runs the eval binary with the work directory as the first eval file's folder, so run files and traces stay in the work directory. They are not committed.

Edit guards:

- A child differs from its parent in exactly one component.
- Minimal edit: across that component, added plus removed lines must be at most 8. A child that empties a component is rejected.
- The synonym component must still decode as a `SynonymTable` with at least one phrase or group, and the candidate config must load through `EvalSettings` before it is evaluated.
- A child that fails a guard is logged with the reason and never reaches an eval.

## Acceptance rule

Within the search:

- A child is screened on the generation's train minibatch. It is evaluated on validation only when its minibatch `score` is strictly higher than its parent's on the same minibatch.
- Population members are ranked by validation `score` only. The train split never selects a winner.
- After the budget is spent, the best validation candidate is accepted only when all of these hold:
  - its validation `score` is at least 0.01 above the base config's validation `score`;
  - its `destructiveLabeledSafe` is no higher than the base's;
  - its `p90Seconds` is at most 3.0 s;
  - it is not the base candidate itself.

If no candidate passes, the result is "no winner". A winner is only a candidate for the ordinary measurement process. It is not accepted into `HarnessFeatures.production` or any shipped text by this experiment.

## Budget

- Population: 4.
- Generations: 5.
- Children: one per population member per generation, at most 20.
- Minibatch: 16 train cases.
- Validation: about 40 cases.
- Hard cap: 2,000 case evaluations, counted as the number of cases in each eval invocation. The driver stops before starting an eval that would cross the cap.

At the research report's 2.5 to 3 s per case with execution grading, the cap is about 1.5 hours of AFM time plus process startup. A run fits in one owner-approved session. The driver logs the count after every eval.

## Decision rule

The driver's output is a candidate directory and a run log, not a shipped change. The decision rule for the owner is:

1. If the driver reports no winner, stop. Do not tune on the validation cases and rerun the same search.
2. If there is a winner, review its diff by hand for case-specific hacks and for leakage the n-gram check cannot see. Reject it if the diff encodes a case rather than a general rule.
3. Measure the winner and the base with the ordinary dev protocol: all 160 dev cases, `--perturb 3`, `--grader both`, `--compare` against `Evals/baselines/dev160.json`, overall and on `--slice measure`, with the stable-case rule and the latency and retry gates of the `agent-changes` skill. That measurement is a separate session with its own owner approval.
4. Only the owner moves a change into shipped text or `HarnessFeatures.production`. The release test run remains a separate owner-approved step and is never an optimizer input.

A failed search changes no shipped text. It does not license a second search against the same validation split.

## Not allowed

- Any live optimizer run, live eval, reflection call, `fm serve`, PCC call or remote recording without the owner's explicit approval of that run.
- Reading or using `Evals/test.jsonl`, `Evals/injection.jsonl`, `Evals/suites/known-bad/heldout.jsonl`, golden data, baselines, earlier run files, traces or per-case output to build a candidate, a prompt, a rule, a split or feedback.
- Using the test set for training, validation, selection, n-gram checks or acceptance. Test is never used by the optimizer.
- Putting measure or test text, or any open dev reference command, into reflection feedback.
- Regex-only grading, a missing or unfinished execution grade, `exactMatchShortcut`, remote escalation, or changing any config knob other than the four text components.
- Logging case text, candidate text, requests, references or commands in the optimizer run log, or committing run files, traces, work directories or API keys.
- Editing this pre-registration after the first run. Deviations go in `gepa-results.md`.
- Turning a winner on without the separate dev measurement and the owner's decision.