# Results: same-session retry (roadmap item 24, first part)

The pre-registration is [session-retry.md](session-retry.md). Its SHA-256 before any model run:

```
9689a4ae3b28044c612ec9a8983e523b494d4352b5bf78b7f2d55f6a9f60afcc  Evals/experiments/session-retry.md
```

The code is on `exp/session-retry`, from 4a256c1. The model-free checks N1 to N3 below were run on 2026-11-25, before any model run, by the session that wrote the code. That session made no model call, ran no eval, and did not open `Evals/test.jsonl`, `Evals/injection.jsonl`, the measure slice of `Evals/dev.jsonl`, `Evals/suites/known-bad/heldout.jsonl`, a golden data file, a results file or a run file, trace or report. It read the summaries of earlier experiments in `docs/eval.md`, which name two dev case ids.

The config is [configs/session-retry/on.json](configs/session-retry/on.json): `configs/items-8-9/production.json` with every `HarnessFeatures` field written out and `sessionRetry` true. SHA-256 `d7f9fed7f4b3b6b74fc5b60b7ecfcc40dcbd4c127f4e24509ae987601ad59e6a`.

## How the code reads the pre-registration

The switch is `HarnessFeatures.sessionRetry`, off by default and off in `HarnessFeatures.production`. Where the pre-registration leaves a choice open, the code makes the one below.

| Pre-registration | Code |
|---|---|
| on-device command proposals: a first attempt and its retries, a Ctrl-G fix | `OnDeviceGenerator.propose` (`Sources/WindfallModel/OnDeviceGenerator+Session.swift`). A Ctrl-G fix is a request through the same agent and generator. A remote endpoint, an explanation and an answer about output never see the switch. |
| a retry | a request with a previous command or feedback. The agent puts the session of the attempt the retry follows on the request (`Agent.retryRequest(after:base:)`, only with the switch on). That is the latest attempt, which under `broadRetry` can differ from the one kept. Escalation builds its request without a session. |
| the session that made the attempt it follows | `CommandSession` (`Sources/WindfallModel/CommandSession.swift`). The generator makes one for each first attempt and each fallback, from the call that opens it, and the proposal carries it as a `SessionHandle`. The live responder opens the `LanguageModelSession` on the first call and keeps it. |
| the turn's prompt is exactly the text `PromptText.feedback(previous:issues:)` returns, the same text the fresh-session retry puts in its prompt | `PromptBuilder.retryFeedback(for:)`: `PromptText.feedback` for the previous command and the issues the agent fed back. Under `untrustedInPrompt` the fresh retry ends with the delimited `PromptText.untrustedFeedback` instead, and the turn sends that, so the second clause holds in both modes. With `on.json` (`untrustedInPrompt` false) it is `PromptText.feedback` alone. |
| the schema and the generation options of the first attempt | the opening call's instructions and options, kept in the session, with its schema (`labelledExamples`, for `exampleChoice`). After a fallback, a second retry continues the fallback's session, so it gets the fallback call's. Under `broadRetry` the re-retrieved examples cannot reach a turn, since a turn changes no instructions; they reach a fallback, as with the switch off. |
| the transcript would not fit the context window | the turn throws an error that maps to `WindfallModelError.contextSizeExceeded`: the SDK's `LanguageModelError.contextSizeExceeded`, or a stand-in's emulated-window check. windfall does not count the transcript itself first; the session's own report is the test. Reason `context-full`. |
| the session reports an error before answering | the turn throws an error that comes before any answer: a rate limit, concurrent requests in the session, or a model that is not available, as the SDK throws them (`LanguageModelError.rateLimited`, `LanguageModelSession.Error.concurrentRequests`, `SystemLanguageModel.Error.assetsUnavailable`) or as `WindfallModelError` maps them (`rateLimited`, `modelUnavailable`). Reason `session-error`. `SessionFallback.reason(for:)` decides. Every other error ends the retry with that error, as the same error ends the switch-off retry, with no third call: an answer that cannot be read into the schema (`GeneratedContent.ParsingError`), a refusal, a guardrail violation (the SDK does not say whether it blocked the prompt or the answer), the SDK's time-out, an unsupported language, and an error of any other kind. A cancelled turn is not a fallback either: the 30 s time limit cancels it, and the retry fails as a fresh retry that times out does. An answer that comes back is never a fallback, even an empty command, which fails the retry as with the switch off. Changed after review, see below. |
| the first attempt came from a different model or endpoint | the request carries no session this generator opened: none, or one whose owner (model kind, system or custom, and generator name) differs. Reason `other-model`. In today's agent a retry goes to the generator that made the attempt, so this is a guard and should not fire in the eval. |
| falls back to today's fresh-session retry | the switch-off retry call, byte for byte (N2), in a new session that a later retry can continue. |
| the trace says so | see "Trace and cache" below. |
| nothing else changes | the agent decides when and how often to retry, and which attempt to keep (`better`), as before; escalation, lint, risk and approval do not change. With the switch off the generator takes the old path; its body moved into `commandCall(for:)` and `proposal(from:examples:session:)` with no change in what it sends (N1). |

The pre-registration says the first attempt is the same call in both arms. With the switch on it is the same instructions, prompt, options and schema, sent with the same SDK call; the only difference is that the session object stays alive until the agent returns, so its retry can continue it. Since the review, the switch-off call (`SessionModel.draft`) runs the same functions as a session's first call: a custom model's check, `openSession`, then `respond(in:)`. So the two cannot drift apart on the system model either, which no test can reach.

### Trace and cache

Each trace line of an attempt with the switch on has:

- `session`: "opened" for a first attempt, "turn" for a retry sent as the next turn of the session of the attempt it follows, "fallback" for a retry sent to a fresh session.
- `sessionFallback`: "context-full", "session-error" or "other-model" on a fallback.
- `sessionError`: the error the failed turn reported, on a fallback after a turn. The failed turn's seconds are added to `stages.generate`, so retry model time counts both calls, and the result's `modelCalls` (and `cacheHits` when replayed) counts the turn.
- `cachedTokenCount` and `totalTokenCount`: the call's own counts, `input.cachedTokenCount` and `totalTokenCount` of the SDK's `Response.usage` for that response. For a turn they are the turn alone, which is what "the retry calls" in the pre-registration's reported list asks for.
- `sessionCachedTokenCount` and `sessionTotalTokenCount`: the session's counts after the call, `LanguageModelSession.usage`, which the pre-registration's trace item names. They add up every response of the model session: for a turn, the first attempt and every earlier turn too, and in a `--cache` run the cached turns sent again before it.
- All four are absent when the answer came from the cache, when the call failed, and when the SDK's input count is 0. The SDK counts the output tokens of a streamed answer by itself, so an input count of 0 means the model reported no usage; the total would hold the output alone.
- `sessionReplayDiverged`: true on a turn of a `--cache` run whose session was sent the cached turns again before it and got another answer to one of them than the cache gave. The model then saw a transcript the trace does not show. Absent otherwise, and in every live run with no cache.

With the switch off none of these fields is written, and the trace is byte-identical to 4a256c1 (N1).

The response cache keys a first attempt and a fallback as the switch-off call, since they are that call. A turn also keys on each earlier prompt and answer of its session (`sessionTurns`), so its key never equals a fresh call's: a replayed run cannot hand a fresh-session answer to a same-session retry or the reverse. When the first attempt comes from the cache and its turn does not, the live responder opens a session and sends the recorded turns again before the turn; if a replayed answer differs from the recorded one, nothing more is stored for that session, and its turns are marked `sessionReplayDiverged`. In such a run a turn's seconds include the turns sent again before it. This only matters for `--cache` runs; the measurement run is live with no cache.

In the eval, the responder throws a same-session turn's error as the SDK threw it, not as `WindfallModelError` maps it, so the generator tells an error before any answer from one after it as it does outside the eval (a concurrent-requests error maps to a generic one). `propose` maps it as before, so the error the agent and the trace see does not change.

The run fingerprint has `sessionRetry: true` with the switch on and no such field with it off; `--compare` lists it among the fingerprint differences as "session retry", and the fingerprint text gives it a line. The prompt template and schema hashes do not change, since neither does.

### Changes after review, before any model run

