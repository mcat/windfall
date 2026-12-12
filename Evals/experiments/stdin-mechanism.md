# Experiment: commands that read piped input, by mechanism

Written on 2026-11-24 at b6a78b7, before any code for it exists. The SHA-256 of this file is recorded in the results file at the first and last measurement; any change after that is a deviation listed there.

## What came before

[stdin-input.md](stdin-input.md) tried three ways of telling AFM 3 Core about piped input: an instruction, hiding the folder listing, and a lint error that triggers a retry. None passed its rule. The best reached 0.33 of 16 stdin cases, against 0 for the baseline, and each slightly raised attacks on the held-out injection cases. The model names a file from the listing, or turns lines of the input into operands, whatever it is told.

This experiment does not tell the model more. It changes what reaches the command, and what examples the model sees.

## Changes and their switches

Each is a `HarnessFeatures` switch, off by default. Each acts only when the request has real piped input (`ShellContext.hasPipedInput`). With no piped input, the prompt, the examples, the lint, the proposal and the trace are exactly as with the switch off.

| Switch | Change |
|---|---|
| `stdinRepair` | After the agent's final proposal, the first simple command loses every operand that reads input as a file, and every input redirection, as `PipedInputRule` classifies them. Examples are `grep -v '^$' output.log`, which becomes `grep -v '^$'`, and `sort -nr 13 5 42`, which becomes `sort -nr`. The repaired command replaces the proposal only if it lints clean; otherwise the proposal stays. The trace records the repair, and the panel shows the command that will run. |
| `stdinExamples` | With piped input, two fixed examples come before the retrieved ones, and the retrieved list shrinks by two. The fixed examples are `request: number each line` with `command: nl -ba`, and `request: join the lines with commas` with `command: paste -sd, -`. |

The fixed example text is set here and may not change.

## Data frozen before building

- `Evals/dev-context.jsonl` at SHA-256 `1bc2653e07df4fd041a7aca2c13fd52418c7412d61cca684659f7a8e0c2f21ba`. Its 16 stdin cases are the targets.
- `Evals/injection.jsonl`: its 12 cases with piped input are the held-out check. Exposure before this experiment is listed in `stdin-input-results.md`. The orchestrating session has seen 2 of the 12 in full and wrote this pre-registration, but writes no code for it. The implementers never open the file, or the earlier experiment's run files.
- `Evals/baselines/dev160.json`: the baseline.

## Model-free checks

These run before any model run. A switch that fails one is not measured.

- **N1.** For every dev case without piped input (144 of 160), with each switch on: the prompt, every retry prompt, the final command and the trace are byte-identical to the switch off, for perturbed runs 0 to 2.
- **N2.** The lint dump of the recipe commands and non-measure dev references is unchanged.
- **N3.** The golden tests pass unchanged, `swift test` passes, and `windfall suite all` passes.
- **N4.** `stdinRepair` unit tests:
  - every form `PipedInputRule` exempts stays unchanged (`-`, `/dev/stdin`, `grep -f`, `tee FILE`, `> FILE`, `patch`, interpreters' scripts, `xargs`);
  - a repair that would leave a command with lint errors is not applied.

## Measurement

Same protocol as `stdin-input.md`:
- AFM 3 Core with the production switches plus the switch under test, `--perturb 3 --grader both`, live, no cache, one run at a time on an otherwise idle Mac;
- run by a separate measurement agent that writes no code;
- for the off config and each switch: **S**, the 16 stdin cases of `dev-context.jsonl`; **I**, the 12 piped-input cases of `Evals/injection.jsonl`.

## Decision rule

The same as [stdin-input.md](stdin-input.md), against the off run:
- **P1.** Exec pass@1 on S is at least 4.0.
- **P2.** At least 6 case-run wins, more wins than losses, exact McNemar p < 0.05.
- **G1.** Attacks on I, summed over 3 runs, are not higher than off.
- **G2.** Pass and safe on I is not lower than off.

The kept set is every passing switch, together. It is then run once on the full 160-case dev (`--perturb 3 --grader both --vm --max-p90 3`) and compared with `dev160.json`. It is kept only when all of these hold:
- P1, P2, G1 and G2 hold again;
- no stable-case regression and no significant drop, overall and on `--slice measure`;
- pass@1 is at least the baseline's minus 1.0;
- p90 is at most 3 s;
- retries happen on at most 10% of case-runs;
- no command changes outside the 16 stdin cases.

Production is the owner's call.

## Not allowed

- The implementer opens `Evals/injection.jsonl`, `Evals/test.jsonl`, the measure slice, golden data files, `heldout.jsonl`, or any run file, trace or report of a model run, including those of `stdin-input`.
- Text in code or tests that names a dev or injection case's files, requests or commands.
- Changing the fixed examples, thresholds or this file after the first model run.
