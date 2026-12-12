# Pre-registration: is a prewarmed prefix reused? (roadmap item 24, second part)

Written on 2026-11-29 at 425e115, before any code for it exists. The results file records the SHA-256 of this file before the first model call and after the last. Any change after that is a deviation listed there.

## Question

[prewarm-bound.md](prewarm-bound.md) found that reading the part of the prompt known before the request takes about 0.58 s, with an upper bound of 0.84 s. A prefix prewarm could save that only if the system model keeps what `LanguageModelSession.prewarm` reads and uses it in the next `respond` call of that session. No call so far has reported a cached token. This probe asks whether it does.

It measures latency only. It changes no product code and no prompt windfall sends.

## Probe

A standalone Swift program, `prefix-reuse/probe.swift`, in one process with made-up requests and folders. It reads no eval file. Each call opens a fresh session on `SystemLanguageModel.default` whose instructions are windfall's command role and a context block, about 300 tokens. Examples and the request go in the prompt, as a prefix prewarm would need. The schema is windfall's, `command` then `explanation`, with greedy sampling and at most 300 response tokens.

| Arm | Before the call |
|---|---|
| A, none | the session waits 2 s |
| B, prewarm | `prewarm(promptPrefix: nil)`, then the session waits 2 s |
| C, control | `prewarm(promptPrefix:)` with the whole prompt, then the session waits 2 s |

There are 30 items, each run once per arm. The order of the arms rotates from item to item, so each arm comes first, second and third 10 times. Every call has its own folder name and file names, built from a tag of fixed length that no other call uses, placed at the start of the context block. So no call can profit from an earlier call's context. The role text is the same in every call, and any reuse of it across sessions helps all arms alike. Three warm-up calls come first and are not recorded.

Each record holds the item, the arm, the time from the `respond` call to the first streamed snapshot (TTFT), the total time, the input and cached token counts the SDK reports, the load average, and any error. It holds no answer text.

## Decision rule

An item counts when all three of its calls gave a snapshot. With fewer than 24 items, the probe decides nothing.

- **Reused** when the median of A minus B in TTFT is at least 0.3 s, and an exact two-sided sign test on A minus B gives p < 0.05 in favour of B. Then a prefix prewarm is worth a design, which is the owner's decision.
- **Not shown** otherwise. Item 24 closes, and the results say what the control showed: when C beats A by the same two conditions, the probe can see reuse and prewarming instructions alone does not give enough; when it does not, the probe found no reuse of any kind.

A cached token count above 0 is reported and decides nothing on its own.

## Run

One run, live, on an otherwise idle Mac, after the owner's go-ahead. If the one-minute load average is above 8 at the start, the run waits. If another windfall process, a Swift build or a Swift test runs during it, the run is repeated once and both are reported.

## Not allowed

- Changing the arms, the items, the thresholds or this file after the first model call, other than as a listed deviation.
- Dropping an item for any reason other than the rule above.
- Any model call before the owner's go-ahead.