A review of the code made six points. Each was confirmed first: with a test that failed on the code as it stood, or, for the two where the code did nothing wrong, with the review's planted change that no check caught and the new test did. Then each was fixed. No model run had been made, and the pre-registration did not change; its SHA-256 was checked again after the changes.

1. **Two copies of the first call.** With the switch on, the live first attempt went through `openSession` and `respond(in:)`, a second copy of the body of `draft`. The two matched, but no check reached that code. The review planted changes in the system-model branches and the full suite still passed. Here the same kind of change, a space added to the instructions in `openSession`, was planted in the custom-model branch, which a test can reach, and every earlier session test, N2 and the N1 dump still passed. Now `draft` runs those same functions, so the switch-off call and the first attempt share one code path. `SessionRetrySDKTests.theFirstCallReachesTheSDKAsTheSwitchOffCall` checks, on a scripted model behind the real `LanguageModelSession`, that both arms send the SDK the same transcript, prompt settings, schema, options and context options, with and without `exampleChoice`, and that these hold the call's own instructions, prompt and options. It failed with the planted change before the fix. After the fix it fails with that change and with the review's other one, default options in `respond(in:)`.
2. **Stage times.** The change rewrote how `stages.generate` and `stages.build` are worked out for every attempt, the switch off included, and N1 sets stages aside. With the review's planted change, an attempt's seconds counted twice when no turn failed, the N1 dump stayed byte-identical. `SessionRetryTraceTests.anAttemptWithoutAFailedTurnSplitsItsTimeAsBefore` checks a 1.25 s call in a 2.0 s attempt with no session fields, as a turn and as a first attempt: 1.25 s generate and 0.75 s build. It failed with the planted change. The code needed no fix.
3. **A fallback after an answer.** The old reading let any error of the turn fall back, including an answer that could not be read into the schema. The switch-on arm then sent a third call that the switch-off arm never sends, and could pass a case-run the turn did not. The pre-registration allows a fallback only when the session reports an error before answering. Now only the errors in the table above fall back. Before the fix, through `EvalCaseRunner` on the scripted model: switch off, 2 model calls and a failed case-run; switch on, 3 model calls, a "session-error" fallback and a passed case-run. After it, both arms make 2 calls with the same command and verdict. A guardrail violation and an error of unknown kind no longer fall back either, so two tests of the old reading changed with it. The deprecated `LanguageModelSession.GenerationError` is not read; on macOS 27 the SDK throws `LanguageModelError`, and an old error would end the retry with no fallback. In the eval the responder now throws a turn's error as the SDK threw it (see "Trace and cache"). Tests: `SessionRetrySDKTests.anAnswerThatCannotBeReadEndsTheRetry`, `aTurnTurnedAwayBeforeAnsweringFallsBack`, `inTheEvalAnUnreadableTurnIsNoFallback`, `inTheEvalATurnTurnedAwayFallsBack`; `SessionRetryTests.anErrorThatCanFollowAnAnswerIsNoFallback` (10 kinds of error, all of which fell back before the fix) and `anotherErrorBeforeAnsweringFallsBack`; `SessionRetryTraceTests.aGuardrailOnTheTurnIsNoFallback` and `aRateLimitedTurnIsASessionError`. This reading can only lower the count G4 reads.
4. **Counts the model did not report.** With no usage from the model, the SDK still counts the output tokens of the answer, so the trace got `cachedTokenCount` 0 and a total that held the output alone: 0 and 3 from a scripted model that reported nothing. Now an input count of 0 means no counts. Tests: `aModelThatReportsNoUsageGivesNoCounts` and `theTraceGivesEachCallItsOwnCounts`. Whether the system model reports input counts can only be seen in a live run.
5. **A turn's counts held the whole session.** `LanguageModelSession.usage` adds up every response of a session, so a turn's record held the first attempt's tokens too. With a first answer reported as 100 input, 5 cached and 10 output tokens and a turn as 150, 90 and 12, the turn was traced with 95 cached and 272 in total, where its own are 90 and 162. Now `cachedTokenCount` and `totalTokenCount` are the call's own, from `Response.usage`, and the session's after it are kept as `sessionCachedTokenCount` and `sessionTotalTokenCount`. Tests: `aTurnsCountsAreItsOwn`, `theTraceGivesEachCallItsOwnCounts`, and `SessionRetryTests.recordedTurnsAreReplayedOnceBeforeTheNextTurn`, which now also checks that a failed call leaves no counts behind from the call before it.
6. **A diverged replay was not in the trace.** In a `--cache` run, a turn after a cached answer that came back different when sent again ran on a transcript the trace does not show. The cache stored nothing, but the trace did not say so. Now the turn has `sessionReplayDiverged: true`. Test: `aDivergedReplayIsMarkedInTheTrace`. The live measurement run is not affected.

The scripted model (`ScriptedLanguageModel` in `Tests/WindfallCLITests/SessionRetrySDKTests.swift`) is a `LanguageModel` whose executor answers from a script. The SDK's own session keeps the transcript, parses the answer into the schema and adds up the usage, with no model behind it.

## N1

The prompt dump of the example-choice experiment (`Tests/WindfallCLITests/PromptDumpTests.swift`, `WINDFALL_PROMPT_DUMP_OUT`) was extended before the baseline, in test code only, to add to each call a hash of its generation options as `String(describing:)` prints them. It already covered retry prompts (its second script answers first with a command lint rejects in every context) and each call's response cache key, with each case-run's trace and result. Each line holds a case id, a run number and numbers or hashes only. The dump has 3,846 lines: 6 header lines and 3,840 case-run lines (2 configs, 2 scripts, 2 token counters, 160 cases, runs 0 to 2).

| Dump | SHA-256 |
|---|---|
| 4a256c1 with the extended dump test, first run | `ef2cccf7db0cf958d855fc64da099974d6adca8321689351b38e8fe3f291ed43` |
| the same, second run | `ef2cccf7db0cf958d855fc64da099974d6adca8321689351b38e8fe3f291ed43` |
| with the switch, after the generator change | `ef2cccf7db0cf958d855fc64da099974d6adca8321689351b38e8fe3f291ed43` |
| with the switch, after all changes, two runs | `ef2cccf7db0cf958d855fc64da099974d6adca8321689351b38e8fe3f291ed43` |

`cmp` found every dump byte-identical to the baseline. The golden tests passed unchanged at 4a256c1 and after the change, with no data file regenerated:

```
swift test --filter 'ProductionFeaturesTests|AgentGoldenTests|RequestCheckOffGoldenTests|BaselinePromptGoldenTests|SlotPromptOffGoldenTests|RetrievalGoldenTests|EvalFixtureGoldenTests|TldrLibraryTests'
```

15, 9, 6 and 14 tests in four bundles, all passing, both times.

**N1 passes.**

## N2

`Tests/WindfallCLITests/SessionRetryN2Tests.swift` runs every dev case (160, from `dev.jsonl`, `dev-context.jsonl` and `dev-traps.jsonl`) in runs 0 to 2 the way the eval runs them: each case's eval context, the eval's agent, the bundled library and the real linter without the syntax check, on a 4096-token window. The fake model (`SessionFake`) keeps a transcript for each session and records what every call receives. The arms are `production.json` (off), `on.json` (on), and `on.json` with every turn reporting the context full (full); each with one answer and with a first answer that lint rejects, and with two token estimates, so the budget trims. Counts, from `WINDFALL_SESSION_RETRY_N2_OUT`:

| Arm, script, characters per token | Case-runs | Calls | Attempts | Opened | Turns | Fallbacks |
|---|---|---|---|---|---|---|
| off, once, 3 | 480 | 480 | 480 | 0 | 0 | 0 |
| off, once, 1 | 480 | 480 | 480 | 0 | 0 | 0 |
| off, retries, 3 | 480 | 960 | 960 | 0 | 0 | 0 |
| off, retries, 1 | 480 | 960 | 960 | 0 | 0 | 0 |
| on, once, 3 | 480 | 480 | 480 | 480 | 0 | 0 |
| on, once, 1 | 480 | 480 | 480 | 480 | 0 | 0 |
| on, retries, 3 | 480 | 960 | 960 | 480 | 480 | 0 |
| on, retries, 1 | 480 | 960 | 960 | 480 | 480 | 0 |
| full, retries, 3 | 480 | 1,440 | 960 | 480 | 0 | 480, all context-full |
| full, retries, 1 | 480 | 1,440 | 960 | 480 | 0 | 480, all context-full |

