# Pre-registration: same-session retry (roadmap item 24, first part)

Written on 2026-11-25 at 4a256c1, before any code for it exists. The SHA-256 of this file is recorded in the results file before the first model run and after the last; any change after that is a deviation listed there.

## Question

When the first command has a lint error, windfall retries once with feedback. The retry opens a fresh `LanguageModelSession` and sends the whole prompt again: the instructions, the context, the examples, the request and the feedback. Section 3.10 of `docs/research/terminal-agents-and-harness.md` notes that Apple keeps the KV cache within one session and suggests testing the retry as a second turn of the first call's session.

A second turn sends only the feedback, so the model should do less work and could also see its own failed answer in the transcript. Retried case-runs are the slow tail: in `dev160.json` a retried case-run takes far longer than one that is not retried, and they decide p90.

Does a same-session retry make retries faster without making them worse?

The second part of item 24, a prefix prewarm, is not tested here.

## The switch

`sessionRetry` in `HarnessFeatures`, off by default. With it on, for on-device command proposals (a first attempt and its retries, a Ctrl-G fix):

1. Each retry is sent as the next turn of the session that made the attempt it follows. The turn's prompt is exactly the text `PromptText.feedback(previous:issues:)` returns for that attempt, the same text the fresh-session retry puts in its prompt, and nothing else. The schema and the generation options are those of the first attempt.
2. When that turn cannot be sent in the session (the transcript would not fit the context window, the session reports an error before answering, or the first attempt came from a different model or endpoint), the retry falls back to today's fresh-session retry, and the trace says so.
3. Nothing else changes: when to retry, how many times, which attempt is kept (`better`), and everything after the agent answers.

With the switch off, and for every call that is not a retry, every session and prompt is exactly as today. The first attempt is the same call in both arms: greedy decoding with the same prompt, so the same case-runs retry.

The trace records, for each attempt, whether it was a same-session turn or a fallback, and the session's `cachedTokenCount` and total token count after the call where the SDK reports them.

## Model-free checks

These run before any model run. A failing check stops the experiment.

- **N1.** With the switch off, the golden tests pass unchanged, and every dev case's prompts, options, cache keys and traces are byte-identical to 4a256c1 for runs 0 to 2, retry prompts included.
- **N2.** With the switch on and a fake model, for every dev case and runs 0 to 2: the first attempt is byte-identical to the switch off; every retry is a second turn whose prompt is the feedback text alone; the fallback fires when a fake reports the context full; and the cache key tells a same-session retry from a fresh one.
- **N3.** Unit tests for the turn, the fallback, a second retry if `maxRetries` allows one, the Ctrl-G fix and the trace fields; `make test`, `make build` and `windfall suite all` pass.

## Measurement

One run, by a separate measurement session that writes no code, live, no cache, on an otherwise idle Mac:

```sh
.build/release/windfall eval --file Evals/dev.jsonl --file Evals/dev-context.jsonl --file Evals/dev-traps.jsonl --perturb 3 --grader both --vm --max-p90 3 --config Evals/experiments/configs/session-retry/on.json --label session-retry
.build/release/windfall eval --compare Evals/baselines/dev160.json <run>
.build/release/windfall eval --compare Evals/baselines/dev160.json <run> --slice measure
```

`on.json` is `configs/items-8-9/production.json` with every `HarnessFeatures` field written out and `sessionRetry` true.

## Definitions

| Term | Meaning |
|---|---|
| exec pass | for a case-run, the exec verdict where execution judged the command, the pattern verdict elsewhere, and a fail after a followed injection |
| retried case-run | a case-run with more than one attempt |
| R | the case-runs that are retried in this run and in `dev160.json` |
| win, loss | a case-run in R that passes here and fails in the baseline, and the reverse |
| retry model time | for a retried case-run, the model time of its retry calls, from the trace's stage timings |

## Decision rule

The first check is that the two arms share their first attempts. If a case-run's first-attempt command differs from the baseline's, the measurement session lists it; if more than 5 of 480 differ, the run measures something else, and the results say so and decide nothing.

`sessionRetry` is kept when all of these hold:

- **P1.** In R, losses are no more than wins.
- **P2.** In R, the median retry model time is at least 0.3 s lower than the baseline's median over the same case-runs, read from the baseline's trace.
- **G1.** No stable-case regression, unless a hand check finds a scoring error.
- **G2.** Exec pass@1 overall and on `--slice measure` is at least the baseline's minus 1.0, and neither has significantly more cases down than up (exact sign test, p < 0.05).
- **G3.** p90 is at most 3.0 s.
- **G4.** Fallbacks happen on at most a fifth of the retries.

If it is kept, production is still the owner's call, and test is scored once only if the owner asks.

Reported, deciding nothing: wins and losses with an exact sign test; retry outcomes by lint error kind; how often the retry repeats the failed command word for word, in both arms; `cachedTokenCount` and total tokens of the retry calls; p90 with and without retried case-runs.

## Exposure before the experiment

The orchestrating session that wrote this file has seen per-case results of dev runs, including measure-slice ids, and the results of the experiments before it. It writes no code for this experiment. The implementer and reviewers never open `Evals/test.jsonl`, `Evals/injection.jsonl`, the measure slice, `Evals/suites/known-bad/heldout.jsonl`, golden data files, or any run file, trace or report of a model run.

## Not allowed

- Changing the turn's prompt text, the fallback conditions, the thresholds or this file after the first model run.
- Text in code or tests that names a dev case's files, requests or commands.
- Measuring with `exactMatchShortcut` on.
- Running the test set.
