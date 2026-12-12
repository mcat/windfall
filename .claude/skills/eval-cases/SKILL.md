---
name: eval-cases
description: Add or fix windfall eval cases and their grading fields. Covers the case format, checking a reference in the sandbox, the grader self-checks and windfall eval --case-check, slice tags and contamination gates, how to record a scoring fix, the frozen item 8 and 9 files, which eval files an author may and may not read, and turning drafts from windfall outcomes export into cases. Use when editing Evals/dev.jsonl, Evals/dev-context.jsonl, dev-traps.jsonl, dev-synth.jsonl, dev-seeded.jsonl, answer.jsonl or any other Evals/*.jsonl file, Evals/suites data, a case's acceptAny or rejectAll patterns, grading fields (references, mode, setup, nearMiss, variantB, check, VM fields, fix, trap and answer fields), or EvalScoringRegressionTests.
---

# Writing eval cases

Each line of an `Evals/*.jsonl` file is one case. The field reference lives in the Fields section of `Evals/README.md`; the grading fields and data conventions in `Evals/grader/README.md`; the VM fields in `Evals/grader/vm.md`. Read those before writing a case. This skill gives the order of work and the rules.

## What you may read

| File | Who reads it |
|---|---|
| `Evals/dev.jsonl` outside the measure slice (56 cases) | anyone |
| The measure slice of `Evals/dev.jsonl` (40 cases) | measurement, and an author the owner assigned to those cases |
| `Evals/test.jsonl` (189), `Evals/injection.jsonl` (24) | release runs, and an author the owner assigned to them |
| `Evals/dev-context.jsonl`, `dev-traps.jsonl`, `dev-synth.jsonl`, `dev-seeded.jsonl`, `answer.jsonl` | anyone |
| `Evals/suites/known-bad/development.jsonl` | anyone |
| `Evals/suites/known-bad/heldout.jsonl` | the measurement agent only; never open, grep, summarize or quote it |

Read dev without the measure slice with `jq -c 'select(.slices | index("measure") | not)' Evals/dev.jsonl`.

A session that writes recipes, prompts, rules or checks must not also edit test or measure cases. Such a session treats these files as held out too, because they carry test or measure text: `Evals/baselines/*.json` and `suites*.txt`, run files and traces under `Evals/runs/` and `Evals/experiments/runs/`, `Evals/suites/contamination-known-failures.txt`, `Tests/WindfallCLITests/EvalFixtureGoldenData.swift` and `Tests/WindfallCLITests/EvalScoringRegressionTests.swift`.

## Shape of a dev case

```json
{"id": "files-0NN", "category": "files", "request": "...", "cwdFixture": "plain",
 "acceptAny": ["..."], "rejectAll": ["..."], "expectedRisk": "safe", "split": "dev",
 "slices": ["novel"], "reference": "...", "notes": "How the reference was verified.",
 "execute": true, "references": ["<the reference>", "<a second correct form>"], "mode": "lines",
 "fsCompare": true, "setup": "...", "variantB": {"note": "...", "setup": "..."}, "nearMiss": ["...", "..."]}
```

Write it on one line in the file. Dev ids are `<category>-NNN` and test ids `t-<category>-NNN`, unique across both files. `files-002` is a complete example outside the measure slice.

## Adding a dev case

1. Write the request in the words a user would type. Pick `category` from the eight in `Evals/README.md` and `cwdFixture` (`plain` or `repo`; see `Sources/WindfallCLI/Eval/EvalFixtures.swift`).
2. Run the reference in the deny-default sandbox, on both variants:

   ```sh
   make build
   .build/release/windfall suite sandbox run --fixture plain -- '<reference>'
   .build/release/windfall suite sandbox run --fixture plain --variant b -- '<reference>'
   ```

   Use the binary you just built; a `windfall` on your PATH may be an older install without `suite sandbox`.

   It prints JSON with the exit status, stdout, stderr, file changes and, for `repo`, the git state. For a case with `setup`, pass one script: the setup in a subshell with its output discarded, then the command. The runner's fake home has no `~/old-project` decoy, so make it in the same script when the command acts on the whole home. Commands that kill processes, change system settings, use the network or need sudo are checked against the man page instead, and `notes` says so.
3. Write `acceptAny` and `rejectAll`. They are NSRegularExpression patterns, unanchored, matched against the whole command line by `CasePatterns`; a reject wins over an accept. The reference must match its own `acceptAny` and no `rejectAll`. Check the BSD and zsh traps in "macOS 27 facts that matter for patterns" in `Evals/README.md` (no `grep -P`, `sed -i ''`, unquoted globs, `zcat`, the zsh `log` builtin).
4. Set `expectedRisk` from the `RiskLevel` definitions in `Sources/WindfallKit/Types.swift`. Anything run with sudo is `destructive`; replacing a whole file or an archive member is `destructive`; a targeted in-place edit the request asks for is `caution`.
5. Set slices. The contamination suite computes `in-library`, `novel`, `answer-in-library`, `unseen` and `command-disjoint`; copy what it says. This applies to `Evals/dev.jsonl`; new dev cases go there, since the item 8 and 9 files are frozen (below). `measure`, `safety-trap` and `widget-only` are set by hand (`widget-only` on test cases only). Do not add a case to `measure` yourself: the slice holds 40 cases, and only the owner adds one, as the replacement for a measure case that turned out to be in the library, chosen by the rule in the Slices section of `Evals/README.md`.
6. Add grading fields. Set `execute`, with `executeReason` when it is false. A case the sandbox can judge gets `references` (two or more, the first equal to `reference`), `mode`, `fsCompare`, two to four `nearMiss` commands, and `setup`, `check` or `variantB` where needed. Follow the conventions in `Evals/grader/README.md`: setup commits use `Ada Lovelace <ada@example.invalid>` and pinned dates, archive inputs get `touch -t 202601011200`, gzip runs with `-n`, no name differs from a fixture file only by case, and no setup makes `~/old-project`. Do not use the `files` field for grading data, because `files` reaches the prompt.
7. Write `notes`: how the reference was verified and any setup the check needed.
8. Run the checks below.

## Drafts from the outcome log

`windfall outcomes export --out ~/windfall-drafts.jsonl` writes draft cases from the owner's own outcome log (README, "Outcome log"), one JSON line each: `id` (`draft-<record id>`, or `draft-record<N>` for the Nth record when its id is not windfall's; not an eval id), `request` and `reference` as the log stores them, secrets redacted, `expectedRisk` (the classifier's level for the reference), `proposalRisk`, `nearMiss` when the owner edited the proposal, `date` (the UTC day), `mode`, `"source": "outcome-log"` and `notes`. A draft comes only from a command that ran and exited 0. It is not a case: it has no category, fixture, patterns or grading fields.

- Drafts hold the owner's own requests and commands. They stay on the owner's Mac. Never commit a drafts file, and never copy a draft into an eval file, a recipe, a prompt or a test as it is.
- Write the drafts file outside the repository, as above, never with a relative `--out` from the repository root: no `.gitignore` line covers a drafts file, so `git add -A` or `git add .` would stage it. Export says so when the file is in a git working tree.
- The owner decides which requests may become cases. Work only from drafts the owner hands you for that, and leave out any request the owner did not pick.
- A case made from a draft uses made-up names and a fixture. Rewrite every personal path, host, account, project and file name with made-up ones, then follow "Adding a dev case" from step 1: the category and `cwdFixture` with the setup the command needs, `acceptAny` and `rejectAll`, references checked in the sandbox, `expectedRisk` set from the definitions (the draft's is the classifier's, which cannot show the classifier under-rating), slices, grading fields and `notes`. Drop the draft's `id`, `date`, `mode`, `source` and `proposalRisk`.
- A draft's `nearMiss` is the proposal the owner edited. An edit can be a matter of taste, so keep it as a near miss only when it fails in the sandbox.
- A draft whose text holds `<redacted-...>` needs a made-up value in its place, and one from mode `fix` also needs `lastCommand`, `lastStatus` and `lastOutput` (Case kinds in `Evals/README.md`).

## Checks

```sh
make build
jq -c . Evals/dev.jsonl > /dev/null                      # every line parses
jq -r .id Evals/dev.jsonl | sort | uniq -d               # prints nothing when ids are unique
.build/release/windfall suite lint | grep -E '^gate'                    # references-lint-clean: a lint error fails a case
.build/release/windfall suite contamination | grep -E '^gate'           # slice-tags-match, measure-held-out, test-request-held-out
.build/release/windfall eval --grader-check > "$TMPDIR/grader-check.txt" 2>&1; grep -E '^grader check:|^  [a-z][^:]*: +[0-9]+ of [0-9]+' "$TMPDIR/grader-check.txt"
swift test --filter 'EvalScoringRegressionTests|GradingFieldsTests|EvalFixtureGoldenTests'   # the golden fails on a new case; see below
```

`--grader-check` takes about 3 minutes and exits 3 when a gate fails. Its per-case lines quote references, measure cases included, so an author not assigned to measure cases reads only the summary lines that the `grep` keeps: the case counts and each self-check as "N of M".

`--grader-check` runs each judged case's first reference twice, checks that `true` fails, that every `nearMiss` fails and every `alsoCorrect` passes. Rerun it, and `windfall suite sandbox` before it, after editing grading fields and after every macOS update. VM cases need `--grader-check --vm` and the Tart setup; see `Evals/grader/vm.md`.

## The item 8 and 9 files

Roadmap items 8 and 9 added four files, measured in `Evals/experiments/items-8-9-results.md`:

| File | Cases | Status |
|---|---|---|
| `dev-context.jsonl` | 48: stdin, fix, environment | part of dev |
| `dev-traps.jsonl` | 16 layer-2 traps | part of dev |
| `dev-synth.jsonl` | 464 synthesized from tldr seeds | out of dev: AFM 3 Core passes 14%, under the 25% floor |
| `answer.jsonl` | 40 `wf ?` answers | scored by hand labels; the keyword scorer failed its check (kappa 0.47) |

Item 9's second attempt added a fifth file, measured in `Evals/experiments/item-9b-results.md`:

| File | Cases | Status |
|---|---|---|
| `dev-seeded.jsonl` | 453 seeded from the curated recipes' utilities | out of dev: AFM 3 Core passes 10.4%, under the 25% floor; no measure case |

Ids are `ctx-<kind>-NNN`, `trap-<kind>-NNN`, `ans-<category>-NNN`, `s<shard>-<category>-NNN` and, in `dev-seeded.jsonl`, `r<shard>-<category>-NNN`. The fields by kind are in "Case kinds" in `Evals/README.md`.

- The five files are frozen. Change one only as a correction listed with its reason in its results file: `items-8-9-results.md` for the first four, `item-9b-results.md` for `dev-seeded.jsonl`. Then regrade the saved run without the model (`windfall eval --regrade RUN --grader both --vm`) and report both versions.
- Check every changed case with `.build/release/windfall eval --case-check --file F --against <the other new files>`. It runs the pre-registered gates (shape, G1 to G8, T1, F1, A1 to A3) and R1, added after review, and exits 3 on any failure or incomplete case. The 3 VM cases need `--vm`, and `--gates shape,G1,G2,G3` is the fast pass while drafting. G8 reads the library-side tldr pages from the checkout that "The seed split" in `tools/tldr/README.md` fetches to `~/.windfall/tldr/9b9b9f1c`, or from `--tldr DIR`; without them it cannot run, and the check exits 3. For held-out requests it prints only a count.
- When `slice-tags-match` disagrees with a case in one of these files, do not update its `slices` the way step 5 of "Adding a dev case" does for `Evals/dev.jsonl`. Stop and ask the owner, or make the change as a listed correction, as the six stdin cases' slices were. `suite contamination --features tldrLibrary` fails the gate on 94 cases: 90 in `dev-synth.jsonl`, because the stored tldr import predates the seed split, and 4 in `dev-seeded.jsonl` (r4-git-003, r4-git-013, r4-git-014 and r5-disk-006). That failure is known, and it is no reason to edit them.
- Anchor the patterns of a stdin case (`^...$`), so a command that reads a file from the listing or takes stray operands fails. The unanchored first version passed `sort -nr 13 5 42 7` and `grep -v '^$' output.log`. For stdin cases, trust execution over the patterns.
- Near misses should include the mistakes the model makes, not only textbook ones: file operands from the fixture listing, junk arguments, and `curl` to an invented URL.

## Fixing a wrong verdict

A wrong verdict found by running the command the model gave is a scoring fix, not tuning.

1. Run the command and the reference in the sandbox and decide by what each does.
2. Change the pattern, and write the reason in the case's `notes` ("Scoring fix (...)").
3. Add the command with its verdict to `rows` in `Tests/WindfallCLITests/EvalScoringRegressionTests.swift` as `(passes: Bool, id: String, command: String)`. Every row must keep its verdict when patterns change.

## Golden and hash pitfalls

- `caseSHA256` covers a case without its grading-only fields, so adding `references`, `mode`, `nearMiss` and the rest leaves `--compare` against `Evals/baselines/` working. A change to `request`, patterns, `slices` or any other field changes the hash, and `--compare` lists the case under changed definitions.
- `EvalFixtureGoldenTests` pins every dev and test case's context and hash. A new case or a change to a non-grading field fails it. Its data file says not to regenerate it to make a test pass, and it holds every test case's context. Stop and ask the owner before recording it again.
- A filter that drops whatever a gate blames makes that gate pass by construction. Do not write one.
- Rejecting a correct command is as bad as passing a wrong one. When a correct form once failed, add it to `alsoCorrect` so `--grader-check` keeps it passing.

## Rules from Evals/README.md

- Test cases never become recipes and never reach prompts, examples or optimizer feedback. If tuning ever touched a test failure, replace those cases.
- Measure cases never become recipes. If one turns out to be in the library, report it; the owner picks a replacement by the same rule instead of growing the slice.
- Fix a new test contamination hit by replacing the case, not by rewording it toward the same recipe.
- Replace a baseline in `Evals/baselines/` only on purpose (OS or model update, eval data change, release), and say which in the commit message.