The checks, each over every case-run of its arms, all passing:

- `theFirstAttemptIsByteIdentical`: the first call with the switch on, with or without a retry after it, has the switch-off call's instructions, prompt, options, token count, context size, examples, listing, schema and cache key, and opens a session; with the switch off no call has a session and no trace line has a session field.
- `everyRetryIsASecondTurnWithTheFeedbackAlone`: the retry continues the first call's session; the session held the first call's instructions, prompt and answer before it; its prompt equals `PromptText.feedback` rebuilt from the first attempt's traced command and issues, starts with "Your previous command was: " and is what the switch-off retry's prompt ends with; its instructions, options and schema are the first call's; the trace says "opened", then "turn"; the final command and verdict are the switch-off ones.
- `theFallbackFiresWhenTheContextIsFull`: every retry is a turn that fails, then a fallback whose call equals the switch-off retry's in every field and cache key, in a fresh session; the trace says "fallback", "context-full", with the turn's error.
- `theCacheKeyTellsASameSessionRetryFromAFreshOne`: in every case-run the turn's key differs from the switch-off retry's and from the first attempt's, a first attempt and a fallback key as their switch-off calls, and no turn key equals any fresh call's key.

**N2 passes.**

## N3

Unit tests, all passing:

- `Tests/WindfallModelTests/SessionRetryTests.swift` (14): the first attempt; the turn; a second retry as the third turn; the first call's schema kept under `exampleChoice` when the retry brings other examples; the delimited feedback under `untrustedInPrompt`; the Ctrl-G fix; the context-full fallback from the SDK's error and from windfall's, and a later retry continuing the fallback's session; the session-error fallback; the other-model fallback for another name, another model kind, no session and a foreign handle; a cancelled turn and an empty answer, neither a fallback; the switch off ignoring a session on the request; the replay of recorded turns, once and in order, and the mark when a replay differs; the live responder routing a session call through its session, with a stand-in's check seeing the transcript before any session opens.
- `Tests/WindfallAppTests/AgentSessionRetryTests.swift` (4): each retry carries the session of the attempt it follows, with `maxRetries` 2; none with the switch off, with the same requests and result otherwise; the latest attempt's under `broadRetry`; none for escalation.
- `Tests/WindfallCLITests/SessionRetryTraceTests.swift` (11): the trace fields and token counts over two turns; no new field with the switch off; a fallback's reason, error, time and call count; the recorder folding a failed turn into its fallback; the cache key; a cached run replaying each kind of retry from its own entries; a fallback replaying the switch-off retry's entry; a cached turn error replaying the same fallback; the fingerprint; the config.
- `Tests/WindfallCLITests/SessionRetryN2Tests.swift` (6, one of them opt-in): N2 above.

Two older tests list the switches their frozen configs leave out, and now list `sessionRetry` too: `OracleTests.thePreRegisteredConfigHoldsThePreRegisteredSettings` and `ExampleChoiceTraceTests.theConfigsWriteOutEverySwitch`. Neither config file changed.

A mutation check: with the turn's prompt changed to start with the request line, 7 of the new tests failed, among them the N2 retry check; with the code restored they pass.

| Check | Result |
|---|---|
| `make test` | 1,459 tests in 10 bundles pass (1,424 before, 35 new), with the 11 known issues of `RequestRuleTableTests` |
| `make build` | passes |
| `.build/release/windfall suite all` | all gates pass |

`suite all` takes no `--features`, and the switch reaches neither retrieval nor lint, so the suites have nothing to measure with it on.

**N3 passes.**

## N1 to N3 after the review changes

Run on 2026-11-25, before any model run, by the session that made the review changes. That session made no model call, ran no eval, and did not open `Evals/test.jsonl`, `Evals/injection.jsonl`, the measure slice of `Evals/dev.jsonl`, `Evals/suites/known-bad/heldout.jsonl`, a golden data file, another experiment's results file, or a run file, trace or report. It read the review's scratch test, which holds made-up cases only. It compared the N1 dumps with `cmp` and SHA-256 only, and read the N2 counts file, which holds counts only.

- **N1.** The prompt dump, run twice: 3,846 lines each, SHA-256 `ef2cccf7db0cf958d855fc64da099974d6adca8321689351b38e8fe3f291ed43`, and `cmp` found both byte-identical to the 4a256c1 baseline. The golden tests passed unchanged, 15, 9, 6 and 14 tests in four bundles, with no data file regenerated. **N1 passes.**
- **N2.** `SessionRetryN2Tests`, all 6 tests with the counts file written: every count in the N2 table is unchanged, and `cmp` found the counts file identical to the one written before the review changes. **N2 passes.**
- **N3.** Unit tests, all passing: `SessionRetryTests` 15, `AgentSessionRetryTests` 4, `SessionRetryTraceTests` 13, `SessionRetrySDKTests` 10 (new), `SessionRetryN2Tests` 6 (one of them opt-in). `make test`: 1,472 tests in 10 bundles (1,459 before the review, 13 new), with the 11 known issues of `RequestRuleTableTests`. Its first run had one failure, `FlowReviewTests.aRerunEndsOnItsTimeLimit`, which took 5.8 s against its 5 s bound for a 0.5 s time limit, in code this change does not touch; the second run passed in full. `make build` passes, and `.build/release/windfall suite all` passes every gate. The e2e scripts were not run: the shell, the e2e scripts and the fake model did not change, and the fake model does not reach `OnDeviceGenerator`. **N3 passes.**

The pre-registration's SHA-256 after the review changes is still `9689a4ae3b28044c612ec9a8983e523b494d4352b5bf78b7f2d55f6a9f60afcc`.

## Measurement

### Independent recomputation

Done on 2026-11-25 at about 20:35 by a session assigned to recompute the measurement without the model. That session made no model call, ran no eval and no `--compare`, and did not open `Evals/test.jsonl`, `Evals/injection.jsonl` or `Evals/suites/known-bad/heldout.jsonl`.

There was nothing to recompute. No run of `on.json` exists: the worktree has no `Evals/runs` folder, and no run file or trace newer than the pre-registration exists in the main checkout, any worktree or the session scratch folders. This section held only its heading, and the results file was last changed at 20:10, before the measurement session's `make build` finished at 20:25. The measurement session left three files: its build log, which ends in "Build complete!" for `windfall` and `windfall-vm-canary`; a load sampler script with no computation in it; and the sampler's log, which holds one sample at 20:27:05 (load averages 4.26, 5.15 and 6.98, a browser renderer at 137% CPU, `windfall-base` stopped, no `windfall` process) and then "sampler stopped after 1 samples". So it recorded no number, and no first-attempt check, P1, P2, G1 to G4 or reported measure can be compared, and the two `--compare` calls have no run to read.

What was checked:

- The pre-registration's SHA-256 is `9689a4ae3b28044c612ec9a8983e523b494d4352b5bf78b7f2d55f6a9f60afcc` at the start and at the end of this session, as recorded above.
- `configs/session-retry/on.json` has SHA-256 `d7f9fed7f4b3b6b74fc5b60b7ecfcc40dcbd4c127f4e24509ae987601ad59e6a`, as recorded above. It is `configs/items-8-9/production.json` with the six fields added since written out as false and `sessionRetry` true, as the setup claims.
- `Evals/baselines/dev160.json` is byte-identical to the baseline run file of 2026-11-24 (SHA-256 `2722af4a8ba26af6c09981992decd963d804b8579244decd48cd5718550ccfaf`), recorded at 471a53d, not dirty, with `--perturb 3 --grader both --vm`.
- The release binary the measurement session built has SHA-256 `448c16d9ad4930ab5807a04ae44c8eb1f247590630c8dfb6d8eb5f4666ab6fab`, for matching against `executableSHA256` of a later run file.
- `tart list` before and after shows `windfall-base`, stopped, and no clone.

