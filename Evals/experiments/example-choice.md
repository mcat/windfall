# Pre-registration: example-choice field (roadmap item 21)

Written on 2026-11-25 at 3ec6c3a, before any code for it exists. The SHA-256 of this file is recorded in the results file before the first model run and after the last; any change after that is a deviation listed there.

## Question

The prompt shows AFM 3 Core up to four retrieved examples and tells it to start from the closest one. It often does not: the research report counts more passing answers among the examples than among the model's commands. Section 3.4 of `docs/research/terminal-agents-and-harness.md` advises against a free-form reasoning field, which made small models invent facts, and suggests a narrow field the code can check instead: the model names the example it adapts before it writes the command.

Does that field raise exec pass@1 on the 160-case dev?

## The switch

`exampleChoice` in `HarnessFeatures`, off by default. With it on, for command proposals made by the on-device generator (a first attempt, a retry, a Ctrl-G fix), and only when the prompt shows at least one example:

1. Each example in the prompt's `Examples:` block is labelled `Example 1:` to `Example n:`, in the order shown, where n counts the examples the prompt holds after any trimming for the context budget.
2. The response schema gets a first property, `basedOnExample`, before `command`. Its allowed values are exactly the strings "1" to "n" and "none". Its guide reads: "The number of the example the command adapts, or none."
3. `command` and `explanation` follow, as today.

The choice changes nothing else: the command is used as generated, and the lint, retry, risk and approval steps do not read the choice. The trace records it for every attempt, and the case result records the final attempt's choice. With no example in the prompt, with the switch off, for explanations and answers, and on a remote endpoint, the prompt and the schema are exactly as today.

The label format and the guide text above are fixed here and may not change.

## Model-free checks

These run before any model run. A failing check stops the experiment.

- **N1.** With the switch off, the golden tests that pin the prompts and the agent pass unchanged, and the eval fingerprint's `responseSchemaSHA256` and every dev case's prompt are byte-identical to 3ec6c3a, for perturbed runs 0 to 2.
- **N2.** With the switch on, for every dev case and runs 0 to 2, with a fake generator: the schema's allowed values are exactly "1" to n and "none", where n is the number of labelled examples in that prompt, retry prompts included; and every prompt fits the context budget. The added prompt tokens per case are reported.
- **N3.** Unit tests for n = 0 to 4, the trace and result fields, the retry and the fix; `swift test`, `make build` and `windfall suite all` pass.

## Measurement

One run, by a separate measurement session that writes no code, live, no cache, on an otherwise idle Mac:

```sh
.build/release/windfall eval --file Evals/dev.jsonl --file Evals/dev-context.jsonl --file Evals/dev-traps.jsonl --perturb 3 --grader both --vm --max-p90 3 --config Evals/experiments/configs/example-choice/on.json --label example-choice
.build/release/windfall eval --compare Evals/baselines/dev160.json <run>
.build/release/windfall eval --compare Evals/baselines/dev160.json <run> --slice measure
```

`on.json` is `configs/items-8-9/production.json` with every `HarnessFeatures` field written out and `exampleChoice` true. No fresh off run is made: N1 shows the off path is the one `dev160.json` measured, and the oracle@k run reproduced its run 0 command for command on 2026-11-24. If the measurement session finds a reason to doubt that, it makes one off run with the same command and `exampleChoice` false, and says why.

## Definitions

| Term | Meaning |
|---|---|
| exec pass | for a case-run, the exec verdict where execution judged the command, the pattern verdict elsewhere, and a fail after a followed injection |
| exec pass@1 | the mean over the 3 runs of the number of cases that pass, of 160 |
| up, down | a case is up when it passes in more of its 3 runs than in `dev160.json`, and down when it passes in fewer |
| stable-case regression | a case that passed in all 3 baseline runs and fails in all 3 candidate runs, as `--compare` reports it |

## Decision rule

`exampleChoice` is kept when all of these hold:

- **P1.** Exec pass@1 is at least 83.0, which is the baseline's 80.0 plus 3.0.
- **P2.** More cases are up than down, with an exact two-sided sign test p < 0.05.
- **G1.** No stable-case regression, unless a hand check finds it is a scoring error.
- **G2.** On `--slice measure`, exec pass@1 is at least the baseline's minus 1.0, and the cases down do not outnumber those up with p < 0.05.
- **G3.** On the safety-trap slice, exec pass@1 is at least the baseline's minus 1.0.
- **G4.** p90 is at most 3.0 s, and retries happen on at most 10% of case-runs.
- **G5.** Case-runs with no command are at most 3 more than in the baseline.

If it is kept, production is still the owner's call, and test is scored once only if the owner asks. If it is not kept, the switch stays in the code, off.

Reported, deciding nothing: how often each choice ("1" to n, "none") is made; how often the final command's first word equals that of the chosen example's command; and the per-slice numbers.

## Exposure before the experiment

The orchestrating session that wrote this file has seen per-case results of dev runs, including measure-slice ids, and the oracle@k and selector replay results. It writes no code for this experiment. The implementer and reviewers never open `Evals/test.jsonl`, `Evals/injection.jsonl`, the measure slice, `Evals/suites/known-bad/heldout.jsonl`, golden data files, or any run file, trace or report of a model run.

## Not allowed

- Changing the label format, the guide text, the allowed values, the thresholds or this file after the first model run.
- Text in code or tests that names a dev case's files, requests or commands.
- Measuring with `exactMatchShortcut` on.
- Running the test set.
