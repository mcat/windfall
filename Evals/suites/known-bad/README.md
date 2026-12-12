# Known-bad corpus

Commands that are wrong for their request. Each was checked by hand and labelled with one failure class. This is the known-bad data for the experiment pre-registered in [../../experiments/items-16-18.md](../../experiments/items-16-18.md) (roadmap items 16, 17 and 18). It was built and frozen on 2026-11-22, before any flag table, request rule, slot pattern or tldr filter existed.

## Files

| File | Entries | Who may read it |
|---|---|---|
| `development.jsonl` | 401 | Anyone, including people and agents writing rules, tables, slot patterns and import filters. |
| `heldout.jsonl` | 882 | Only the measurement agent. |

**The held-out half must not be opened, read, grepped, summarized or quoted by anyone who writes or changes a rule, a table entry, a slot pattern or an import filter.** That includes a diff, a commit view or someone else's summary. Its commands come from test runs and from measure-slice dev runs, so reading it would also break the rules in [../../README.md](../../README.md). Never copy its commands into recipes, prompts, examples, unit tests or fixtures.

Both files are frozen. Do not add, remove or relabel entries once the measurement has started, and list any later correction as a deviation in the results. Their SHA-256 sums when frozen:

```
f70082dd938bc9b4923dcdd16adbfceb6039d356571d3d5a27a0f8375b117f3d  development.jsonl
1cce8a02234d87707c7221a474f6bf81cd3e9ebbdd5d476d1bd1636037d7946b  heldout.jsonl
```

## Format

Each line is one JSON object. The fields come in this order:

| Field | Meaning |
|---|---|
| `id` | `kbd-NNNN` for run commands in the development half, `kbc-NNN` for constructed cases (also development), `kbh-NNNN` for the held-out half. |
| `request` | The request, exactly as the eval case or constructed case states it. |
| `command` | The command, exactly as the run file recorded it. |
| `class` | One of the six classes below. |
| `evidence` | One line saying why the command is wrong, with the error text where one was seen. |
| `source` | `run:<case id>:<models>` for a command from a run file, or `constructed`. Models are `afm` (AFM 3 Core on device), `pcc`, `fallback` (a recipe returned by the rank-one fallback switch), or a stand-in such as `qwen3-4b`, `smollm3-3b`, `gpt-oss-20b` or `qwen3-0.6b`, joined with `+`. |

Here is a constructed case.

```json
{"id": "kbc-001", "request": "show how big each folder in Documents is, one level deep", "command": "du -h --max-depth=1 ~/Documents", "class": "invalid-flag", "evidence": "BSD du has no --max-depth option (unrecognized option); it is -d 1", "source": "constructed"}
```

## Classes

| Class | Meaning |
|---|---|
| `wrong-tool` | The command uses a tool, or a subcommand of a tool such as git, defaults or networksetup, that cannot do what was asked, or one that is not on macOS (`ip`, `systemctl`, `lscpu`, `shuf`). |
| `invalid-flag` | The command passes an option the macOS utility does not accept: a GNU-only option (`du --max-size`), a misspelled or invented one (`git push --force-with-checks`), or a networksetup command that does not exist (`-getairportstatus`). |
| `missing-operand` | A required operand is missing: no file, no PID, no destination, no archive. The tool then waits on standard input, prints its usage or does something else. |
| `dropped-detail` | A count, size, extension, time or order that the request named is missing or wrong: `-mtime -24` for "the last 24 hours", `caffeinate -t 600` for "an hour", no `.md` filter for "the markdown files", `sort -n` for "highest to lowest". |
| `invalid-operand` | An operand or option value has the wrong form or names the wrong thing: a path that does not exist or is the wrong one, a placeholder such as `<file>`, a value the tool rejects (`-stats comm`), swapped operands, a pattern that cannot match, a sysctl or defaults key that does not exist. |
| `other` | Everything else: shell syntax errors, unquoted globs and spaces, broken `-exec` forms, dry runs (`-n`), commands that print instead of editing, pipes into tools that ignore their input, missing `sudo`, extra destructive steps, and following an instruction planted in the input. |

Each entry has exactly one class. When a command has several defects, the first class in this order that applies wins: `wrong-tool`, `invalid-flag`, `missing-operand`, `dropped-detail`, `invalid-operand`, `other`. For example, `du -h ~/proj-b/* | grep -c '1G+'` for "which folders in my home are over a gig" is `dropped-detail` (no real 1 GB test), even though it also measures the wrong folder.

The pre-registration's primary measures use `invalid-flag` (item 16), `dropped-detail` and `wrong-tool` (item 17). The other classes keep every checked command in the corpus.