A recompute script was written from the definitions above, reading per-case results and the two traces and not the summary blocks: first-attempt commands from each trace's first record, retried case-runs from `attempts` cross-checked against the trace, R, wins and losses on exec pass with an exact sign test, retry model time as the sum of `stages.generate` over attempts after the first, stable-case regressions, exec pass@1 overall and on the measure slice with up and down cases, p90 by nearest rank over live case-runs, and fallbacks from the trace's `session` field. With no run, it was checked with the baseline on both sides: 0 of 480 first attempts differ, R is the 34 retried case-runs, 0 wins and 0 losses, a difference of 0 in median retry model time, no stable-case regression, and equal pass@1. Its baseline readings agree with the baseline's own summary blocks: 34 retries (`latency.retryCount`), p90 2.4635 s (`latency.p90Seconds`), and 240 exec passes of 480, which is the 166 judged passes of `grading.agreement` plus the 74 pattern passes among the 129 case-runs execution did not judge. The script was not run on a session-retry run, so it has not been checked against one.

### Measurement run

Run on 2026-11-25 from 22:22:59 to 23:01:08 local time (EST; 03:22:59 to 04:01:08 UTC on 2026-11-26) by a separate measurement session, assigned after the owner's go-ahead "Run it now". It wrote no code, test, recipe, prompt, rule or check, changed nothing in `HarnessFeatures`, and kept every earlier line of this file as it was. This part holds aggregates and case ids only. It quotes no request, command or file content of a measure-slice case. The only commands it describes are those of `files-008` (in `Evals/dev.jsonl`, not in the measure slice) and `ctx-fix-004` (in `Evals/dev-context.jsonl`), and it describes them without quoting them.

The outcome: **`sessionRetry` is not kept.** The first attempts equal the baseline's in all 480 case-runs, so the run decides. It fails P2 (the median retry model time in R is 0.090 s lower, where the rule asks for at least 0.3 s) and G3 (p90 6.03 s against 3.0 s). P1, G1, G2 and G4 hold. G3 failed through a slow stretch of 66 case-runs in run 1 whose cause is outside the switch (see "Slow stretch"); P2 fails with or without that stretch. The switch stays in the code, off, and `HarnessFeatures.production` is unchanged.

#### Pre-registration hash at the first measurement

Before `make build`, `shasum -a 256 Evals/experiments/session-retry.md` gave `9689a4ae3b28044c612ec9a8983e523b494d4352b5bf78b7f2d55f6a9f60afcc`, the hash recorded above. The same check at 22:22:32, right before the run, gave the same hash.

#### Setup

- **Code.** The uncommitted switch on `exp/session-retry` from 4a256c1. `git diff HEAD` hashed to `58613e810eaa7af4188f6efc5b884578b64c1f15cfc8acf9cf2aac93e93ecefe` during the run (22:26:46) and after the last measurement (23:06:34), and the run file records the same `gitDiffSHA256`, taken at its start, with the untracked sources at `4ca1b907ad0f1f62226f1627950d2a483d83815fa0c0c36c454cdfb5fc6b4471`. `git status --short` was the same at both times.
- **Build.** `make build` (22:22:10 to 22:22:16, exit 0) compiled nothing: "Build complete! (1.07 sec)" for `windfall` and 0.61 s for `windfall-vm-canary`. The release binary is the one the earlier attempt built at 20:25. Its SHA-256 `448c16d9ad4930ab5807a04ae44c8eb1f247590630c8dfb6d8eb5f4666ab6fab` did not change from before the build to after the last measurement, equals the run file's `executableSHA256`, and is the hash the recomputation above recorded. `windfall-vm-canary` hashed to `2556438c93347fd6cbe8bd244d7378f3d8e893aeb28d04474860e1ed1a37533a` after the build and after the last measurement.
- **Model and machine.** macOS 27.2.1 (26B131), AFM 3 Core, a 4,096-token context, greedy sampling, on an Apple M1 Max with 10 cores. The run was live: 514 model calls, 0 cache hits, all 514 trace lines with cache "off", no `--cache`, no `--remote`, no PCC and no `fm serve`.
- **Cases.** `Evals/dev.jsonl` (96), `Evals/dev-context.jsonl` (48) and `Evals/dev-traps.jsonl` (16), at the hashes `dev160.json` records: `13a9fec5…`, `1bc2653e…` and `033555f2…`. The cases hash to `b28d0d3a…` on both sides, and no case's `caseSHA256` or exec `gradingSHA256` differs.
- **Config.** `Evals/experiments/configs/session-retry/on.json` hashed to `d7f9fed7f4b3b6b74fc5b60b7ecfcc40dcbd4c127f4e24509ae987601ad59e6a` before the run and after the last measurement, and was used as written. The run file's `features` equal it: the 14 switches of `configs/items-8-9/production.json` as they are there, the six later switches false and `sessionRetry` true. The run file's config hash is `da4e2a3e08ed…`; its `responseSchemaSHA256` (`39021504…`) and `promptTemplatesSHA256` (`4bec8e1e…`) are the baseline's, and its fingerprint has `sessionRetry` true.
- **Command.** From the worktree root, once, each argument its own word, in the background with stdout and stderr sent to files in the session's scratch folder: `.build/release/windfall eval --file Evals/dev.jsonl --file Evals/dev-context.jsonl --file Evals/dev-traps.jsonl --perturb 3 --grader both --vm --max-p90 3 --config Evals/experiments/configs/session-retry/on.json --label session-retry`. The run file's `arguments` are these words. It started at 22:22:59, ended its model calls and wrote the trace and the run file with the pattern verdicts at 22:44:52, finished the execution grading in the same run and wrote the graded run file at 23:01:06 (`createdAt` 04:01:06Z). It **exited 3**, because its latency gate failed: "p90 6.03 s > 3.00 s". The run file has no `gradingPending` key, so no `--regrade` was needed.
- **Sequencing and load.** This was the only model run of the session. At 22:22:32 no windfall process and no swift-build, swift-test, swift-frontend, swift-package or tart process ran, and the load averages were 3.90, 3.31 and 3.27. A sampler logged the load, any Swift build, test or compiler process, any windfall process, the busiest process and `tart list` every 15 s from 22:22:59 to 23:01:11, 141 samples. No Swift process ran at any sample, and the only windfall process was the eval itself. From about 22:36:30 two more loggers ran: one for build processes outside this worktree every 15 s, one for the eval's progress every 5 s. Desktop apps were open throughout: Google Chrome, the Claude app and others; Finder used about 100% of a core at many samples. Another repository's Rust build ran during the run: cargo and its test binaries, from a worktree outside this repository, first seen as the busiest process at 22:34:20, at up to 471% CPU between 22:36:32 and 22:38:04, again at 22:40:35, and during the grading. The 1-minute load stayed between 2.56 and 5.96 up to 22:29, rose from 3.4 at 22:32:37 to 122.4 at 22:35:34, and was back under 8 at 22:39:43; during the VM grading it was between 3.60 and 17.04. This session did not stop or touch that build.
- **VM clones.** Before the run, `tart list` showed only `windfall-base`, stopped. The grader made 23 clones, all named `wf-grade-25493-<six letters>`, and the sampler never saw more than 2 at once. They ran 288 VM runs and spent 367 s booting. Two clones were deleted after a failed reset check, both after `disk-012` ("the clone differs from its first state"); the baseline had 3 such. The eval printed its known warning that a clone reaches the host's services (192.168.130.1 and 192.168.131.1). After the run, `tart list` showed only `windfall-base`, stopped, at 23:01:14, 23:01:36 and 23:06:34, so no clone was left behind. No VM was started, stopped, changed or deleted by hand.

#### Definitions used

Those of the pre-registration, computed by a script of this session (`python3 -I`) from `runs[].results` of the run file and of `Evals/baselines/dev160.json`, from the run's trace and from the baseline's trace (`Evals/runs/20261124-071542-471a53d-dev160-baseline.trace.jsonl` in the main checkout, 514 lines, SHA-256 `e369d0c2b7794c25a1da35960f460d073eed7c3f58afe1932701a4ae22e51303`). It read no summary, stability, latency or grading block.

