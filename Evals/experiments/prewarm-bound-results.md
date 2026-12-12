# Results: an upper bound for a prefix prewarm (roadmap item 24, second part)

The pre-registration is [prewarm-bound.md](prewarm-bound.md). An assigned analysis session computed it on 2026-11-25, in the worktree of `exp/prewarm-bound` at 915ab2e, from the trace of the session-retry run. The code is [prewarm-bound/bound.py](prewarm-bound/bound.py).

The session made no model call and ran no eval, no build and no test. It wrote no product code, recipe, prompt, rule, test or check. As the assigned measurement session it read the per-attempt contents of the trace, measure-slice cases included. This file and `bound.py` name case ids and numbers only. The session did not open `Evals/test.jsonl`, `Evals/injection.jsonl`, `Evals/suites/known-bad/heldout.jsonl`, a golden data file or `~/.windfall`, and it made no commit.

## Outcome

The bound is **0.84 s**: 0.002431 s per input token, the upper end of b's interval, times 345.8 tokens, the 90th percentile of prefix tokens. It is not under 0.3 s. By the decision rule, item 24 does not close on this analysis, and a live latency experiment gets its own pre-registration.

The bound is a ceiling on the gain, not an estimate of it. b's point estimate times the median prefix is 0.58 s, where the median call took 1.64 s. b is the time an input token adds to the whole call, measured over a narrow range of input sizes (437 to 532 tokens for the middle 80% of attempts). It holds the prefill and anything else in the call that grows with the input. Only a live run can tell how much of that a prewarm takes off the call.

## Hashes

