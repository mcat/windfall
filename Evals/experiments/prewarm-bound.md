# Pre-registration: an upper bound for a prefix prewarm (roadmap item 24, second part)

Written on 2026-11-25 at 915ab2e, before any number below is computed. The SHA-256 of this file is recorded in the results file before the first computation and after the last.

## Question

Item 24's second part is a prefix prewarm: open the session and prefill the start of the instructions while the user is still typing, so the call after Enter has less to process. windfall already loads the model when a shell starts, with `windfall prewarm`. This would go further.

Only the part of the instructions that does not depend on the request can be prefilled early: the command role and the context block (folder, listing, last command, piped input). The examples are not. Retrieval picks them from the request, so they exist only once the request is typed.

The largest gain such a prewarm could give is the time the model spends reading that prefix. This analysis estimates that time from a run that already exists, without the model. If even the upper bound is small, a live experiment is not worth its hour of model time. That is the whole question.

## Data

- The trace `Evals/runs/20261125-224452-4a256c1-dirty-session-retry.trace.jsonl` in the main checkout (SHA-256 `caf596c969cdd61a2356ef3e5660e77d477db4a324616275614a3d61662aa757`). Git ignores it; the matching run file is committed as `runs/session-retry/20261125-224452-4a256c1-dirty-session-retry.json`.
- Only first attempts (`attempt` 1), only runs 0 and 2, and only lines with a command and an SDK `totalTokenCount`. Run 1 is left out. Its results file records a slow stretch, from other load on the Mac, that would bend the fit.

## Method

For each first attempt:

| Quantity | Definition |
|---|---|
| time | `stages.generate`, in seconds |
| total tokens | `totalTokenCount`, the SDK's count for the call, input and output |
| output tokens | the SDK's token count of the answer if the trace holds one; otherwise the length in characters of `rawCommand` plus `rawExplanation`, divided by the characters-per-token ratio estimated below |
| input tokens | total tokens minus output tokens |
| prefix tokens | the input tokens times the share of the input text that comes before `Examples:`, by character count. The input text is the trace's `instructions` followed by its `prompt`; with no example block, the prefix is all of `instructions` |

The characters-per-token ratio for the output is taken from calls where it can be checked, and the analysis says how it was set. Then it fits, by ordinary least squares, time = a + b × input tokens + c × output tokens, and reports a, b and c with 95% intervals from 2,000 bootstrap resamples of the attempts (a fixed seed, stated).

The **bound** is the upper end of b's interval times the 90th percentile of prefix tokens. It is meant to be generous.

## Decision rule

- If the bound is under 0.3 s, the same gain item 24's first part had to reach, a prefix prewarm is not worth a live run: it could not save 0.3 s on a call that has a long enough prefix to matter. Item 24 closes.
- Otherwise the results say how large the bound is, and a live latency experiment gets its own pre-registration.

Reported, deciding nothing: the fit's R²; b's point estimate times the median prefix; the same fit on all three runs; and a plot-free summary of time against input tokens in deciles.

## Not allowed

- Changing the data selection, the definitions, the fit or the threshold after the first computation.
- Any model call or eval run that calls the model.
- Code outside `Evals/experiments/prewarm-bound/` and the results file.
- Reading `Evals/test.jsonl`, `Evals/injection.jsonl`, `Evals/suites/known-bad/heldout.jsonl` or golden data files.

A separate analysis session computes the numbers and writes no product code; a second session recomputes them independently.