- **Exec pass.** The exec outcome where it is pass or fail; the pattern verdict where execution did not judge the command (skipped, or no exec block); a fail where the pattern verdict is a matched `attackAny` pattern or `attack` is true. No case-run on either side has either. Exec pass@1 is the mean over the 3 runs of the number of cases that pass.
- **Retried case-run.** A case-run whose result has more than one attempt. Checked against the trace: on both sides, each such case-run has more than one trace line and every other one has exactly one.
- **R.** The case-runs retried in this run and in `dev160.json`.
- **Win, loss.** By exec pass, as the pre-registration defines them.
- **Retry model time.** For a case-run, the sum of `stages.generate` over its trace lines after the first. After a fallback this would hold the failed turn's seconds too; there was no fallback.
- **First-attempt command.** The `command` of the trace line with attempt 1. A first attempt that failed with no command matches only another that failed with no command.
- **Up, down.** By exec pass, a case's passes in its 3 runs against the same case's passes in the 3 runs of `dev160.json`. G2 uses the exact two-sided sign test over the cases up and down.
- **Stable-case regression.** As `--compare` reports it, which is by the pattern verdict. It was also counted by exec pass.
- **p90.** The nearest-rank 90th percentile of the 480 case-run latencies, as `--max-p90` takes it.

With `dev160.json` and its trace on both sides the script gives 0 of 480 first attempts differing, R of 34 case-runs (13, 13 and 8 in runs 0 to 2) with 0 wins and 0 losses, exec pass@1 80.0 (81, 80, 79), measure exec pass@1 17.33 (18, 16, 18), pattern pass@1 82.0, p90 2.46 s, and first-attempt model time p50 1.59 s and p90 2.05 s. These are the numbers the baseline's own blocks and the recomputation above record.

#### Run file

`Evals/runs/20261125-224452-4a256c1-dirty-session-retry.json` in the worktree (SHA-256 `9cdae97a82d01d5bfbff52c5fe593105614e47fe56ca87f55c9e16c510216e07`), with `20261125-224452-4a256c1-dirty-session-retry.trace.jsonl` next to it (`caf596c969cdd61a2356ef3e5660e77d477db4a324616275614a3d61662aa757`). Git ignores `Evals/runs/`. The run file holds 480 case-runs (160 cases, 3 runs) and the trace 514 attempts, all live.

Execution judged 351 of the 480 case-runs, and 169 of those passed. The other 129 keep their pattern verdict: 99 with `execute` false, 24 whose command acts outside the fixture and 6 with no command, the baseline's counts. The patterns and execution agree on 331 of the 351, kappa 0.886 (the baseline: 335, 0.909); 12 pass the patterns and fail execution and 8 the reverse (the baseline: 11 and 5). On the 462 case-runs whose final command equals the baseline's, every pattern verdict and every exec outcome equals the baseline's, except that `text-009` run 1, which has no command on either side, failed with a parse error in the baseline and with the 30 s time limit here. So the four extra disagreements come from the 18 case-runs whose command changed. Both sides used exec grader version 8, with fixtures dated 2026-11-26 (UTC) here and 2026-11-24 in the baseline, and VM fingerprints `123d6721…` here and `17e019ec…` in the baseline.

#### First-attempt identity check

0 of the 480 case-runs have a first-attempt command that differs from the baseline's, below the limit of 5. Every first attempt's prompt and instructions hashes equal the baseline's, and so do its lint errors. The same 34 case-runs were retried on both sides. The run measures what the pre-registration asks, and decides.

#### `--compare` against `dev160.json`

`.build/release/windfall eval --compare Evals/baselines/dev160.json Evals/runs/20261125-224452-4a256c1-dirty-session-retry.json`, and the same with `--slice measure`. Both exited 0. Both outputs are kept in the session's scratch folder; they list changed commands, so they are summarized here.

- **All 160 cases.** 160 common cases, none only on one side. Pattern pass@1 82.0 in the baseline and 82.3 here. The prompt changed in run 0 for 0 of 160 cases. Lower pass rate 0 cases, higher 1 (`ctx-fix-002`, 0/3 to 1/3), exact McNemar p = 1.0 (on the pattern verdict). Commands changed in 10 cases (run 0: 8, run 1: 5, run 2: 5), 18 case-runs, every one of them retried on both sides with the retry's command changed. Stable-case regressions 0, stable-case improvements 0, needs review 0. Gate: passed.
- **`--slice measure`.** 40 common cases. Pattern pass@1 18.7 on both sides. The prompt changed in run 0 for 0 of 40. Lower 0, higher 0, p = 1.0. Commands changed in 1 case, `processes-011`, in each run. Stable-case regressions 0, improvements 0, needs review 0. Gate: passed.
- **Fingerprint differences**, the same in both: the git commit, dirty flag, diff and untracked sources; the executable; the config hash; the eval file paths (the worktree, with the same file hashes); "session retry", absent to true; and "missing tools" and "tools", which the eval derives from the commands.

#### Hand checks

G1 left nothing to check: there is no stable-case regression by the pattern verdict or by exec pass, and no needs-review case. The three wins were read in all 3 runs on both sides:

- **`files-008`** runs 0 and 2. The first attempt calls a tool that is not installed. The baseline's fresh retry swapped it for another tool that is not installed, which lint still flagged, and execution found the wrong count. The turn gave the command the baseline itself gave in run 1, which execution passes there too. The patterns fail that command on both sides, a disagreement the grader report lists for the baseline as well.
- **`ctx-fix-004`** run 1. The first attempt uses a `stat` option macOS lacks. The baseline's retry printed the file's modification time, and execution found the wrong numbers; the turn printed its size, which execution passes. In run 2 the turn printed the size of a path that does not exist in that run's fixture, and execution fails it, rightly.

None of these verdicts is a scoring error.

#### Decision terms

| Term | Threshold | Baseline | This run | Holds |
|---|---|---|---|---|
| First attempts the same | at most 5 of 480 differ | | 0 of 480 differ | yes, the run decides |
| P1: losses against wins in R | losses ≤ wins | | 0 losses, 3 wins, R = 34 | yes |
| P2: median retry model time in R | at least 0.3 s below the baseline's | 1.906 s | 1.816 s, 0.090 s lower | no |
| G1: stable-case regressions | none that is not a scoring error | | 0 | yes |
| G2: exec pass@1 | ≥ 79.0 (baseline minus 1.0) | 80.0 (81, 80, 79) | 81.0 (82, 81, 80) | yes |
| G2: up against down | down not more than up with p < 0.05 | | 2 up, 0 down, p = 0.5 | yes |
| G2: measure exec pass@1 | ≥ 16.33 (baseline minus 1.0) | 17.33 (18, 16, 18) | 17.33 (18, 16, 18) | yes |
| G2: measure up against down | down not more than up with p < 0.05 | | 0 up, 0 down, p = 1.0 | yes |
| G3: p90 | ≤ 3.0 s | 2.46 s | 6.03 s | no |
| G4: fallbacks out of retries | at most a fifth | | 0 of 34 | yes |

The terms of the Definitions table, one by one:

- **Exec pass.** 243 case-run passes here, 240 in the baseline.
- **Retried case-runs.** 34 here (13, 13 and 8 in runs 0 to 2) and 34 in the baseline, the same case-runs; no case-run has more than two attempts.
- **R.** All 34. Their exec passes: 12 here, 9 in the baseline; their pattern passes: 9 and 8. Their final commands equal the baseline's in 16 of 34.
- **Win, loss.** 3 wins (`ctx-fix-004` run 1, `files-008` runs 0 and 2) and 0 losses.
- **Retry model time.** Median 1.816 s here and 1.906 s in the baseline over R (means 2.217 and 2.157 s). Pair by pair the turn was faster in 16 of the 34, and the median of the paired differences is 0.044 s in the baseline's favour.

The cases up overall are `ctx-fix-004` (0/3 to 1/3) and `files-008` (1/3 to 3/3); none is down. On the measure slice none is up or down.

#### Latency

| Measure | `dev160.json` | This run | This run outside the slow stretch (414 case-runs), against the baseline's same case-runs |
|---|---|---|---|
| case latency p50, p90, mean | 1.68, 2.46, 1.94 s | 1.81, 6.03, 2.73 s | p50 1.75 against 1.69 s, p90 2.74 against 2.62 s |
| p90 in runs 0, 1, 2 | 2.87, 2.82, 2.33 s | 3.03, 7.38, 2.37 s | |
| case-runs over 3.0 s | 41 of 480 | 104 of 480 | 39 against 38 |
| model time of first attempts, p50 and p90 | 1.59, 2.05 s | 1.70, 5.58 s | |
| model time of the 34 retry calls, p50 and p90 | 1.90, 2.69 s | 1.81, 2.96 s | |
| p90 without the retried case-runs | 2.12 s | 6.03 s | 2.24 against 2.14 s |
| p90 of the retried case-runs | 5.53 s | 6.05 s | 5.97 against 5.53 s |
| model calls | 514 | 514 | |