At the first computation (2026-11-25 23:51:45 EST, just before the first script read the trace) and at the last (the end of `bound.py`'s final run at 23:57:49 EST, and again with `shasum` after this file was written, at 2026-11-26 00:01:14 EST):

```
dd65d391b55ae33fc23de35742f9f37b2db7e76a7e027780c93dd41f7d0961ff  Evals/experiments/prewarm-bound.md
caf596c969cdd61a2356ef3e5660e77d477db4a324616275614a3d61662aa757  Evals/runs/20261125-224452-4a256c1-dirty-session-retry.trace.jsonl
```

The trace is the one in the main checkout, which git ignores. Both hashes are the ones the pre-registration and the task name. `bound.py` checks both at its start and at its end and stops on a mismatch. The final `bound.py` hashes to `a73dd920735c8353654fcf8f457094e519120a2d1e31b7b00ebccf715ed674b8`, and its output to `0a8f87cdc5baea1981051d0f49079d8d3f854b9648a92179b811bb98e5fd6f22`.

## What the trace fields mean

Read from `Sources/WindfallCLI/Eval` (`AttemptRecord.swift`, `EvalRecorder.swift`, `EvalStages.swift`, `EvalAgentFactory.swift`, `EvalCommand.swift`) and `Sources/WindfallModel` (`CommandSession.swift`, `SessionModel.swift`, `OnDeviceGenerator.swift`, `OnDeviceGenerator+Session.swift`, `ModelCall.swift`, `TokenCounting.swift`, `PromptBuilder.swift`, `PromptText.swift`) at 915ab2e.

For an on-device attempt, `stages.generate` is the `seconds` of its model call, plus `failedTurnSeconds`, which only a fallback after a failed same-session turn has (`AttemptRecord.records`). `EvalResponder.make` measures `seconds` on the continuous clock from the start of the responder to just after the live responder (`OnDeviceGenerator.liveResponder`) returns. For a first attempt of this run (`session` "opened", cache "off") that covers the cache lookup (none, the run had no cache), `requireAvailable()`, then `CommandSession.respond`. That opens a `LanguageModelSession` with the instructions, calls `respond(to:generating:options:)` for a `CommandDraft` with greedy sampling and a 300-token cap, and reads the response's and the session's usage. So it is the whole SDK call: opening the session, reading what the call sends (the instructions, the prompt and the schema), generating the answer, and whatever the framework does around them. Prompt assembly and the token count are in `stages.build`, and the other stages time the steps before and after the call. An untimed warm-up call (`EvalCommand.warmUp`) loads the model before the first timed case.

`totalTokenCount` is `Response.usage.totalTokenCount` of that response (`SessionUsage`): its input tokens plus its output tokens. It is set only for a call that reached the model, and only when the SDK reports an input count above 0. For a first attempt it equals `sessionTotalTokenCount`, as it should for a session with one response: 474 of the 474 first attempts with counts. `cachedTokenCount` is `usage.input.cachedTokenCount`, and it is 0 in all 508 lines that have counts.

The trace holds no SDK output count. `SessionUsage` keeps only the cached input count and the total. Its initializer reads `usage.input.totalTokenCount` only to check that it is above 0 and does not store it, so the SDK's split between input and output is lost. The output tokens therefore use the character estimate, the pre-registration's rule for that case.

`tokenCount` is `ModelCall.tokenCount`: the prompt builder's count of `instructions + "\n\n" + prompt` by `SystemTokenCounter`, which calls `SystemLanguageModel.default.tokenCount(for: Instructions(text))` and falls back to characters / 3, rounded up, when that throws. It counts the text only, without the SDK's turn markers or the response schema. For a turn it counts the feedback prompt alone.

With this run's config (`untrustedInPrompt` and `exampleChoice` off), `instructions` holds the command role, then the context block (`Context:` with the cwd, git state, listing, last command and piped input), then, when examples are left after trimming, `Examples:` and the pairs, joined by blank lines (`PromptText.commandInstructions`). A first attempt's `prompt` is the request line alone. `examplesInPrompt` is the number of examples in the instructions.

`rawCommand` and `rawExplanation` are the two fields of the model's `CommandDraft` before cleanup. `command` is the command after output cleanup, absent when the attempt threw.

## How to rerun

From the root of the main checkout, where the trace is:

```sh
python3 -I .worktrees/prewarm/Evals/experiments/prewarm-bound/bound.py Evals/runs/20261125-224452-4a256c1-dirty-session-retry.trace.jsonl
```

Once the branch is merged, `python3 -I Evals/experiments/prewarm-bound/bound.py` from the main checkout's root reads that trace by default. Elsewhere, pass the trace's path. It uses the standard library only, takes about 4 s, and prints the tables below as Markdown. It was run with Python 3.14.5. Its output does not change between runs: the last two runs gave the same bytes.

## Selection

First attempts (`attempt` 1) of runs 0 and 2 with a command and an SDK `totalTokenCount`.

| Run | Trace lines | First attempts | First attempts without a command | Without an SDK count | Selected |
| --- | --- | --- | --- | --- | --- |
| 0 | 173 | 160 | 2 | 2 | 158 |
| 1 | 173 | 160 | 3 | 3 | 157 |
| 2 | 168 | 160 | 1 | 1 | 159 |
| 0 and 2 | 341 | 320 | 3 | 3 | 317 |

The three first attempts of runs 0 and 2 left out are `ctx-environment-001` run 0, `processes-008` run 0 and `ctx-fix-002` run 2. Each lacks a command and the counts together: they are the calls that failed. 2 of the 317 have no example block (`trap-off-topic-003` in runs 0 and 2).

## Characters per token of the answer

The pre-registration asks for the ratio to come from calls where it can be checked. With no output count in the trace, the check each call allows is this: `totalTokenCount` minus `tokenCount` is the answer's tokens plus tokens that do not depend on the answer: what the SDK adds to the call (turn markers and the response schema) and the JSON around the two answer fields. So over the 317 selected first attempts, an OLS line of that difference on the answer's characters (`rawCommand` plus `rawExplanation`), with an intercept, has the answer's tokens per character as its slope. The ratio is 1 / slope. This method was chosen before any fit of time was computed; the ratio line was among the first numbers computed.

| Quantity | Value |
| --- | --- |
| Attempts | 317 |
| Intercept, tokens | 111.50 |
| Slope, tokens per answer character | 0.2674 |
| Slope standard error | 0.0113 |
| R squared | 0.6394 |
| Residual standard deviation, tokens | 5.61 |
| **Characters per token, 1 / slope** | **3.7402** |

Two other ratios were looked at and not used. The tokenizer's own ratio on the input text (median 3.274 characters per `tokenCount` token over the 474 first attempts with counts, all three runs) is for prompt text, not answers. A line over the 34 turns (a turn's total minus its first attempt's total minus the turn's `tokenCount`, against the turn's answer characters) gives 2.570. It has 34 points, and the difference cancels the first answer only if the turn's transcript shows that answer in as many tokens as the first call generated. Both are in the sensitivity table below.

The choice of ratio cannot move a or b. Input tokens are total tokens minus answer characters / ratio, and output tokens are answer characters / ratio, so for any ratio the fit spans the same three columns (1, total tokens, answer characters) and gives the same a, b, R squared and fitted times. Only c and the prefix tokens move. Over the three ratios the bound goes from 0.82 to 0.84 s.

## Distributions over the selected attempts

| Quantity | Min | p10 | p25 | Median | p75 | p90 | Max | Mean |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| time, s | 1.086 | 1.354 | 1.467 | 1.642 | 1.818 | 2.074 | 3.284 | 1.682 |
| total tokens | 408.0 | 457.0 | 475.0 | 495.0 | 523.0 | 558.0 | 1020.0 | 509.1 |
| output tokens | 6.1 | 14.7 | 18.4 | 21.9 | 26.2 | 31.9 | 55.1 | 22.9 |
| input tokens | 362.0 | 437.2 | 451.4 | 471.1 | 500.3 | 531.9 | 997.9 | 486.2 |
| prefix share of input text | 0.5494 | 0.6029 | 0.6233 | 0.6507 | 0.6765 | 0.7059 | 0.9561 | 0.6551 |
| prefix tokens | 265.4 | 288.1 | 294.2 | 303.4 | 320.0 | 345.8 | 874.9 | 319.0 |

## Fit

time = a + b x input tokens + c x output tokens, by OLS over the 317 selected attempts. R squared 0.7560. The intervals are the 2.5th and 97.5th percentiles of 2,000 bootstrap resamples of the attempts, with replacement, seed 20261125 (`random.Random`, `choices`).

| Coefficient | Point | 95% interval, low | 95% interval, high |
| --- | --- | --- | --- |
| a, seconds | 0.022850 | -0.228904 | 0.165970 |
| b, seconds per input token | 0.001922 | 0.001653 | 0.002431 |
| c, seconds per output token | 0.031665 | 0.027401 | 0.035379 |

The input and output tokens are almost uncorrelated over these attempts (r = 0.063, a one-off check), so b and c are not traded against each other. a is far outside the data, since no attempt has fewer than 362 input tokens.

## Prefix token distribution

Prefix tokens are the input tokens times the share of the input text before `Examples:`. Over the 317 attempts: minimum 265.4, 10th percentile 288.1, quartiles 294.2, 303.4 and 320.0, 90th percentile 345.8, maximum 874.9, mean 319.0. The prefix is a median 65.1% of the input text (54.9% to 95.6%).

## Bound

| Quantity | Value |
| --- | --- |
| Upper end of b's 95% interval, s per token | 0.002431 |
| 90th percentile of prefix tokens | 345.8 |
| **Bound, s** | **0.8405** |
| Threshold, s | 0.3 |
| Bound under the threshold | no |

## Decision

The bound is 0.84 s, not under 0.3 s. The pre-registration's second branch applies: these results give the bound's size, and a live latency experiment gets its own pre-registration. Item 24 does not close on this analysis.

## Reported, deciding nothing

| Quantity | Value |
| --- | --- |
| R squared of the fit | 0.7560 |
| Median prefix tokens | 303.4 |
| b's point estimate x median prefix, s | 0.5831 |

### The same fit on all three runs

474 first attempts, the same ratio (3.7402) and seed. R squared 0.0236.

| Coefficient | Point | 95% interval, low | 95% interval, high |
| --- | --- | --- | --- |
| a, seconds | 1.580263 | 0.918487 | 2.274073 |
| b, seconds per input token | -0.000114 | -0.001131 | 0.000804 |
| c, seconds per output token | 0.033905 | 0.015490 | 0.054711 |

For reading only, this fit's b high times its 90th percentile of prefix tokens (345.7) would be 0.2779 s. With run 1 in, b's interval covers 0. Run 1 alone (sensitivity table below) has R squared 0.029 and a negative b, while runs 0 and 2 alone give b of 0.00185 and 0.00199. Run 1 holds the slow stretch of 66 case-runs that [session-retry-results.md](session-retry-results.md) describes, whose first attempts took a median 3.99 times as long as the same calls in the baseline. Those seconds do not follow the token counts, which is why the pre-registration left run 1 out. As far as these fits show, the under-0.3 s reading here comes from that noise flattening b, not from a lower time per token in runs 0 and 2.

### Time against input tokens, by decile (runs 0 and 2)

Attempts sorted by input tokens (ties by run, then case id); decile k (from 0) holds positions floor(k n / 10) to floor((k + 1) n / 10) - 1 of the n = 317.

| Decile | n | Input tokens, min | Input tokens, max | Input tokens, median | Time median, s | Time mean, s | Time p90, s |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | 31 | 362.0 | 436.9 | 430.0 | 1.449 | 1.546 | 2.244 |
| 2 | 32 | 437.1 | 446.8 | 440.5 | 1.507 | 1.537 | 1.762 |
| 3 | 32 | 446.9 | 456.9 | 451.3 | 1.607 | 1.601 | 1.854 |
| 4 | 31 | 457.1 | 464.3 | 462.3 | 1.497 | 1.515 | 1.729 |
| 5 | 32 | 464.3 | 471.0 | 467.6 | 1.615 | 1.634 | 2.028 |
| 6 | 32 | 471.1 | 480.3 | 476.4 | 1.588 | 1.662 | 1.861 |
| 7 | 31 | 480.9 | 492.0 | 486.5 | 1.702 | 1.724 | 1.958 |
| 8 | 32 | 493.3 | 509.6 | 500.2 | 1.660 | 1.753 | 2.274 |
| 9 | 32 | 509.6 | 531.4 | 518.7 | 1.775 | 1.759 | 2.007 |
| 10 | 32 | 532.7 | 997.9 | 562.9 | 2.001 | 2.082 | 2.499 |

The mean time rises from about 1.5 s in the first four deciles to 1.75 s in deciles 8 and 9 and 2.08 s in the last, which alone spans 533 to 998 input tokens. The time also depends on the output tokens, which this table does not hold fixed.

## Sensitivity checks, not registered

These decide nothing. `bound.py` prints them after the registered numbers.

| Ratio, characters per token | Where it comes from | b, s per token | b high | p90 prefix tokens | Bound, s |
| --- | --- | --- | --- | --- | --- |
| 3.740 | registered: first attempts of runs 0 and 2 | 0.001922 | 0.002431 | 345.8 | 0.8405 |
| 3.274 | median of the tokenizer's input text ratio, first attempts | 0.001922 | 0.002431 | 342.0 | 0.8312 |
| 2.570 | turns, total minus first total minus tokenCount, n = 34 | 0.001922 | 0.002431 | 337.2 | 0.8195 |

The fit on each run alone, point estimates, with the registered ratio:

| Run | n | a, s | b, s per input token | c, s per output token | R squared |
| --- | --- | --- | --- | --- | --- |
| 0 | 158 | 0.047959 | 0.001854 | 0.033261 | 0.7906 |
| 1 | 157 | 4.999401 | -0.004611 | 0.034918 | 0.0288 |
| 2 | 159 | 0.005037 | 0.001985 | 0.029866 | 0.7318 |

Resampling whole cases (160 cases, each drawn case bringing its attempts from both runs) instead of attempts, with the same seed: b's 95% interval is 0.001599 to 0.002656, and the bound 0.9185 s.

## Open points and how they were read

1. "A command" is read as the trace's `command` (after output cleanup) present and not empty. In this trace the first attempts without a command are exactly those without counts and without `rawCommand`, so a reading by `rawCommand` would select the same 317.
2. With no SDK output count in the trace, output tokens are answer characters / ratio, with the ratio set as above on the selected attempts only (not on run 1, whose token counts are fine but which the data section leaves out, and not on turns, which are not first attempts). The ratio stays fixed across the bootstrap resamples. It cannot move a or b (see above).
3. The input text is read as `instructions` followed directly by `prompt`, with nothing between. The builder's counter joins them with a blank line; with that join, the share moves by at most 0.0025 and the 90th percentile of prefix tokens from 345.8 to 345.2 (a one-off check).
4. `Examples:` is read as its first occurrence in the input text. `bound.py` asserts that in every selected attempt with examples it is the header of the example block: in the instructions, after a blank line, followed by a line break. A one-off listing over all 514 lines found the word once in the instructions of every line with examples, never in a prompt, and never in a line without examples. The share counts the blank line before the header as prefix.
5. Input tokens include the tokens the SDK adds (turn markers, the response schema) and, because output tokens count answer characters only, the JSON around the two answer fields: about 111 tokens per call by the ratio line's intercept. The definition spreads them over the prefix and the rest by the text's share, and this analysis does the same.
6. Python counts code points; Swift's `String.count` counts characters. Only `ctx-fix-010` (runs 0 and 2) has non-ASCII text: 3 code points of about 1,320, in the instructions. Every answer is ASCII.
7. The 90th percentile, the median and the ends of the bootstrap intervals use linear interpolation between order statistics (position q (n - 1), numpy's default). "The upper end of b's interval" is the 97.5th percentile of the 2,000 bootstrap values of b.
8. The pre-registration resamples attempts, and so does the registered interval. Runs 0 and 2 hold the same 160 cases, so attempts come in pairs. Resampling cases instead widens b's interval and raises the bound to 0.92 s (sensitivity checks).
9. "The same fit on all three runs" is read as the same selection rule without the run filter (474 attempts), with the registered ratio and seed.
10. 4 of the 514 lines have a `tokenCount` equal to their text's characters / 3, rounded up, the counter's fallback: `network-001` run 1, `network-011` runs 1 and 2, `ctx-environment-011` run 1. In the other runs the same cases are 1 to 4 tokens below that value, so these look like real counts of text that runs about 3 characters per token. Only `network-011` run 2 is selected, and `tokenCount` enters only the ratio line, as 1 of its 317 points.
11. Every call reported `cachedTokenCount` 0, so this run shows no reuse of an earlier call's prefix by the SDK.

## Cross-checks

A one-off script with numpy 2.4.4, which `python3 -I` could import, recomputed the ratio, the point fit and the percentiles of prefix tokens; they agree with `bound.py` to at least 12 significant digits. A bootstrap with numpy's own generator (seed 1, 2,000 resamples of the attempts) gave b's interval 0.001653 to 0.002433, against 0.001653 to 0.002431.

## Commands run

All from this session, each once unless noted, every one exit 0 unless noted. Paths are given relative to the main checkout or the worktree.

- `shasum -a 256` of the pre-registration and the trace, three times (at the start, at 23:51:45 before the first computation, and after this file was written); `git -C .worktrees/prewarm status --short --branch` and `log -1 --oneline`.
- `ls`, `cat -n`, `sed -n`, `grep -n` and `grep -rn` over `Sources/WindfallCLI/Eval`, `Sources/WindfallModel` and `Evals/experiments` in the worktree, to read the trace format, the prompt layout and the session-retry results.
- `wc -l` of the trace, and read-only `python3 -I -c` listings of its field counts, of the run file's config and of the `tokenCount` of three cases.
- One command that listed `Evals/experiments` and `Evals/runs/session-retry` in the worktree and imported numpy: the `ls` of `Evals/runs/session-retry` exited 1 (no such folder in the worktree; the run file is under `Evals/experiments/runs/session-retry`).
- `python3 -I --version`, `date` before the first computation and around the final run, and `mkdir -p` of a scratch folder outside the repository.
- A last `git -C .worktrees/prewarm status --short` to check that this session added only `prewarm-bound/bound.py` and this file.
- Two one-off scripts in that scratch folder, `python3 -I explore.py` and `python3 -I explore2.py`, which printed field checks and the ratio lines.
- `python3 -I bound.py`, three times from the main checkout's root. The second run, after the per-run table was added to the sensitivity checks, differed from the first only by that table (`diff` exited 1, showing only those lines). The third, final run gave the same bytes as the second (`cmp` exited 0).
- `python3 -I check.py`, a one-off script in the scratch folder with numpy, for the cross-checks and the checks marked one-off above.
- `shasum -a 256` of `bound.py` and of its final output.
- A `python3 -I -` script that took the bold labels off the open points in this file, and `grep -n` checks of this file for bold list labels, dashes, curly quotes and home folder paths. The first two checks found nothing (exit 1); the third matched only ordinary words (exit 0).

## Independent recomputation

A second assigned session recomputed every number in this file on 2026-11-26, in the same worktree at 915ab2e, as the pre-registration's last line asks. It made no model call and ran no eval, no build and no test. It wrote no product code, recipe, prompt, rule, test or check, changed no number above, and made no commit. As the assigned measurement session it read the per-attempt contents of the trace, measure-slice cases included; this section names case ids and numbers only. It did not open `Evals/test.jsonl`, `Evals/injection.jsonl`, `Evals/suites/known-bad/heldout.jsonl`, a golden data file or `~/.windfall`.

The outcome: **it agrees.** Every number above is reproduced exactly under the readings this file states. The only differences come from two choices the pre-registration leaves open, the join of the input text and the bootstrap resampler, and neither comes near the decision. The bound stays at 0.84 s, not under 0.3 s, so item 24 does not close and a live latency experiment gets its own pre-registration.

### How

The session read the pre-registration, the trace's fields and the Swift sources first. Then it wrote its own script (numpy 2.4.4, Python 3.14.5, `python3 -I`, in a scratch folder outside the repository) from the pre-registration's definitions alone. It did not read `bound.py` or this file until that script had printed the bound. Its own readings of the open points, made before it saw them here:

- Selection: first attempts of runs 0 and 2 with `command` present and `totalTokenCount` present. The same 317 attempts, and 474 over all three runs.
- Output tokens: the trace has no output count, so the answer's characters (`rawCommand` plus `rawExplanation`) divided by a ratio. The ratio came from an OLS line of `totalTokenCount` minus `tokenCount` on the answer's characters over the 317 attempts, 1 / slope. This is the method this file uses, found independently.
- Input text: `instructions + "\n\n" + prompt`, the join the builder's counter uses. This file puts nothing between them (open point 3).
- The prefix ends at the first `Examples:`. With no example block, the share is the length of `instructions` over the length of the input text.
- Percentiles by numpy's default linear rule. Bootstrap: numpy `default_rng(20261126)`, 2,000 resamples of the attempts with `integers`, refitted with `numpy.linalg.lstsq`, then the 2.5th and 97.5th percentiles.
- Deciles: `numpy.array_split` of the attempts sorted by input tokens.

After that it read this file and `bound.py`. A second script of its own (numpy, importing nothing from `bound.py`) recomputed every remaining number under the readings this file states. It also ran this file's resampler (`random.Random(20261125).choices`) with numpy's least squares, to check the printed interval ends without `bound.py`'s solver. Last, it ran `bound.py` once, writing to the scratch folder. The two scripts hash to `bba0e04a4a6251ba7cfce55159689ce29022d32cf72619338befe9a3a7229465` (`recompute.py`) and `26ae029e674f7e92720f2ea542b39b611322f6dc22a3a675c720207745c63fe5` (`compare.py`). They are not in the repository.

### Hashes and trace fields

- The pre-registration hashed to `dd65d391b55ae33fc23de35742f9f37b2db7e76a7e027780c93dd41f7d0961ff` and the trace to `caf596c969cdd61a2356ef3e5660e77d477db4a324616275614a3d61662aa757` before the first computation, inside both scripts at their start and end, and after this section was written.
- `bound.py` hashes to `a73dd920735c8353654fcf8f457094e519120a2d1e31b7b00ebccf715ed674b8`, as recorded. Rerun here with Python 3.14.5 from the main checkout's root, its output hashes to `0a8f87cdc5baea1981051d0f49079d8d3f854b9648a92179b811bb98e5fd6f22`, the recorded value. So a third run gave the same bytes. It took about 7 s here, not about 4 s. The times in "Hashes" and the list in "Commands run" could not be checked.
- Git ignores the trace (`.gitignore`, `Evals/runs/`). The run file is committed as `Evals/experiments/runs/session-retry/20261125-224452-4a256c1-dirty-session-retry.json` and names this trace. Its config has `untrustedInPrompt` and `exampleChoice` off and `sessionRetry` on. `session-retry-results.md` records the slow stretch of 66 case-runs in run 1, at a median 3.99 times the baseline.
- The claims in "What the trace fields mean" agree with the sources read here: `AttemptRecord.swift` (`stages.generate` is the call's `seconds` plus `failedTurnSeconds`), `EvalStages.swift` (`EvalResponder.make` and the usage fields), `CommandSession.swift` (`SessionUsage` keeps the cached input count and the total, and reads the input total only to test it is above 0), `SessionModel.swift` (`respond(to:generating:options:)` for a `CommandDraft`), `OnDeviceGenerator.swift` (greedy sampling, 300-token cap, `requireAvailable()`), `OnDeviceGenerator+Session.swift` (a turn's `tokenCount` counts the feedback alone), `TokenCounting.swift`, `PromptBuilder.swift` and `PromptText.swift`.
- They also agree with the trace. No field holds an output count. `cachedTokenCount` is 0 in all 508 lines with counts. `totalTokenCount` equals `sessionTotalTokenCount` in 474 of the 474 first attempts with counts. Over all 514 lines, `Examples:` appears once in the instructions of every line with examples, never in a prompt and never in a line without examples, and in every selected attempt it follows a blank line and ends its line. The selection table, the three attempts left out (which also lack `rawCommand`) and the two without an example block are as stated. No selected command is empty.
- Open point 10 holds: the four first attempts whose `tokenCount` equals the characters / 3, rounded up, are `ctx-environment-011` run 1, `network-001` run 1 and `network-011` runs 1 and 2, and no turn has one. Open point 6 holds too, and a little more: the 3 non-ASCII code points of `ctx-fix-010` are quotation marks, one code point each and all in the prefix, so Swift's and Python's counts agree on them.

### What agrees exactly

Under this file's readings, each of these matches to every printed digit:

- The ratio line: intercept 111.50, slope 0.2674, standard error 0.0113, R squared 0.6394, residual SD 5.61, ratio 3.7402.
- The point fit, a 0.022850, b 0.001922, c 0.031665, R squared 0.7560. The all-runs point fit, 1.580263, -0.000114, 0.033905, R squared 0.0236, and its p90 prefix of 345.7. The three per-run fits.
- Every cell of the distribution table, r = 0.063 between input and output tokens, and the middle 80% of input tokens (437.2 to 531.9).
- The bound's inputs, 0.002431 and 345.8, the bound 0.8405 s, the median prefix 303.4 and b x median 0.5831 s.
- The other ratios (3.274 over 474 first attempts, and 2.570 from 34 turns) and every row of the sensitivity table.
- Every cell of the decile table, by this file's rule.
- With this file's resampler and numpy's least squares, every interval end printed above: the registered fit, the all-runs fit (reading 0.2779 s), the three ratios, and case resampling (0.001599 to 0.002656, bound 0.9185 s). The numpy seed 1 check in "Cross-checks" also reproduces: 0.001653 to 0.002433.

### Differences

1. The join of the input text. With a blank line between `instructions` and `prompt` (this session's first reading), the prefix share is 0.5486, 0.6497 and 0.9536 (min, median, max) against 0.5494, 0.6507 and 0.9561. Prefix tokens are 264.98 (min), 302.9 (median), 345.2 (p90) and 874.4 (max) against 265.4, 303.4, 345.8 and 874.9, and b x median prefix is 0.5821 s against 0.5831 s. The largest share change is 0.00247. Open point 3 already reports this check (at most 0.0025, p90 345.2), and with nothing between, every one of these numbers agrees. The pre-registration's "followed by" allows either reading.
2. The bootstrap ends, from another resampler. With numpy seed 20261126 the intervals are a -0.220069 to 0.166338, b 0.001657 to 0.002447 and c 0.027432 to 0.035317, against -0.228904 to 0.165970, 0.001653 to 0.002431 and 0.027401 to 0.035379. b's upper end is 0.000016 higher (0.7%). The bound is 0.8446 s with this session's own readings and 0.8461 s with this file's join, against 0.8405 s. Over 200 numpy seeds b's upper end ran from 0.002364 to 0.002468 (SD 0.000019), and the bound from 0.8175 to 0.8534 s. With 100,000 resamples b's upper end is 0.002426, a bound of 0.84 s.
3. The all-runs fit, from the same resampler. Intervals a 0.961766 to 2.282729, b -0.001109 to 0.000770 and c 0.016145 to 0.054080, against 0.918487 to 2.274073, -0.001131 to 0.000804 and 0.015490 to 0.054711. The reading b high x p90 prefix is 0.2657 s with the blank-line join and 0.2661 s with this file's, against 0.2779 s. Over 200 numpy seeds it ran from 0.2396 to 0.2897 s, under 0.3 s every time. It decides nothing.
4. The decile groups. `numpy.array_split` makes the first seven groups 32 attempts and the last three 31, where this file's rule spreads the 31s. The edges move by an attempt or so (the first decile is 362.0 to 437.1, median time 1.449 s, mean 1.549 s, against 362.0 to 436.9, 1.449 s and 1.546 s), and the pattern is the same: about 1.5 s in the first four deciles and about 2.0 to 2.1 s in the last.
5. Case resampling with numpy: b 0.001591 to 0.002652 and a bound of 0.9170 s, against 0.001599 to 0.002656 and 0.9185 s. On wording: 3 of the 160 cases bring one attempt, not two, since one of their attempts is left out, so not every drawn case brings "its attempts from both runs". The resample itself is right.

### Could the decision change?

No. For the bound to fall under 0.3 s, b's upper end would have to be at most 0.000868 s per token (0.3 / 345.8). That is about half of b's lower end in every interval computed here (0.00159 to 0.00166), and 0.002431 sits about 80 times the SD of the upper end across resampler seeds above it. No bootstrap resampler, seed, join or ratio tried here gives a bound under 0.81 s. Normal-theory intervals give 0.75 s (classical OLS, upper end 0.002174) and 0.79 s (HC0 sandwich standard errors, 0.002273), also far above 0.3 s.

### Commands run by this session

Each exited 0 unless noted. Paths are relative to the main checkout or the worktree.

- `shasum -a 256` of the trace and the pre-registration, at the start, and of both again at the end; `git -C .worktrees/prewarm status --short` and `log --oneline -3`; `ls -la` and `mkdir -p` of the scratch folder.
- `cat` of the worktree's `AGENTS.md` (by the Read tool) and of the pre-registration; `ls -la` of `Evals/experiments/prewarm-bound/`.
- Read-only `python3 -I -c` listings of the trace's keys, field counts, retry turns and ratio lines, and a numpy import check.
- `grep -rn`, `grep -n` and `sed -n` over `Sources/WindfallModel`, `Sources/WindfallCLI/Eval`, `Sources/WindfallCLI/LabTokens.swift` and `session-retry-results.md` in the worktree.
- `git check-ignore -v` of the trace (in the main checkout) and of `bound.py`'s `__pycache__` (in the worktree); `git ls-files` with `grep` for the run file in both; `python3 -I -c` reads of the run file's trace name and config.
- `python3 -I recompute.py`, then, after reading this file and `bound.py` (by `cat -n`), `shasum -a 256` of `bound.py`, `python3 -I -B compare.py`, and `python3 -I -B bound.py` from the main checkout's root, writing to the scratch folder, then `shasum -a 256` of that output and `git status --short` of the main checkout (clean).
- `python3 -I --version`, `python3 -I -c` arithmetic and a Unicode category check of the non-ASCII code points, and `shasum -a 256` of the two scripts and their outputs.
- After writing this section: `shasum -a 256` of the pre-registration and the trace, `git -C .worktrees/prewarm status --short`, and `grep -n` checks of this file for dashes, curly quotes and home folder paths.
