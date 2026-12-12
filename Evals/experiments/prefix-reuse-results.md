# Results: is a prewarmed prefix reused? (roadmap item 24, second part)

The pre-registration is [prefix-reuse.md](prefix-reuse.md), SHA-256 `8b09e14f48ebfab4c66c4518eb7b79a8c7df0e489da54f921513ea349d1bc468` before the first model call and after the last. One live run on 2026-11-29, 21:00:36 to 21:07:11, after the owner's go-ahead. The records are in [prefix-reuse/records.jsonl](prefix-reuse/records.jsonl), and `python3 -I prefix-reuse/analyze.py prefix-reuse/records.jsonl` prints the decision. The orchestrating session wrote the probe, ran it and wrote this file; no second session reviewed the code or recomputed the numbers. A second short script in the same session gave the same medians and sign tests.

## Result

**Not shown, by the registered rule, so item 24 closes.** The model does reuse a prewarmed prefix, but the gain misses the 0.3 s threshold by 0.026 s.

| Arm | Median TTFT | Against A | Faster in | Sign test p | Both conditions hold |
|---|---|---|---|---|---|
| A, none | 1.827 s | | | | |
| B, instructions prewarmed | 1.553 s | 0.274 s less | 30 of 30 | 1.9e-09 | no: the median is under 0.3 s |
| C, whole prompt prewarmed | 1.435 s | 0.393 s less | 29 of 30 | 5.8e-08 | yes |

"Against A" is the median of the paired differences. All 30 items counted. Total time, which the rule does not use, fell by 0.221 s with B and 0.348 s with C, over the items whose three calls finished.

The SDK reported cached tokens for B (354 to 371 of about 560 to 578 input tokens) and C (467 to 484 in most calls), and 0 for A. So `cachedTokenCount` does report reuse on this model, and the 0 that the session-retry run recorded on every turn means no reuse was reported there, rather than a count the SDK never fills.

B saved 0.274 s for about 360 cached tokens, 0.76 ms per token. `prewarm-bound.md` fitted about 1.9 ms per input token across cases, so its 0.84 s bound was well above what a prewarm saves here.

## Notes

- Three calls ended with a `LanguageModelError` after their first snapshot. They have a TTFT, so their items count under the registered rule. The records keep only the error's type.
- The load was 6.93 at the start and reached 35.6 during the run. The registered repeat applies to windfall and Swift processes, and the log, sampled every 5 s, saw none. So the run was not repeated.
- The counts the rule does not ask for, as printed:

```text
[(10, 'A', None), (21, 'B', None), (29, 'C', None)]
calls at load>8: 37 items [4, 5, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24]
load<=8 16 A-B 0.2741 A-C 0.389
no-error items 27 A-B 0.2583 A-C 0.3856
```

- The probe's instructions are made up and its prefix of about 360 cached tokens is a little longer than the 303-token median of `prewarm-bound.md`, so windfall's own gain would likely be smaller.