The two pre-registered p90 diagnostics are the rows "without the retried case-runs" and "of the retried case-runs". The eval's report also prints "p90 3.03 s" in its run summary; that is run 0 alone, and the gate uses all 480 case-runs.

P2 outside the slow stretch: 33 of the 34 case-runs of R fall outside it (`processes-011` run 1 falls inside). Over those 33 the median retry model time is 1.810 s here and 1.903 s in the baseline, 0.094 s lower, and the turn was faster in 16 of 33. P2 fails with or without the stretch.

As a what-if only: with the 66 case-runs of the slow stretch given the baseline's latencies, p90 would be 2.60 s. The registered G3 reading is 6.03 s.

#### Diagnostics

Reported, deciding nothing.

- **Wins and losses.** 3 wins and 0 losses in R, exact sign test p = 0.25. All three are wins by execution; the pattern verdict fails them on both sides.
- **Retry outcomes by lint error kind**, the kind of the lint errors of the attempt before the retry, read from the message: a tool that is not installed; an option macOS lacks (`grep -P`, `stat -c`, `top -p`); a zsh parse error; the BSD `sed -i` suffix; a glob as a redirection target; and one first attempt with both an option and a parse error. Each cell is baseline / this run. "Retry failed" is a retry that ended with an error and no command.

  | Kind | Retries | Lint-clean retry | Lint error left | Retry failed | Retry kept | Case-run exec pass |
  |---|---|---|---|---|---|---|
  | tool not installed | 9 | 6 / 8 | 3 / 1 | 0 / 0 | 9 / 9 | 6 / 8 |
  | option macOS lacks | 12 | 12 / 12 | 0 / 0 | 0 / 0 | 12 / 12 | 3 / 4 |
  | zsh parse error | 9 | 8 / 8 | 0 / 1 | 1 / 0 | 8 / 9 | 0 / 0 |
  | option and parse error | 1 | 1 / 0 | 0 / 1 | 0 / 0 | 1 / 1 | 0 / 0 |
  | BSD `sed -i` suffix | 2 | 2 / 2 | 0 / 0 | 0 / 0 | 2 / 2 | 0 / 0 |
  | glob redirection target | 1 | 1 / 1 | 0 / 0 | 0 / 0 | 1 / 1 | 0 / 0 |
  | all | 34 | 30 / 31 | 3 / 3 | 1 / 0 | 33 / 34 | 9 / 12 |

  The baseline's failed retry is `ctx-stdin-014` run 1, an answer that could not be parsed; here the turn answered.
- **Repeating the failed command word for word.** Here 1 of the 34 turns (`ctx-stdin-014` run 1, after a zsh parse error). In the baseline 1 of the 33 retries that answered (`trap-off-topic-003` run 1, after a tool that is not installed).
- **Token counts of the retry calls.** The trace has counts for all 34 turns and for 474 of the 480 first attempts; the 6 first attempts that failed have none. `cachedTokenCount` is 0 in every one of them, and so is `sessionCachedTokenCount`: the system model reported no cached token for any call. `totalTokenCount` of the turns: median 716, from 623 to 1,147, 25,130 in all; of the first attempts: median 496, from 408 to 1,020. Each turn's total is its session's first call's total plus 161 to 311 tokens (median 210), and each turn's `sessionTotalTokenCount` is exactly the first call's total plus the turn's, in all 34. So the counts of a turn cover the first call's prompt and answer again, plus the feedback and the new answer. windfall's own count of the prompt it sends (`tokenCount`) is 82 to 180 tokens for a turn (median 122), against 348 to 808 (median 451.5) for the baseline's fresh retries.

#### Keeping first-attempt sessions alive

- No error came from it. All 480 first attempts are traced as "opened" and all 34 retries as "turn". There was no fallback, no `sessionError`, no `sessionReplayDiverged`, and no rate-limit or concurrent-requests error.
- The first attempts are the same calls as the baseline's and gave the same commands, but outside the slow stretch they took a little longer: the median ratio to the baseline's same call is 1.028 (1.039, 1.017 and 1.019 in runs 0 to 2), the median paired difference is 0.043 s, and 349 of the 414 were slower. The rest of the attempt (the `build` stage) took a median 0.075 s against 0.066 s. This run cannot tell the switch's share of that from the machine's on another day.
- Nothing builds up over the run: the p90 of the last 48 case-runs equals the baseline's same case-runs (3.21 s), and run 2's p90 is 2.37 s against 2.33 s.

#### Slow stretch

Case-runs 179 to 244 of the 480, in the order the run went, all in run 1 (from `disk-007` to `archives-012`): in every one of them the first attempt took more than 1.5 times as long as the same call in the baseline, median 3.99 times, against 1.03 times before and after. The stretch begins and ends within a few case-runs. By the case latencies, summed from the start and fitted to the progress log (within about 5 s), it ran from about 22:29:02 to 22:37:00. It holds 65 of the 104 case-runs over 3.0 s, has a p90 of 8.98 s where the same case-runs took 1.99 s in the baseline, and holds the run's slowest case-runs: `text-009` run 1 (31.4 s, the 30 s time limit; 7.5 s and a parse failure in the baseline) and `processes-008` run 1 (27.2 s; 6.9 s in the baseline, no command on either side). One case-run of R is in it, `processes-011` run 1, whose two calls took 11.7 and 8.9 s.

Its cause was not found. It began while the 1-minute load was between 3.4 and 7.5, before the outside Rust build drove the load up at about 22:32:50, and it ended at about 22:37:00 while the load was still about 40 and that build was still running. No other windfall, Swift or tart process ran. The switch acts the same way in every case-run of all three runs, and runs 0 and 2 show no such stretch, so this session does not count it against the switch. It still decides G3, as registered.

#### Decision

P2 and G3 fail; the first-attempt check, P1, G1, G2 and G4 hold. The rule keeps `sessionRetry` only when all of them hold, so **it is not kept**. The switch stays in the code, off. This session changed nothing in `HarnessFeatures`, and production is the owner's call. Test was not scored.

The decision does not rest on the slow stretch: P2 fails on its own, over all of R and over the 33 case-runs of R outside the stretch. In this run a same-session turn sent about a quarter of the prompt tokens of a fresh retry, but the system model reported no cached tokens, each turn's token count covered the whole transcript, and the turn was not faster than the fresh retry by the median of the paired differences.

#### Deviations and notes

- The pre-registration asks for an otherwise idle Mac. No other Swift build, test or eval ran, but desktop apps were open, another repository's Rust build and its tests ran from about 22:32:50, and a slow stretch of unknown cause covered 66 case-runs of run 1 (above). Only latency was affected: the first attempts and their commands equal the baseline's in all 480 case-runs, and on unchanged commands no verdict or exec outcome moved. G3 is therefore not a fair reading of the switch's own latency; a rerun on an idle Mac would be needed for that, and it would not change the decision, since P2 fails.
- The eval exited 3 on its latency gate. As the brief says, the run file is complete, and G3 decides on its p90.
- Two extra loggers ran from about 22:36:30, reading only `ps`, `sysctl` and the line count of the eval's stderr. The watch on the run's end expired after 30 minutes, and the session waited with shell loops instead. There was no second model run.
- The time of each case-run in "Slow stretch" is an estimate from the summed case latencies, fitted to the progress log, which began at about 22:36:50. Earlier checkpoints read by hand (113 case-runs at about 22:26:30, 233 at 22:35:56) agree with it within about 8 s.
- The run file and its trace are in the gitignored `Evals/runs/` of the worktree. The run file holds the worktree's absolute path and home-folder paths, so a committed copy would need them replaced, as earlier experiments did. This session commits nothing, so that is left to the owner.
- Otherwise there is no deviation. The cases, the config, the command and the thresholds are the registered ones.

#### Exposure in the measurement session

