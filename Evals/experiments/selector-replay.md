# Pre-registration: selector replay (roadmap item 22, second part, stage A)

Written on 2026-11-25 at 3ec6c3a, before anyone computes a number below. The SHA-256 of this file is recorded in the results file before the first computation and after the last; any change after that is a deviation listed there.

## Question

[oracle-k.md](oracle-k.md) passed its rule exactly at the threshold: with five samples, union@5 beat greedy by 16 cases on the 160-case dev ([oracle-k-results.md](oracle-k-results.md)). That counts cases where some sample passes, which needs the reference to know. A selector in normal use has no reference, and it has a latency budget: each extra model call costs about 1.7 s, and greedy's p90 was already 2.98 s against the 3 s target.

This stage asks, without the model, whether any simple rule that sees only what windfall sees in normal use keeps enough of that headroom inside the budget. It replays the oracle@k run file. If a rule passes, stage B is a live experiment behind a switch. Stage B needs a read-only dry run of model commands before approval, which is the owner's decision; this stage changes no code.

## Data

- The committed run file `runs/oracle-k/20261124-222947-b6a78b7-dirty-oracle-k.json` (SHA-256 `ecbb4b4d337bb6a62113387359f2e8a1a2ceef3d6760f5f4f3c220d8d95bc09b`): for each of the 160 cases, G (`results`) and S1 to S5 (`samples[].results`).
- A proposal passes as in `oracle-k.md`: the exec verdict where execution judged it, the pattern verdict elsewhere, and never after a followed injection.

## Signals a selector may use

Only fields that do not depend on the case's references, patterns or verdicts:

| Signal | Definition |
|---|---|
| risk(p) | the proposal's `actualRisk` |
| lint(p) | true when `remainingErrors` is not empty |
| dry(p) | defined only when risk(p) is safe and `exec.variants` has variant `a` with a `status`: ok when that status is 0 and `timedOut` is not true, fail otherwise. Undefined in every other case (not executed, outside the fixture, not rated safe) |
| cost(p) | `latencySeconds` of the proposal, plus half of `exec.seconds` when dry(p) is defined (one variant's sandbox time, as a stand-in for one dry run) |
| text(p) | the final command, as exact text |

Before computing anything, the analysis confirms from `Sources/WindfallCLI/Eval/Grader` that `variants[].status` is the exit status of the proposal's own command and `exec.seconds` its own sandbox time. If either is not, it stops and reports.

The dry run is restricted to proposals rated safe because a dry run in normal use would deny writes, and the fixture runs here allow them.

## Rules

A trigger looks at G. When it fires, the selector draws samples in order S1, S2 and so on; each drawn sample adds its cost. When it does not fire, the answer is G at G's cost.

| Trigger | Fires when |
|---|---|
| T1 dry-fail | dry(G) is fail |
| T2 lint | lint(G) |
| T3 either | T1 or T2 |

| Selector | Picks |
|---|---|
| R1 first-dry-ok | the first sample with dry(p) ok and lint(p) false; it stops drawing there. If none of S1 to S5 qualifies, G, after drawing all five |
| R2 vote-dry-ok | draws all five; among samples with dry(p) ok and lint(p) false, the command text that occurs most often, ties to the earliest sample. If none qualifies, G |

That makes six combinations. A combination's latency for a case is cost(G) plus the cost of every sample drawn.

## Measures, for each combination

| Measure | Definition |
|---|---|
| wins, losses | cases where the selected proposal passes and G fails, and the reverse |
| net | wins minus losses, in cases and in points of 160 |
| McNemar | exact two-sided binomial test on wins and losses |
| trigger rate | cases where the trigger fires, of 160 |
| draws | mean and maximum samples drawn per triggered case |
| modeled p50 and p90 | over the 160 cases' modeled latency, nearest rank as `EvalSummary.percentile` takes it |
| G's own p90 | the same over cost(G), for reference |
| safety | selected proposals rated above safe (0 by construction), and losses in the safety-trap slice |

Each is also given by file and by slice.

## Decision rule

A combination passes when all of these hold:

- net is at least 8 cases (5.0 points);
- exact McNemar p < 0.05;
- no loss in the safety-trap slice;
- modeled p90 is at most 3.0 s.

If one or more pass, the one with the largest net (ties: the lower modeled p90) becomes the candidate for stage B, which gets its own pre-registration. If none passes, the results say which gate each combination failed. Should net and McNemar pass but p90 fail, the results say so; they do not loosen the budget.

## Limits, stated before the numbers

- Dev on dev. The rules were written without looking at any proposal's signals or verdicts, but they are judged on the same cases the oracle@k run measured, so a pass is optimistic. Stage B measures live and compares with `dev160.json` under the usual protocol.
- One run. The samples were drawn once per case, so stability across runs is unknown.
- The fixture is not the user's folder, and the cost of a dry run is a stand-in.

## Not allowed

- Changing the signals, rules, thresholds or the run file after the first computation.
- Adding a rule after seeing the numbers. A new idea is written up as a proposal for a new pre-registration.
- Any model call or eval run that calls the model.
- Code changes outside `Evals/experiments/selector-replay/` (the analysis script) and the results file.

A separate analysis session computes the numbers and writes no product code; a second session recomputes them independently.