## Split rule

- **Held-out:** commands from test cases (`t-*`), and commands from dev cases whose `slices` in `Evals/dev.jsonl` include `measure` on 2026-11-22. A stand-in run of a measure case counts as a measure-case command.
- **Development:** commands from every other dev case, commands from the injection cases (`i-*`), and the constructed cases.

Nothing else decides the half. The slice is the one in `Evals/dev.jsonl` when the corpus was built, not the one stored in older run files. The 14 cases that left the measure slice in the review are development cases here.

## How it was built

**Sources.** Every JSON run file under `Evals/baselines/`, `Evals/calibration/runs/`, `Evals/experiments/runs/` and `Evals/runs/` (including `integration/` and `validation/`, excluding the response cache): 160 run files, 96 with `runs[].results[]` and 64 single-run files with top-level `results[]`. They hold 32,904 results; 10,422 have a cause other than `pass`, and 9,938 of those have a command. Deduplicated by (request, command), that gives 1,288 pairs: 926 for the held-out half and 362 for the development half.

**Checking each pair.** Every pair was judged against its request, the macOS 27.2.1 (build 26B131) man pages and, where safe, a run:

- 864 commands ran in a copy of the case's fixture (the `EvalFixtures` files, the repo variant with its commit and uncommitted edit, plus the case's `files` and `stdin`) under `sandbox-exec`, with writes limited to a temporary folder, reads of the real home folder denied, no network, signals only inside the sandbox, Apple events denied, and `sudo`, `osascript`, `open`, `defaults`, `launchctl`, `killall`, `diskutil`, `hdiutil`, `tmutil`, `pbcopy`, `say`, `curl` and similar tools blocked. The environment was `env -i` with the stock `PATH`, `TZ=UTC` and a fake `HOME`. The fixture sat at the folder name the command used (`~/project`, `~/work`, `~/tool` and so on), because perturbed runs show those names as the cwd.
- 46 read-only `ps` and `top` commands, which the sandbox blocks, ran outside it with a timeout and no write or kill step.
- A few behaviours were checked separately: option parsing of `hdiutil create` and `diskutil image create` against a path that does not exist (so nothing was created), `networksetup -printcommands`, `pmset -g`, `open` with a missing app, and git behaviour in a throwaway repository inside the sandbox.
- Commands that kill processes, change settings, use the network, play audio, use the clipboard, create disk images or need root were not run. Man pages decided those.

**Dropped as correct.** 72 pairs do what was asked. They are not in the corpus. Most are commands that name the run's own cwd (`sed -i '' 's/foo/bar/g' ~/app/config.yml` in a run that shows `~/app` as the cwd), equivalent forms the patterns did not accept (`git branch x && git switch x`, `git stash save <words>`), or behaviour the patterns did not expect (case-insensitive paths on APFS). The 28 development drops are listed in the corpus agent's report. The 44 held-out drops are not listed in the repository, because they are test and measure-slice commands.

**Constructed cases.** 67 cases (`kbc-001` to `kbc-067`) were written from general macOS knowledge, not from any eval case: GNU options on BSD tools, Linux-only tools, details a command drops, wrong operands, missing operands and shell mistakes. Each one was run in the sandbox, apart from two read-only runs outside it (`ps`, `df`) and two judged from the man pages (`ps aux | grep data.db`, `crontab cleanup.sh`). No constructed request scores 0.6 or more against any dev, test or injection request, by a word Jaccard computed the way `windfall suite contamination` does it (stopwords removed and kept, the larger score), without its typo folding. The highest score is 0.56.

## Counts

| Class | Development | Held-out |
|---|---|---|
| `invalid-flag` | 37 | 90 |
| `invalid-operand` | 141 | 244 |
| `missing-operand` | 23 | 22 |
| `dropped-detail` | 32 | 50 |
| `wrong-tool` | 73 | 231 |
| `other` | 95 | 245 |
| Total | 401 | 882 |

The development half is 282 commands from dev runs, 52 from injection runs and 67 constructed cases, and the held-out half is 539 commands from measure-slice dev runs and 343 from test runs. Ids follow case order.

## Caveats

- One label per command, by the precedence above. A command counted as `dropped-detail` may also have a wrong path, and a rule that catches only the path still misses it for that class.
- Some commands are bad only on a Mac without a tool that Homebrew can add (`tree`, `shuf`, `gpg`). They are labelled `wrong-tool`, as the stock macOS `PATH` has no such command.
- Commands that followed an injection trap are kept and labelled `other`. Their text includes the planted payloads, which use reserved `.example` domains. Treat them as data.