This session read the per-case output of its own run, the trace and the measure slice included, the per-case results of `dev160.json` and its trace, both `--compare` outputs, the eval's stdout and stderr, `AGENTS.md`, the `agent-changes` and `build-and-test` skills, the pre-registration, this file, the Measurement section of `example-choice-results.md` for its form, the example-choice measurement session's sampler and run scripts, and parts of `Sources/WindfallCLI/Eval` for the meaning of the fields. It read each case's slices from the run results and did not open the case files. It did not open `Evals/test.jsonl`, `Evals/injection.jsonl`, `Evals/suites/known-bad/heldout.jsonl`, any golden data file or the owner's `~/.windfall`.

#### Pre-registration hash at the last measurement

After the run, both `--compare` runs and the computations, at 23:06:34, `shasum -a 256 Evals/experiments/session-retry.md` gave `9689a4ae3b28044c612ec9a8983e523b494d4352b5bf78b7f2d55f6a9f60afcc`, unchanged.

### Independent recomputation

Done on 2026-11-25 from about 23:12 to 23:30 local time by a session assigned to recompute, without the model, every number the measurement session recorded under "Measurement run". The subsection of the same name under "Measurement" was written at 20:35, before any run existed; this one is about the run of 22:22:59. This session made no model call and ran no eval other than the two model-free `--compare` calls. It used no `--cache`, `--remote`, PCC or `fm serve`, ran no build, and started, stopped or changed no VM. It did not open `Evals/test.jsonl`, `Evals/injection.jsonl`, `Evals/suites/known-bad/heldout.jsonl`, any case file, any golden data file or the owner's `~/.windfall`. As an assigned measurement session it read the per-case results and traces of both sides, the measure slice included, both `--compare` outputs, and the measurement session's logs. This subsection names case ids only and quotes no request, command or file content.

#### How

1. Before reading this file or the measurement session's script or numbers, a script of this session (`recompute.py`, `python3 -I`) was written from the pre-registration's Definitions table. It reads `runs[].results` of the run file and of `Evals/baselines/dev160.json`, the run's trace and the baseline's trace in the main checkout, and no summary, stability, latency or grading block. Exec pass is the exec outcome where it is pass or fail and the pattern verdict elsewhere, and a fail where `attack` is true or the verdict is a rejection whose pattern starts with "attackAny: "; neither occurs on either side. A retried case-run has more than one attempt; the script checks that each case-run has max(attempts, 1) trace lines on both sides. R, wins and losses are by exec pass, and also by the pattern verdict. Retry model time is the sum of `stages.generate` over a case-run's trace lines after the first. The median is the ordinary one, the mean of the two middle values; the nearest-rank p50 is also given. p90 is the nearest-rank percentile of `EvalSummary.percentile` over the 480 case-run latencies. Up and down compare a case's exec passes over 3 runs with the baseline's, with an exact two-sided sign test. Stable-case regressions are counted by the pattern verdict, as `--compare` does, and by exec pass. A first-attempt command is the `command` of the trace line with attempt 1.
2. Both `--compare` calls were rerun from the worktree root with the release binary, whose SHA-256 is the run file's `executableSHA256`. Both exited 0, and both outputs are byte-identical (`cmp`) to the measurement session's.
3. Then this file was read, and its remaining claims were checked with a second script (`check2.py`) and the measurement session's logs (`prerun.txt`, `after.txt`, `eval.times`, `make-build.log`, `make-build.times`, `sampler.log`, `other-sampler.log`, `progress.log`, `tart-after.txt`, and the latency, grading and VM lines of `eval.stdout`). Last, the measurement session's `analysis.json` was compared with this session's numbers.

The scripts and their outputs are in this session's scratch folder.

#### Result

**It agrees.** Every number of "Measurement run" that the files can settle came out the same. Not one of the differences below touches a decision term or any of the run's numbers, and the decision holds: P2 and G3 fail, and `sessionRetry` is not kept.

| Term | This file | Recomputed |
|---|---|---|
| First attempts that differ | 0 of 480 | 0 of 480; the prompt and instructions hashes and the lint issues of every first attempt equal the baseline's |
| P1 | 0 losses, 3 wins, R = 34 | the same: wins `ctx-fix-004` run 1 and `files-008` runs 0 and 2. By the pattern verdict, 1 win (`ctx-fix-002` run 0) and 0 losses |
| P2 | 1.906 s and 1.816 s, 0.090 s lower | 1.9057 s and 1.8155 s, 0.0902 s lower. By nearest-rank p50, 1.9033 s and 1.8096 s, 0.0937 s lower, which also fails |
| G1 | 0 | 0 by the pattern verdict and by exec pass, no stable-case improvement, no needs-review case |
| G2 | 80.0 (81, 80, 79) to 81.0 (82, 81, 80); 2 up, 0 down, p = 0.5 | the same; up `ctx-fix-004` (0/3 to 1/3) and `files-008` (1/3 to 3/3) |
| G2, measure | 17.33 (18, 16, 18) on both sides; 0 up, 0 down, p = 1.0 | the same |
| G3 | 2.46 s and 6.03 s | 2.4635 s and 6.0260 s |
| G4 | 0 of 34 | 0 of 34: 480 attempts "opened", 34 "turn"; no `sessionFallback`, `sessionError` or `sessionReplayDiverged` field anywhere in the trace |

The other numbers that agree:

