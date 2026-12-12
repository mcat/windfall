# Pre-registration: oracle@k (roadmap item 22, first part)

Written on 2026-11-24 at b6a78b7, before any code for it exists. The SHA-256 of this file is recorded in the results file at the first and last measurement; any change after that is a deviation listed there.

## Question

Every change to the prompt, the examples or the retry tried so far has failed its pre-registered rule. Item 22 asks a different question: how often does AFM 3 Core produce a correct command at all, if it gets several tries? If samples often contain a correct command that greedy decoding misses, picking among candidates could raise the pass rate without changing what the model sees. If they rarely do, candidate selection is not worth building.

This experiment only measures. It changes nothing in normal use.

## Design

- Cases: the 160-case dev (`Evals/dev.jsonl`, `dev-context.jsonl`, `dev-traps.jsonl`), unchanged, at the hashes `dev160.json` recorded.
- Model: AFM 3 Core with the production switches (`configs/items-8-9/production.json`).
- Per case, six proposals, each a full agent run (retrieval, prompt, generation, lint, retry) on perturbed context run 0:
  - G, greedy decoding, as in normal use;
  - S1 to S5, random sampling with temperature 0.8 and top-p 0.95, seeds 1 to 5.
- Every proposal is graded with `--grader both --vm`. Exec verdicts decide; a case-run execution cannot judge keeps its pattern verdict, as in earlier runs.
- G must reproduce run 0 of `Evals/baselines/dev160.json` command for command. A difference is reported, and G from this run is used.

## Measures

| Measure | Definition |
|---|---|
| G pass | the share of cases whose greedy proposal passes |
| oracle@k, k = 1 to 5 | the share of cases where at least one of S1 to Sk passes |
| union@5 | the share of cases where G or at least one of S1 to S5 passes |
| sample pass | the mean pass rate of one sample (S1 to S5 averaged), against G pass |
| diversity | the distinct commands per case among the six |
| majority vote (exploratory, decides nothing) | the pass rate of the command that occurs most often among the six, ties going to G |

Each is also reported by file and by slice.

## Decision rule

Candidate selection (the second part of item 22) is worth building when **union@5 minus G pass is at least 10 points** under execution on the 160 cases (16 cases or more). Otherwise it is not pursued, and the results say so.

A pass of this rule starts a new pre-registered experiment for a selector. It turns no switch on.

## Not allowed

- The implementer of the sampling support opens `Evals/test.jsonl`, `Evals/injection.jsonl`, the measure slice of `Evals/dev.jsonl`, `Evals/suites/known-bad/heldout.jsonl`, golden data files, or any run file, trace or report of a model run.
- Changing the temperature, top-p, seeds, k or the threshold after the first model run.
- Running the test set.
- Running the model in a test; tests use fake generators.

A separate measurement agent runs the model and reads per-case output. It writes no code.