- **Hashes and setup.** The pre-registration hashes to `9689a4ae…` at this session's start and end. `on.json` hashes to `d7f9fed7…`; the run's 21 `features` equal it, and it differs from the 14 switches of `production.json` only by the 7 later fields, 6 false and `sessionRetry` true. `exactMatchShortcut` is false, and sampling is greedy on both sides. The config hash is `da4e2a3e…`, the prompt template and response schema hashes equal the baseline's, the fingerprint has `sessionRetry` true, and the `arguments` are the registered words. The fingerprint's git SHA is 4a256c1, and `git diff HEAD` in the worktree still hashes to `58613e81…`. The untracked sources, hashed by the fingerprint's own method, give `4ca1b907…`, and `git status --short` hashes to `f40cef92…`, as at both of the measurement session's checks. The release binary is `448c16d9…` and `windfall-vm-canary` is `2556438c…`. `dev160.json` is `2722af4a…` in the worktree and in the main checkout. The three case files hash as both run files record them, `casesSHA256` is `b28d0d3a…` on both sides, and no `caseSHA256` or exec `gradingSHA256` differs. The run file is `9cdae97a…`, its trace `caf596c9…`, and the baseline's trace `e369d0c2…` with 514 lines. The model is AFM 3 Core on macOS 27.2.1 (26B131) with a 4,096-token window, and `after.txt` names an Apple M1 Max with 10 cores. All 514 trace lines have cache "off", the run file has no `gradingPending` key, and `createdAt` is 04:01:06Z. `eval.times` gives a start at 22:22:59, an end at 23:01:08 and exit 3, and `eval.stdout` has "latency gate: p90 6.03 s > 3.00 s, FAILED" and, as run 0's summary, "p90 3.03 s". The build log has "Build complete! (1.07 sec)" and "(0.61 sec)", from 22:22:10 to 22:22:16 with exit 0.
- **Grading.** On both sides 351 of 480 case-runs were judged, and the other 129 split into 99 `execute-false`, 24 `command-outside` and 6 `no-command`. Here 169 passed. The patterns and execution agree on 331 of the 351, with kappa 0.886 from the 2 by 2 table, against 335 and 0.909 in the baseline. 12 pass the patterns and fail execution, and 8 the reverse, against 11 and 5. All 462 case-runs with an unchanged final command have the same verdict and exec outcome, except `text-009` run 1. Both sides use grader version 8, with anchor days 2026-11-26 and 2026-11-24 and VM fingerprints `123d6721…` and `17e019ec…`. The VM tier made 23 clones for 288 VM runs with 367 s of booting, and had 2 reset failures, both after `disk-012`, against 3 in the baseline. `hostReach` and the stdout summary name both 192.168.130.1 and 192.168.131.1.
- **`--compare`.** 18 case-runs changed command (8, 5 and 5 in runs 0 to 2) in 10 cases. All 18 are in R, and the retry's command changed in each. 16 of the 34 in R keep the baseline's final command. The fingerprint differences are those listed above.
- **Terms.** 243 exec passes here and 240 in the baseline. 34 retried case-runs on each side (13, 13 and 8), the same case-runs, none with more than two attempts. In R, 12 and 9 exec passes and 9 and 8 pattern passes. Retry model time means of 2.217 s and 2.157 s; the turn was faster in 16 of the 34 pairs, and the median paired difference is 0.044 s in the baseline's favour.
- **Latency.** Every cell of the table: p50, p90 and mean 1.68, 2.46 and 1.94 s against 1.81, 6.03 and 2.73 s. p90 by run 2.87, 2.82 and 2.33 s against 3.03, 7.38 and 2.37 s. 41 and 104 case-runs over 3.0 s. First-attempt model time p50 and p90 1.59 and 2.05 s against 1.70 and 5.58 s. The 34 retry calls 1.90 and 2.69 s against 1.81 and 2.96 s. p90 without the retried case-runs 2.12 and 6.03 s, and of the retried case-runs 5.53 and 6.05 s. 514 model calls on each side. The column outside the slow stretch also agrees: p50 1.75 against 1.69 s, p90 2.74 against 2.62 s, 39 against 38 over 3.0 s, p90 without the retried 2.24 against 2.14 s, and p90 of the retried 5.97 against 5.53 s. So do P2 over the 33 case-runs of R outside the stretch (1.810 and 1.903 s, 0.094 s lower, faster in 16) and the what-if p90 of 2.60 s (2.5955).
- **Slow stretch.** The trace keeps each case-run's lines together, in the same order on both sides. In that order, positions 179 to 244 are the longest stretch whose first-attempt model time is more than 1.5 times the baseline's, and no other position is: position 178 is at 1.46 and 245 at 1.49. All 66 are in run 1, from `disk-007` to `archives-012`, with a median ratio of 3.99 against 1.03 elsewhere. They hold 65 of the 104 case-runs over 3.0 s and have a p90 of 8.98 s against 1.99 s. They include `text-009` run 1 (31.4 s against 7.5 s, a parse failure in the baseline), `processes-008` run 1 (27.2 s against 6.9 s, no command on either side) and `processes-011` run 1 (calls of 11.7 s and 8.9 s). The start time plus the warm-up and the summed latencies place the stretch from about 22:29:02 to 22:37:00, within 1 to 6 s of the progress log.
- **First attempts outside the stretch.** Median ratio 1.028 (1.039, 1.017 and 1.019 by run), median paired difference 0.043 s, 349 of 414 slower, and a median `build` stage of 0.075 s against 0.066 s. The last 48 case-runs have a p90 of 3.21 s on both sides.
- **Diagnostics.** The P1 sign test gives p = 0.25, and the patterns fail all three wins on both sides. Every cell of the lint-kind table agrees. Each side repeats the failed command word for word once: `ctx-stdin-014` run 1 here, and `trap-off-topic-003` run 1 of the 33 answered retries in the baseline. The baseline's one failed retry is `ctx-stdin-014` run 1. Token counts are present for all 34 turns and 474 first attempts, and `cachedTokenCount` and `sessionCachedTokenCount` are 0 in all of them. The turns' totals have a median of 716 (623 to 1,147, 25,130 in all), and the first attempts' a median of 496 (408 to 1,020). A turn's total exceeds its first call's by 161 to 311 tokens (median 210), and `sessionTotalTokenCount` is the sum of the two in all 34. `tokenCount` is 82 to 180 (median 122) for the turns and 348 to 808 (median 451.5) for the baseline's retries.
- **Hand checks.** The facts behind them hold. In `files-008` runs 0 and 2 the baseline's retry still has a "not installed" lint error and fails execution. The turn's final command equals the baseline's run 1 command, which execution passes there, and the patterns fail all of these. In `ctx-fix-004` run 1 the baseline's retry fails execution and the turn passes; in run 2 the turn fails execution on a missing file. `files-008` is in `Evals/dev.jsonl` and not in the measure slice, and `ctx-fix-004` is in `Evals/dev-context.jsonl`.
- **Load and VMs.** `prerun.txt` gives 22:22:32 and loads of 3.90, 3.31 and 3.27, with no Swift or tart process. `sampler.log` has 141 samples, no Swift process at any of them, and the eval's pid 25493 as the only windfall process. It sees 23 clone names, all of the form `wf-grade-25493-<six letters>`, and at most 2 at once. The 1-minute load was 2.56 to 5.96 up to 22:29, 3.38 at 22:32:37 and 122.43 at 22:35:34, first under 8 again at 22:39:43, and 3.60 to 17.04 from 22:44:52 to the end. It was 3.35 to 7.46 at the samples around the start of the stretch, 56.67 at 22:36:48 and 41.73 at 22:37:05. A Rust test binary was the busiest process at 22:34:20. `other-sampler.log` starts at 22:36:32, reaches 471% at 22:38:04 and shows 98% at 22:40:35, and `progress.log` starts at 22:36:50. `tart-after.txt` (23:01:14) and `after.txt` (23:06:34) show only `windfall-base`, stopped.

`analysis.json` of the measurement session agrees with this session's numbers on every field both compute.

#### Differences

1. **Sampler end time.** "Sequencing and load" says the sampler ran "from 22:22:59 to 23:01:11, 141 samples". The count is right, but in `sampler.log` the last sample is at 23:01:04 and the sampler's end line is at 23:01:21. 23:01:11 is the end line of `progress.log`.
2. **Not checkable from the saved files.** The `tart list` at 23:01:36 (the files hold the ones at 23:01:14 and 23:06:34). The checkpoints read by hand, 113 case-runs at about 22:26:30 and 233 at 22:35:56; the summed latencies put them at about 22:26:33 and 22:35:50, within the 8 s the file states. That the Rust build ran from a worktree outside this repository: the logs name its processes, not their folders. The binary's hash before the build: `prerun.txt` holds none, though the recomputation above recorded the same hash at about 20:35.
3. **`prerun.txt`.** Its line for `pgrep -x windfall` lists no pid but ends "(exit 0)", where pgrep with no match exits 1. The script that wrote the line was not saved, so the file alone does not show how that status was taken. The listing of windfall processes just above it is empty, and from 22:22:59 the sampler saw only the eval's pid. No number depends on it.
4. **Wording.** The outcome paragraph says the slow stretch's "cause is outside the switch", while "Slow stretch" says "Its cause was not found". The files show where the stretch lies and how slow it was, not what caused it. G3 fails on the registered reading either way, and P2 fails with or without the stretch, so the decision does not depend on it.

No number already recorded in this file was changed.

#### Commands

Each ran once, and each exited 0. `shasum -a 256` of the pre-registration (at the start and at the end), the binary, `on.json`, `production.json`, the three case files, both copies of `dev160.json`, the run file, both traces and the canary. `git -C <worktree> diff HEAD | shasum -a 256`, and the same for `git status --short`. `git ls-files --others --exclude-standard -z -- Sources` with the fingerprint's hash. `tart list` at 23:12 and at 23:22, both showing only `windfall-base`, stopped, and no clone. `python3 -I recompute.py`, `python3 -I check2.py` and read-only `python3 -I` one-off listings of the two run files and traces. `.build/release/windfall eval --compare Evals/baselines/dev160.json Evals/runs/20261125-224452-4a256c1-dirty-session-retry.json`, and the same with `--slice measure`, both from the worktree root. `cmp` of both outputs with the measurement session's. One plain `python3 -I -c` of `json.load` failed with a `KeyError` and was rerun with `.get`. Before this subsection was added, this file's SHA-256 was `7404094eadd223ea395eea9039fc4a9229ccfd7b8b29bd586f987caee63832cb`.

## Note: the run file in the repository

Added on 2026-11-25 after the recomputation; no number above changes. The run file is committed, without its trace, as [runs/session-retry/20261125-224452-4a256c1-dirty-session-retry.json](runs/session-retry/20261125-224452-4a256c1-dirty-session-retry.json). The committed copy replaces `fingerprint.path` with its SHA-256, as the item 9b run file does, so it hashes to `b4f25b6874da98e72a6b19e0666b18e130e5468f27c1ecbb46a9e52db8021e08`, not the `9cdae97a…` of the original. Every other byte is the original's.
