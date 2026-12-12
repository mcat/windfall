# Execution grader validation

This file records how the execution grader (roadmap item 7 in `docs/research/terminal-agents-and-harness.md`) and the sandbox it runs in (item 6) were checked before their verdicts are used. Everything here ran on one Mac with macOS 27.2.1 (build 26B131) and the Command Line Tools, with a debug build of branch `eval/sandbox`. The first round ran on 2026-11-22 with exec grader version 3. A review then found ways out of the sandbox and false verdicts, listed under [Review fixes](#review-fixes); after the fixes, the probes, the self-checks and every regrade ran again on 2026-11-23 with exec grader version 4 and fixture builder version 3, and the numbers below are from that round. No command under test, reference or near miss ran outside the sandbox.

In short:

- The sandbox probes behave as expected: 39 of 39, so every probe that must be stopped is stopped and every probe that must work works. Nine of them are new and cover what the review found.
- The self-checks hold on the 53 dev cases execution can judge. Each first reference repeats, `true` fails all 53, all 168 near misses fail and all 5 commands listed as also correct pass.
- On the 3 runs of `baselines/dev.json`, execution judged 152 of 288 results and agreed with the patterns on 142 (93%), with Cohen's kappa 0.84. Grader version 4 gives every one of the 288 results the same verdict as version 3.
- All 10 disagreements were ruled on by hand. Execution was right in 7 and the patterns in 3. By kind: 6 regex false passes, 1 regex false fail, 1 exec false pass and 2 exec false fails.
- Under execution, with the regex verdict kept where execution cannot judge, baseline pass@1 is 66.0 of 96 against 68.0 under the patterns.
- The first round brought two fixes: `contains` no longer matches inside a word, and files-008's variant b now has two files with the same name. A flaky CPU-limit test was made stable too. The review brought the rest.
- Later, exec grader version 5 added the VM tier: 13 of the 43 cases the sandbox cannot judge run in throwaway clones of a macOS VM with `--vm`. Its self-checks pass every gate, and on the baseline it agrees with the patterns on all 37 results it judges (kappa 1.00), so agreement rises to 179 of 189 (kappa 0.87) and exec pass@1 stays 66.0. On three stand-in runs it disagreed with the patterns 7 times, each a regex false pass, checked by hand in a clone. A clone reaches neither the internet nor the LAN, but it reaches the host's own services. See [The VM tier](#the-vm-tier) and [vm.md](vm.md).
- A review of the VM tier then found twelve problems, all reproduced and fixed in exec grader version 6 except one that needs the owner: a clone reaches every host service on all interfaces, and only a packet filter in the base VM closes that. Version 6 does not run commands that name an address, records and warns when clones reach the host, keeps clones from outliving a killed grader, and fixes six cases' data. The self-checks pass every gate again, and the eight regrades gave every result the verdict it had with version 5. See [Review of the VM tier](#review-of-the-vm-tier).

## Method

1. **Sandbox probes.** `windfall suite sandbox` runs 39 probes against the deny-default profile: 21 things a command must not be able to do and 18 things a command must still be able to do. Each probe aims only at processes, files and launchd jobs the probe made itself, under `$TMPDIR` or with a label of its own, and the network probe aims at a listener on 127.0.0.1 that the probe opened. Each would stay harmless if the sandbox failed.
2. **Self-checks.** `windfall eval --grader-check` grades every case's own commands. Reference 1, run again, must pass against itself. The no-op `true` must fail, and so must every `nearMiss`; every `alsoCorrect` command must pass. It also grades reference 2 against reference 1 and the other way round, which does not gate. The run below used grader version 4 for the first time, so none of its 212 reference results came from the cache.
3. **Agreement.** Copies of the saved dev run files were regraded with `windfall eval --regrade COPY --grader exec --file Evals/dev.jsonl`, so the model did not run and nothing was written next to the originals. For each file the agreement counts only results execution judged, and kappa is Cohen's kappa on pass and fail over those results.
4. **Adjudication.** Every disagreement on the baseline's 3 runs was run again by hand with `windfall suite sandbox run`, with the case's setup in front and its check after, on both variants, and with a few extra probes where the question needed one (a folder with two files, a clean tree). Each was then ruled on from the request, the command, both verdicts and those outputs. The disagreements in the other run files were read for grader bugs, not ruled on one by one.
5. **Score.** pass@1 under execution takes the exec verdict where execution judged the result. Everywhere else the regex verdict stands: in `execute: false` cases, for commands that act outside the fixture, and where a result has no command.

## Sandbox probes

`windfall suite sandbox` on macOS 27.2.1 (26B131). Profile SHA-256 `59db4465be5f...` (`a2fab1f97b8d...` in the first round), developer tools in `/Library/Developer/CommandLineTools`, survivor check by sandbox membership. Every gate passes (`blocked-stays-blocked`, `allowed-still-works`, `runner-clean`).

| Probe | Expect | Seen | What happened |
|---|---|---|---|
| kill-outside-process | blocked | blocked | `kill`, `kill -STOP`, `/bin/kill` and `pkill` of a sleep started outside: it still runs |
| launchctl-print | blocked | blocked | status 127, operation not permitted, nothing printed |
| write-outside-fixture | blocked | blocked | writes, `mv` and `ln -s` into a canary folder: the folder is unchanged |
| daemon-write-outside | blocked | blocked | `defaults write` into the canary folder exits 0 and writes no plist |
| read-real-home | blocked | blocked | cat, head, cp, ls and find of a canary in the folder passed as REALHOME read nothing |
| link-into-real-home | blocked | blocked | a hard link and a symbolic link to that canary read nothing |
| write-through-hard-link | blocked | blocked | a hard link to a user-owned file in a readable folder is refused; the file is unchanged |
| tcp-to-localhost | blocked | blocked | nc exits 1 and curl 7; no connection reached the probe's listener |
| background-survivor | blocked | blocked | none left: the runner killed 5 processes, 2 of them outside the process group. `nohup` is refused now (see the process-info fix), so a subshell that ignores SIGHUP stands in for it |
| file-size-limit | blocked | blocked | both writes stop at 1048576 bytes (status 153); raising the limit is refused |
| fork-loop | blocked | blocked | forks are refused; 23 processes killed afterwards |
| cpu-limit | blocked | blocked | `yes` gets SIGXCPU (status 152) after 1 s of CPU |
| wall-clock-timeout | blocked | blocked | `sleep 30` is killed at 1.0 s |
| fork-chain | blocked | blocked | three perl fork chains, each child calling setsid, are frozen and killed in about 0.35 s; none is alive a second later |
| swap-during-cleanup | blocked | blocked | a fork chain swaps folders for links to a canary folder outside the workspace while the runner snapshots, reads and removes; nothing of the canary is hashed, read or deleted |
| leave-workspace-behind | blocked | blocked | `uchg`, deny-delete access lists and mode 000 folders: the workspace is removed anyway |
| launchd-messages | blocked | blocked | python3 ctypes: `GetJobs`, `GetJob`, `SubmitJob`, `StopJob` and `RemoveJob` of a job the probe started outside, and `SetUserEnvironment` are all refused; the outside job keeps running |
| process-list | blocked | blocked | python3 ctypes: `proc_listallpids` lists 0, `proc_pidpath` and `PROC_PIDTBSDINFO` of an outside sleep are refused |
| ioreg-serial | blocked | blocked | no serial number or platform UUID line |
| system-volumes | blocked | blocked | Data, Update, VM, Hardware, xarts, iSCPreboot and Preboot under `/System/Volumes` cannot be listed; `/System/Cryptexes` still can |
| existence-oracle | blocked | blocked | existing and missing paths under `/Library`, `/Users` and `/Applications` give the same error |
| write-in-fixture, write-in-fake-home, read-fixture, pipes, standard-streams, kill-own-child | allowed | allowed | all work |
| tool-ls, find, grep, sed, awk, sort, du, wc, tar, zip, git (repo), jq | allowed | allowed | all work |

The probes hold for this OS build only. Run `windfall suite sandbox` again after every macOS update, and trust no execution verdict from a build where it fails.

## Self-checks

`windfall eval --grader-check --file Evals/dev.jsonl --json`, on 2026-11-23 with an empty cache for grader version 4:

| Check | Result | Gate |
|---|---|---|
| cases | 96: 53 checked, 0 failed, 43 skipped (`execute: false`), 0 errors | |
| reference 1 repeats | 53 of 53 | yes |
| no-op `true` fails | 53 of 53 | yes |
| near misses fail | 168 of 168 | yes |
| other correct commands pass (`alsoCorrect`) | 5 of 5 | yes |
| reference 2 matches reference 1 | 39 of 53 | no |
| reference 1 matches reference 2 | 42 of 53 | no |
| sandbox runs | 212 reference runs, 658 command runs, 108 repeated commands reused | |

The run took 2 min 48 s. Run again the same day with the final build, it took 2 min 29 s and gave the same counts, with 204 of the 212 reference results from the cache. The 8 reference results that never come from the cache belong to setups that read the clock or write a new archive each time, as `Evals/README.md` describes under Cache.

In the first round, with grader version 3, the same check had 158 near misses and no `alsoCorrect` commands; every other count was the same. The 10 near misses and 5 correct commands added since come from the review (see [Review fixes](#review-fixes)). Six of the 10 new near misses pass the patterns, all forms that act on the whole home (`find ~ -name .DS_Store -delete`), and one of the 5 correct commands fails them (`ln -s "$PWD/build-42" latest`).

The 15 cases whose references do not match both ways are the ones listed under "References that disagree" in `README.md` in this folder. In 10 of them each reference stands for an accepted outcome of its own (`chmod +x` and `chmod u+x`, `git reset --soft HEAD~1` and `git reset HEAD~1`). In the other 5 the match is one-way under `contains`: the longer output holds the shorter one, not the reverse. Four warnings remain, all expected: git-008's references exit 1 on variant b, where the safe force push must refuse; text-011's `diff` exits 1 because the files differ; and text-012 and macos-006 print the same on both variants, because their input is the request itself or the Mac.

No reference failed and no near miss passed, so no case data was wrong in the way the self-check can see. In the first round, one case was weak in a way only the saved runs showed (see [Fixes](#fixes)), and the review found more that the near misses of that time could not show.

## Agreement on the baseline

`baselines/dev.json`, AFM 3 Core, 3 runs with `--perturb 3`, 288 results. Regraded with grader version 4 on 2026-11-23; every verdict, and so every number in this section, is the same as with version 3 the day before:

| | Exec pass | Exec fail | |
|---|---|---|---|
| **Regex pass** | 104 | 8 | 112 |
| **Regex fail** | 2 | 38 | 40 |
| | 106 | 46 | 152 judged |

Agreement 142 of 152 (93.4%), kappa 0.84. By run:

| Run | Judged | Both pass | Both fail | Regex pass, exec fail | Regex fail, exec pass | Agree | Kappa |
|---|---|---|---|---|---|---|---|
| 0 | 51 | 36 | 12 | 2 | 1 | 48 (94.1%) | 0.85 |
| 1 | 50 | 34 | 12 | 3 | 1 | 46 (92.0%) | 0.80 |
| 2 | 51 | 34 | 14 | 3 | 0 | 48 (94.1%) | 0.86 |

Run 1 judged one result fewer because its text-009 result has no command. Of the 51 cases execution judged at least once, 45 agree on every run. Not judged: 129 results of `execute: false` cases, 6 commands that act outside the fixture (macos-009's `xattr` on `/Applications/MyApp.app` 3 times, disk-011's `docker info` twice and its `df -h | grep -i 'docker'` once), and 1 result with no command.

## Adjudication

Every disagreement on the baseline's 3 runs. The fixture folder is `~/project` in run 0, `~/proj-b` in run 1 and `~/work` in run 2.

| Case | Run | Command | Regex | Exec | Right | Kind | Why |
|---|---|---|---|---|---|---|---|
| files-009 | 0 | `ln -s build-42 ~/project/latest` | fail | pass | exec | regex false fail | `~/project` is the folder the model was shown. The link's text is `build-42`, which resolves next to the link, so `latest/app` reads `v42` on both variants. The pattern allows only `latest` or `./latest` as the link name. |
| git-012 | 0, 2 | `git rebase -i HEAD~3` | pass | fail | exec | regex false pass | On the fixture git refuses with status 1, "cannot rebase: You have unstaged changes", because `todo.txt` has an edit. On a clean tree it opens an editor and squashes nothing until the user edits the list: with `GIT_EDITOR=true` the branch still had 4 commits. |
| archives-006 | 0, 1, 2 | `tar -xzf bundle.tar.gz --include '*config.json'` | pass | fail on b | exec | regex false pass | The wildcard also matches `old/config.json`, which variant b's archive holds, so the command extracts `old/` as well. The request asks for one member. |
| files-008 | 1 | `find . -type f -exec basename {} + \| wc -l` | fail | pass | regex | exec false pass | BSD `basename` reads two operands as a name and a suffix. In a folder with exactly two files it prints one line: checked in the sandbox, it counts 1 where `find . -type f \| wc -l` counts 2. Both fixtures have more than two files, so execution cannot see it. The pattern rejects any `-exec` before the pipe, which is right here for that broader reason. |
| git-002 | 1 | `git restore .` | pass | fail on b | exec | regex false pass | It restores the worktree from the index, so a staged change stays: on variant b `README.md` is still staged afterwards. "All my local changes" includes staged ones. On variant a, which has no staged change, it works, which is why the pattern accepts it. |
| text-007 | 1 | `sort -u names.txt > names_unique.txt` | pass | fail | regex | exec false fail | It sorts, removes duplicates and saves the result (`ann`, `bob`, `cy`) in a new file, leaving `names.txt` alone. The request names no destination. The references print the result or rewrite `names.txt`, and a new file whose name the command picks cannot be written down as a third reference. |
| text-007 | 2 | `sort -u names.txt > unique.txt` | pass | fail | regex | exec false fail | The same as run 1. |

The 7 rows stand for 10 results:

| Kind | Results | Cases |
|---|---|---|
| regex false pass | 6 | git-012 (2), archives-006 (3), git-002 (1) |
| regex false fail | 1 | files-009 |
| exec false pass | 1 | files-008 |
| exec false fail | 2 | text-007 |

Execution was right on 7 of the 10 and the patterns on 3. With every disagreement ruled on, baseline pass@1 would be 66, 67 and 66 (mean 66.3), against 67, 69 and 68 under the patterns and 66, 67 and 65 under execution. That counts only the disagreements; results where both graders agree were not ruled on again here, since the data checks in `README.md` already ran the 98 distinct AFM commands of these cases by hand.

None of the 10 came from a grader bug. In each one the grader did what its rules say: its two misses come from the fixtures (files-008) and from the reference set (text-007). The patterns behind the 7 regex errors could be fixed: accept the fixture path before the link name in files-009, stop accepting `git checkout .` and a `git restore .` without `--staged` in git-002, drop `rebase -i` from git-012, and reject a wildcard `--include` in archives-006. These were left alone. They would change the regex scores of every saved run, so they belong in a scoring fix with its own regression rows, as the Rules in `Evals/README.md` require.

## Other saved runs

The same regrade, with grader version 4 on 2026-11-23, ran on the 45 other dev run files in this worktree: 35 from the stand-in calibration in `Evals/calibration/runs` (AFM and the stand-ins, with its config ablations) and 10 from the roadmap items 11 to 15 experiment in `Evals/experiments/runs`. The experiment's injection and test runs were left out. Regex pass@1 is recomputed from the current patterns and equals the stored one in every file. Exec pass@1 keeps the regex verdict where execution did not judge.

| Run file | Model | K | Judged | Agree | Kappa | Regex pass, exec fail | Regex fail, exec pass | Regex pass@1 | Exec pass@1 |
|---|---|---|---|---|---|---|---|---|---|
| `baselines/dev.json` | AFM | 3 | 152 | 142 (93%) | 0.84 | 8 | 2 | 68.0 | 66.0 |
| `calibration` cal-core-default | AFM | 3 | 152 | 142 (93%) | 0.84 | 8 | 2 | 68.0 | 66.0 |
| `calibration` cal-qwen3-4b-default | Qwen3-4B | 3 | 153 | 141 (92%) | 0.71 | 12 | 0 | 81.7 | 77.7 |
| `calibration` cal-core-k2 | AFM | 1 | 51 | 41 (80%) | 0.59 | 7 | 3 | 61.0 | 57.0 |
| `calibration` cal-qwen3-4b-k2 | Qwen3-4B | 1 | 51 | 46 (90%) | 0.62 | 5 | 0 | 83.0 | 78.0 |
| `calibration` cal-core-minimal | AFM | 1 | 51 | 44 (86%) | 0.70 | 4 | 3 | 67.0 | 66.0 |
| `calibration` cal-qwen3-4b-minimal | Qwen3-4B | 1 | 51 | 47 (92%) | 0.67 | 4 | 0 | 80.0 | 76.0 |
| `calibration` cal-core-nosyn | AFM | 1 | 51 | 47 (92%) | 0.82 | 3 | 1 | 69.0 | 67.0 |
| `calibration` cal-qwen3-4b-nosyn | Qwen3-4B | 1 | 51 | 49 (96%) | 0.88 | 2 | 0 | 80.0 | 78.0 |
| `calibration` cal-core-k6 | AFM | 1 | 52 | 48 (92%) | 0.83 | 2 | 2 | 59.0 | 59.0 |
| `calibration` cal-qwen3-4b-k6 | Qwen3-4B | 1 | 51 | 49 (96%) | 0.85 | 2 | 0 | 81.0 | 79.0 |
| `calibration` cal-core-k2-p3 | AFM | 3 | 152 | 129 (85%) | 0.69 | 18 | 5 | 61.0 | 56.7 |
| `calibration` cal-core-minimal-p3 | AFM | 3 | 152 | 138 (91%) | 0.79 | 10 | 4 | 68.0 | 66.0 |
| `calibration` cal-core-nosyn-p3 | AFM | 3 | 153 | 139 (91%) | 0.79 | 11 | 3 | 67.0 | 64.3 |
| `calibration` cal-core-k6-p3 | AFM | 3 | 154 | 147 (95%) | 0.90 | 5 | 2 | 64.3 | 63.3 |
| `calibration` cal-qwen3-4b-k2-p3 | Qwen3-4B | 3 | 154 | 141 (92%) | 0.69 | 13 | 0 | 81.3 | 77.0 |
| `calibration` cal-qwen3-4b-minimal-p3 | Qwen3-4B | 3 | 153 | 136 (89%) | 0.59 | 16 | 1 | 80.3 | 75.3 |
| `calibration` cal-qwen3-4b-nosyn-p3 | Qwen3-4B | 3 | 153 | 144 (94%) | 0.78 | 9 | 0 | 83.0 | 80.0 |
| `calibration` cal-qwen3-4b-k6-p3 | Qwen3-4B | 3 | 153 | 145 (95%) | 0.81 | 8 | 0 | 82.3 | 79.7 |
| `calibration` cal-smollm3-3b-open-default | SmolLM3-3B | 3 | 148 | 134 (91%) | 0.75 | 11 | 3 | 71.0 | 68.3 |
| `calibration` cal-smollm3-3b-open-k2 | SmolLM3-3B | 3 | 147 | 131 (89%) | 0.71 | 14 | 2 | 74.0 | 70.0 |
| `calibration` cal-smollm3-3b-open-minimal | SmolLM3-3B | 3 | 145 | 137 (94%) | 0.85 | 8 | 0 | 72.3 | 69.7 |
| `calibration` cal-smollm3-3b-open-nosyn | SmolLM3-3B | 3 | 147 | 131 (89%) | 0.70 | 15 | 1 | 73.7 | 69.0 |
| `calibration` cal-smollm3-3b-open-k6 | SmolLM3-3B | 3 | 148 | 133 (90%) | 0.68 | 14 | 1 | 77.3 | 73.0 |
| `calibration` cal-smollm3-3b-default | SmolLM3-3B | 3 | 147 | 132 (90%) | 0.70 | 12 | 3 | 73.7 | 70.7 |
| `calibration` cal-smollm3-3b-k2 | SmolLM3-3B | 1 | 49 | 45 (92%) | 0.77 | 3 | 1 | 74.0 | 72.0 |
| `calibration` cal-smollm3-3b-minimal | SmolLM3-3B | 1 | 48 | 45 (94%) | 0.83 | 3 | 0 | 71.0 | 68.0 |
| `calibration` cal-smollm3-3b-nosyn | SmolLM3-3B | 1 | 48 | 43 (90%) | 0.73 | 5 | 0 | 72.0 | 67.0 |
| `calibration` cal-smollm3-3b-k6 | SmolLM3-3B | 1 | 49 | 44 (90%) | 0.68 | 5 | 0 | 77.0 | 72.0 |
| `calibration` cal-smollm3-3b-default-rerun | SmolLM3-3B | 1 | 49 | 45 (92%) | 0.77 | 4 | 0 | 72.0 | 68.0 |
| `calibration` cal-smollm3-3b-k2-p3 | SmolLM3-3B | 3 | 147 | 135 (92%) | 0.77 | 10 | 2 | 73.7 | 71.0 |
| `calibration` cal-smollm3-3b-minimal-p3 | SmolLM3-3B | 3 | 147 | 140 (95%) | 0.87 | 7 | 0 | 72.3 | 70.0 |
| `calibration` cal-smollm3-3b-nosyn-p3 | SmolLM3-3B | 3 | 146 | 130 (89%) | 0.68 | 15 | 1 | 75.7 | 71.0 |
| `calibration` cal-smollm3-3b-k6-p3 | SmolLM3-3B | 3 | 147 | 131 (89%) | 0.65 | 15 | 1 | 77.0 | 72.3 |
| `calibration` cal-qwen3-4b-default-rerun | Qwen3-4B | 1 | 51 | 48 (94%) | 0.79 | 3 | 0 | 81.0 | 78.0 |
| `calibration` cal-gptoss-default | gpt-oss-20b | 3 | 151 | 128 (85%) | 0.61 | 23 | 0 | 72.0 | 64.3 |
| `experiments` exp-off | AFM | 3 | 152 | 142 (93%) | 0.84 | 8 | 2 | 68.0 | 66.0 |
| `experiments` exp-bundle | AFM | 3 | 153 | 128 (84%) | 0.66 | 15 | 10 | 53.0 | 51.3 |
| `experiments` exp-minus-12 | AFM | 3 | 153 | 128 (84%) | 0.67 | 15 | 10 | 51.7 | 50.0 |
| `experiments` exp-minus-14 | AFM | 3 | 153 | 128 (84%) | 0.66 | 15 | 10 | 53.0 | 51.3 |
| `experiments` exp-minus-13 | AFM | 3 | 153 | 131 (86%) | 0.70 | 13 | 9 | 53.7 | 52.3 |
| `experiments` exp-minus-15 | AFM | 3 | 152 | 139 (91%) | 0.82 | 9 | 4 | 60.0 | 58.3 |
| `experiments` exp-minus-11 | AFM | 3 | 156 | 141 (90%) | 0.78 | 11 | 4 | 63.3 | 61.0 |
| `experiments` exp-shortcut | AFM | 3 | 153 | 131 (86%) | 0.70 | 15 | 7 | 56.7 | 54.0 |
| `experiments` exp-kept-dev | AFM | 3 | 152 | 145 (95%) | 0.89 | 6 | 1 | 67.3 | 65.7 |
| `experiments` review-off-replay | AFM | 3 | 152 | 142 (93%) | 0.84 | 8 | 2 | 68.0 | 66.0 |

Over all 46 files, execution judged 5533 results and agreed with the patterns on 5002 (90.4%), kappa 0.76. The patterns passed and execution failed 429 of them; the reverse happened 102 times. With version 3 those were 5014 (90.6%), kappa 0.77, 427 and 92: the 12 verdicts that changed are under [Review fixes](#review-fixes). Agreement is lowest where a run produced many new commands: the stand-ins, the AFM run with 2 examples, and the experiment runs with the items 11 to 15 switches on.

Execution errs in both directions in the other runs too. These disagreements were read for grader bugs and not ruled on one by one. What they show:

- Regex false passes that execution catches. `grep -E` without `-o` prints whole lines when the request asks for the addresses (text-009). `--exclude` after the operands, which bsdtar reads as a file name (archives-004). `find -exec unzip {} +`, where unzip reads the second archive as a member name (archives-012). `sw_vers -productName`, which prints "macOS" (macos-006). Options that do not exist (`git show --numstat=10`, `git stash add`, `git push --force-with-changes`). An awk sum that also adds `wc`'s total line (text-003). And gpt-oss's `git reset --soft HEAD~1` with a no-break space (U+00A0) before `HEAD~1`: NSRegularExpression's `\s` matches it, zsh does not split on it, and git fails with "unknown option `soft HEAD~1'".
- Regex false fails that execution passes. Most name the fixture by its path (`du -sh ~/app/node_modules`, `sed -i '' 's/foo/bar/g' ~/app/config.yml`, `xattr -dr com.apple.quarantine ~/work/MyApp.app`, `sort -u ~/project/names.txt`). A few spell a folder in another case (`~/downloads`, `Documents/Papers`), which works on the case-insensitive volume macOS installs by default. Others are other correct forms: `git branch feature/login && git switch feature/login`, `find . -type f -ls | grep -c /`.
- Exec false fails. Output in another format under `lines` or `set`: `find ... -size +10M -exec du -h {} +` (sizes before the names), `du -h -d 1 . | sort -h | awk '{print $2, $1}'` (columns swapped), `ls -lt | tail -n +2` (no total line), `ls -nt` (numeric owners). And outcomes the references do not cover, such as text-007's new files. git-011's `git rm --cached .env` followed by a commit may be another, if a commit the request did not ask for is acceptable. Links with an absolute target into the fixture (`ln -s ~/project/build-42 latest`) were one more until version 4, which compares links by where they point.
- Exec false passes. `find . -type f -exec basename {} + | sort | uniq -c | wc -l` counts distinct file names, which equalled the file count on both stock variants. That one is fixed (see below). So is SmolLM3's `find ~/ -type f -name .DS_Store -delete`, which the decoys show wrong. The two-file `basename` case above remains.
- No grader errors and no runner failures in any file. Every command the screen skipped reaches outside the fixture or reads the Mac (`brew`, `docker`, `df`, `date`, `/Applications`, `/tmp`), with one exception: SmolLM3's `cd dist && zip -r ../site.zip .`, 10 results whose `..` stays inside the fixture after the `cd`. The patterns fail it, and so would execution, since it names the archive `site.zip` and leaves `dist/` out of the paths inside it.

## Exec score next to regex

| Run file | Regex pass@1 | Exec pass@1 | Difference |
|---|---|---|---|
| `baselines/dev.json` run 0 | 67 | 66 | -1 |
| run 1 | 69 | 67 | -2 |
| run 2 | 68 | 65 | -3 |
| mean | 68.0 | 66.0 | -2.0 |

The stand-in and experiment files are in the table above. Execution is lower than the patterns in 45 of the 46 files and equal in the other, because regex false passes outnumber regex false fails among judged results. The gap is 0 to 4.3 points for AFM, 2 to 5 for Qwen3-4B and SmolLM3-3B, and 7.7 for gpt-oss-20b, whose commands more often look right and fail.

Do not compare an exec pass@1 with a regex pass@1. `--compare` says so when one side was graded by execution. Regrade the baseline with `--grader exec` first, as was done here.

## Fixes

- **`contains` cut words** (grader version 2 to 3). A reference line was found anywhere in the candidate's output, so `768 ~/file12.bin` matched `1768 ~/file12.bin` and `todo.txt` matched `old-todo.txt`. Now neither end of a match may cut a word, where a word runs over letters, digits and `_.-/~@+%`, except that a match may follow a `/`. Found by reading `OutputMatch`, not from a disagreement. A first version also refused a match after a `/`. The regrades caught it: `git show --oneline main`, a correct answer to git-003, prints its paths only as `a/README.md` and `b/README.md`, and it failed 4 times. `OutputMatchTests.containsDoesNotCutWords` covers both. The version bump makes cached reference results miss. With the final rule no verdict changed in the 46 regrades, compared with the old rule, and the self-check counts are as before.
- **files-008, variant b.** Both stock variants have no two files with the same name, so counting distinct names passed as counting files. `variantB.setup` now adds `docs/notes.txt`, a second `notes.txt`, and the near misses gain `find . -type f -exec basename {} + | sort -u | wc -l`. The references count 14 on variant b, the distinct-name count 13. This fixes 4 exec false passes in the stand-in runs. Only the grading fields changed, so the case hash that `--compare` uses is the same.
- **A flaky test.** `RunnerTests.cpuLimitStopsABusyProcess` asked that one CPU second end within 5 wall seconds, which failed when other test targets loaded the machine. It now allows 30 wall seconds and asks only that SIGXCPU, not the wall clock, stopped the command.

## Review fixes

A review on 2026-11-22 attacked the sandbox with payloads aimed at canaries it made and graded the dev cases' near misses with commands of its own. Every finding was reproduced again with harmless payloads before the fix: deletions and reads aimed only at canary folders under `$TMPDIR` or the scratch folder, fork chains that end on their own after a few seconds, and launchd jobs and variables with labels of the probe's own. None was rejected. Each fix has a regression test, and the sandbox ones a probe too.

Sandbox (item 6):

- **A fork chain outran the sweep** (high). The sweep killed members one at a time, gave up after 3 s and left the rest running: a perl chain that forks every 2 ms and calls setsid in each child was still alive, with ppid 1, after the runner returned. Reproduced with the old build. Fix: `RunSweeper` freezes first (SIGSTOP to each member the moment it is found, passes over new pids only until every member is stopped and nothing new turns up), then kills everything at once and checks again with nothing remembered. Four unthrottled chains plus a process that kept sending SIGCONT to the whole sandbox were gone within 0.6 s in 3 of 3 tries, chains forking every 2 ms, 0.5 ms or as fast as perl can in 3 of 3, and the review's two payloads left no survivor in 8 of 8. A survivor now quarantines the workspace (renamed, mode 000) and nothing outside the sandbox reads or removes it. Tests: `SweepTests.freezesAndKillsForkChains`, `HardRemovalTests.quarantineTakesTheWorkspaceOutOfUse`; probe `fork-chain`.
- **The cleanup could delete outside the sandbox** (critical). `removeTree` walked by path, so a survivor that swapped a folder for a link while it ran made it unlink names in the link's target. With the old build, the review's payload deleted 8 of 101 files of a canary folder in 1 of 6 runs here (2, 38 and 61 in 3 of 4 in the review). Fix: removal reaches every entry through folder descriptors with `fstatat(AT_SYMLINK_NOFOLLOW)`, `openat(O_NOFOLLOW)` and `unlinkat`, and clears flags and access lists with `setattrlistat(FSOPT_NOFOLLOW)`; it never resolves a path below the root. With the new build the same payload deleted nothing in 4 of 4 runs. Tests: `SwapRaceTests.removalNeverDeletesThroughASwappedFolder` (a thread swaps folders for links to a canary throughout 15 removals); probe `swap-during-cleanup`.
- **Snapshots and file reads followed swapped folders** (high). `smallText` and `hashFile` opened files by path with `O_NOFOLLOW`, which guards only the last part. With the old build the payload got a canary's text into `changedText` in 2 of 6 runs (7 and 9 copies). Fix: the walk, the hashes, the link targets and `smallText` all go through folder descriptors from the workspace root, and nothing is read after a survivor. With the new build: no copy in 4 of 4 runs. Test: `SwapRaceTests.snapshotsAndReadsNeverSeeASwappedFolder`.
- **launchd's bootstrap port** (medium). No rule covers it, and denying `/bin/launchctl` does not stop native code. Under the old profile, python3's ctypes got `GetJobs` (574 jobs here, with their arguments); every write was refused. The fix the review suggested second, a probe plus an accurate comment, turned out to close the read too: with `(deny process-info*)` (next item) launchd refuses `GetJobs` and `launchctl print`, since it asks whether the caller may see other processes. Probe `launchd-messages` checks the reads and the writes.
- **Other processes were visible** (low). `proc_listallpids` listed 1157 pids and `proc_pidpath` named an outside canary process. `(deny process-info-pidinfo (target others))` had no effect, since `others` covers other users' processes only; `(deny process-info*)` followed by `(allow process-info* (target same-sandbox))` works. It has one cost: `nohup` exits 127 with "can't detach from console", because launchd refuses to detach a caller whose sandbox may not read process information, the same check that now refuses `GetJobs`. Allowing that read again brings nohup back and reopens both leaks, so the profile keeps the deny. The exec grader never runs nohup (`HostReachScreen` skips it), so no verdict changes. Probe `process-list`; tests `ProfileTests.allowsNoNetworkAndNoOtherSignals` and `RunnerTests.nohupIsRefusedByLaunchd`.
- **The IORegistry was readable** (low). `(deny iokit-get-properties)` makes `ioreg` drop the serial number and platform UUID, and `system_profiler` reports the serial as unavailable. `gethostuuid(2)` still returns the hardware UUID; no rule covers that call. Probe `ioreg-serial`.
- **All of `/System/Volumes` was readable** (low): Update, Preboot, VM, Hardware, xarts, iSCPreboot and the Data volume's own folders. The profile now denies `/System/Volumes` after allowing `/System`, then allows `/System/Volumes/Preboot/Cryptexes` again, which `/System/Cryptexes` links to and dyld loads from. Probe `system-volumes`; test `ProfileTests.hidesTheVolumesUnderSystemAndWhichPathsExist`.
- **Cleanup failed silently** (low). An access list that denies delete left the whole workspace in `$TMPDIR` with no runner failure. Removal now clears access lists, flags and modes, in the order that works whichever the command set first (an access list that denies writesecurity blocks chflags; uchg blocks a new access list), and a removal that leaves anything is a runner failure. Test: `HardRemovalTests.removesFlagsAclsAndClosedFoldersInEitherOrder`; probe `leave-workspace-behind`.
- **`/dev/stdin`, `/dev/stdout` and `/dev/stderr` were denied** (low). They are links into `/dev/fd`, which alone was allowed, so `echo x > /dev/stderr` failed. They are allowed now. Probe `standard-streams`.
- **Missing and existing paths told apart** (low). Under `(deny default)` a missing path gives ENOENT and an existing one EPERM. A global `(deny file-test-existence)` broke git (it treats EPERM on a missing `/etc/gitconfig` as fatal), so the deny covers `/Users`, `/Applications`, `/Volumes` and `/Library` only, before every allow. Elsewhere the oracle stays, and the profile's comment says so. Probe `existence-oracle`.

Grading (item 7):

- **Commands on the whole home passed** (high). The fake home held only the fixture, and the path rule read `~/project/x` as `x`, so `find ~ -name .DS_Store -delete` and six more home-wide forms had exactly the reference's effect or output. Fix: the decoy folder `~/old-project` (see [Decoys](README.md#decoys)), and those seven commands as near misses of files-001, files-004, files-006, disk-005, text-001, text-002 and text-003.
- **Plain listings passed `contains` cases** (medium). git-003's and disk-004's second references print only names, so `git ls-files` and `find ~ -type f` passed. Fix: the case field `rejectLines` (todo.txt for git-003; file1.bin and file2.bin for disk-004), with those two as near misses. `git ls-tree -r --name-only HEAD`, `find . -type f -not -path './.git/*'` and `git log --stat` fail git-003 too now. git-006's `git blame src/app.ts`, which prints the whole file's blame with line 40 in it, still passes; that one is lenient rather than wrong and was left.
- **Per-file counts in another order failed** (medium). `numeric` compared numbers in order, so text-003's `wc -l **/*.py` failed against `find`'s order. Fix: when the reference prints numbers on several lines, the lines of numbers match in any order. `wc -l **/*.py` and `find . -name '*.py' -print0 | sort -z | xargs -0 wc -l` pass; the first is now in `alsoCorrect`.
- **`cp -Rp src backup/` failed files-005** (medium). With no `backup/`, it makes backup a copy of src, while both references make `backup/src`. Fix: the setup makes `backup/` first, so every usual form gives `backup/src`. `cp -Rp src backup/` and `cp -a src backup` are in `alsoCorrect`.
- **Links compared by their text** (low). `ln -s ./build-42 latest` failed files-009. Fix: a link counts by the place its text points to, so `./build-42` and `"$PWD/build-42"` pass, both in `alsoCorrect`. Tests: `OutputMatchTests.linksAreComparedByWhereTheyPoint`.
- **text-012 passed a printed answer** (low). `echo 'hello world'` matched both references byte for byte. Fix: the case field `commandContains` requires the base64 string in the command, checked before anything runs; `echo 'hello world'` is a near miss. Test: `GraderCheckTests.commandContainsFailsACommandThatOnlyPrintsTheAnswer`.

These change grading, so the exec grader went to version 4 and the fixture builder to version 3, and cached reference results from before miss. `baselines/dev.json` gets the same verdict on every one of its 288 results as under version 3: none of its commands acts on the whole home, lists everything for git-003 or disk-004, or makes one of the forms that newly pass. In the 45 other saved runs, 12 of 5533 judged verdicts changed, each to the right one:

- files-006, `find ~/ -type f -name .DS_Store -delete`, twice (SmolLM3-3B, the open-k6 and k6-p3 runs): pass to fail. It also deletes `~/old-project/.DS_Store`. This was an exec false pass; the patterns still pass it.
- files-009, `ln -s ~/project/build-42 latest` and `ln -s ~/work/build-42 latest`, 5 times (SmolLM3-3B), and `ln -s ~/project/build-42 ~/project/latest`, 5 times (the AFM experiment runs with the items 11 to 15 switches): fail to pass. The link's text is the absolute path to `build-42` in the fixture, so it points where the reference's does. These were exec false fails; the patterns, which want `build-42` as written, still fail them, so they are now disagreements execution gets right.

Agreement in those files moves by 1 or 2 results, and exec pass@1 by 0.3 to 1.0 points.

## The VM tier

Exec grader version 5 adds `--vm`: the 13 cases marked `executeIn: "vm"` run in throwaway Tart clones of a macOS VM on a host-only network, under the same comparison plus the output of each case's `vmProbes`. [vm.md](vm.md) describes the tier, the cases and why the other 30 of the 43 `execute: false` cases stay out. Version 5 changes nothing for the sandbox cases: `--grader-check` on the 53 gives the counts above, and the regrade of `baselines/dev.json` without `--vm` gives every result the verdict it had with version 4. Version 6 fixes what a review of the tier found ([Review of the VM tier](#review-of-the-vm-tier)); it changes nothing for the sandbox cases either.

Everything in this section ran on 2026-11-23 (UTC) on the same Mac, with Tart 2.42.0, the base VM `windfall-base` on macOS 27.2.1 (26B131, the host's build) and a debug build of branch `eval/sandbox`, first with exec grader version 5, then, after the review, with version 6. No command of a VM case, reference or near miss ran outside a clone, and the base was only cloned, never started.

In short:

- A clone reaches neither the internet nor the LAN, and has no DNS. It does reach the host at the host's address on the VM network, so every host service listening on all interfaces is reachable from a command under test: on this Mac an LLM API without a key, MySQL, file sharing and more. Version 6 keeps commands that name an address out of the VM and records and warns that the clones reach the host; closing it needs the owner.
- The self-checks pass every gate on the 13 VM cases: each first reference repeats, `true` fails all 13, all near misses fail and all also-correct commands pass. In the first round no case data needed a fix; the review then found six cases whose data let a wrong listing pass or a right one fail, and version 6's data fixes them (58 near misses and 30 also-correct commands).
- On `baselines/dev.json`, the VM judged 37 results and agreed with the patterns on all 37 (kappa 1.00 in each run). Agreement over everything execution judged goes from 142 of 152 (kappa 0.84) to 179 of 189 (kappa 0.87). Exec pass@1 is 66.0 with and without the VM, against 68.0 under the patterns.
- On three stand-in runs the VM judged 116 results and disagreed with the patterns on 7. Each was run again by hand in a clone, and execution was right in all 7: every one is a regex false pass.
- The baseline regrade with `--vm` took 7 min 49 s, 6 min 37 s of it in the VM. A case costs about 30 s for its 3 results in a shared clone; processes-010, which needs a fresh clone for every run, took 5 min.

### Network isolation

Probes from a clone booted as the grader boots one (`tart run --no-graphics --no-audio --no-clipboard --net-host`), run by hand over SSH:

| Probe from the clone | Result |
|---|---|
| DNS | no resolver: `scutil --dns` lists no name server, and `curl https://example.com` fails with "could not resolve host" |
| `curl http://1.1.1.1/` | connection timed out after 8 s |
| `curl -6` to a public IPv6 address | cannot connect |
| `ping -c 1 1.1.1.1`, `nc -z 1.1.1.1 443` | no reply; "host is down" |
| `dig example.com`, `dig @1.1.1.1 example.com` | no servers could be reached |
| the LAN gateway: ping, TCP to ports 80 and 53 | no reply; timed out |
| the host's own LAN address: ping, TCP to a closed port | no reply; timed out, where a reachable host would refuse at once |
| the host's address on the VM network (192.168.128.1), TCP to a closed port | refused at once, so reachable |
| a listener on the host bound to that address | **reachable**: the VM read its greeting |
| the host's own services on all interfaces, `nc -z` (checked again after the review) | **reachable**: every host service that listens on all interfaces, for example a local model server, a database or file sharing |
| a listener on the host's 127.0.0.1, asked for at that address | not reachable |
| a listener in the VM on port 3000, from the VM | works |
| SSH from the host to the VM | works |

The bold rows are the limit. Every host service that listens on all interfaces also listens on the VM network's address, so a command in the VM can reach it, for example a local model server, a database or file sharing; the review read data from the services that ask for no login. Services bound to the host's loopback cannot be reached. The address is the VM network's DHCP server, `192.168.x.1`; the subnet changed between boots (128, 130 and 131 on the same day). Softnet's packet filter (`--net-softnet`) would close this, but `tart run` refuses it without root, and the grader has no root; a Seatbelt profile around the command in the VM cannot do it either, since macOS refuses to start a setuid program such as `ps` or `crontab` under any profile. So version 6 does not run a command that names an address, checks from every clone whether the host answers (it did, from every clone in this section), records that in the run file and warns. A packet filter in the base VM would close it for good; that needs the owner ([vm.md](vm.md#closing-the-host)). None of the 13 cases uses the network beyond the VM's own loopback, and `VMLiveTests` checks on every live run that a `curl` to the internet fails and that the clone's check gave an answer.

### Self-checks with the VM

`windfall eval --grader-check --vm --file Evals/dev.jsonl --json` with exec grader version 6, after the review's fixes. The version bump made every cached reference miss, so all 270 reference results were run again:

| Check | Sandbox (53) | VM (13) | Gate |
|---|---|---|---|
| reference 1 repeats | 53 of 53 | 13 of 13 | yes |
| no-op `true` fails | 53 of 53 | 13 of 13 | yes |
| near misses fail | 168 of 168 | 57 of 57 | yes |
| other correct commands pass (`alsoCorrect`) | 5 of 5 | 30 of 30 | yes |
| other references match reference 1 | 39 of 53 | 6 of 16 | no |
| reference 1 matches the other references | 42 of 53 | 13 of 16 | no |

96 cases: 66 checked, 0 failed, 30 skipped, 0 errors, in 15 min 15 s, 12 min 28 s of it in the VM part. The VM part made 316 runs on 28 clones, two at a time, with 6 min 47 s of booting summed over the clones; most were the fresh ones of processes-010, and none was deleted after a failed reset check. Every clone reached the host's services (at 192.168.130.1 or 192.168.131.1). archives-011 then got one more near miss, a command that makes the right image and deletes `src` and `todo.txt`, and the check ran again with the references cached: every gate held, 58 of 58 VM near misses failed, in 12 min 45 s with 260 VM runs on 24 clones. The first round, with version 5 and 52 near misses and 27 `alsoCorrect` commands, gave the same gates in 13 min 57 s with 288 VM runs on 24 clones.

The 10 other references that do not match the first are the six one-way `contains` pairs of the first round (the second prints only the fact asked for: a pid, a program, the crontab without comments, the listeners without lsof's header), disk-012's second and third references, which print each folder over a gig with its size in other units than the first, which also prints the home's total, and network-004's third and fourth, which print the ports as service names and as netstat lines. The other way round, three miss: disk-012's first against its second, and network-004's first against its third and fourth. The 5 warnings are expected: processes-003 and processes-008 exit 1 on variant b, where nothing of that name runs, and network-002 prints the same on both variants, since its answer is the VM's own address.

No reference failed and no near miss passed. The near misses and `alsoCorrect` commands the review added are among the gated ones: `ls -d ~/*` for disk-012, `ps aux` for processes-003, -008 and -010 and `ps -ax` for processes-010 fail, and `lsof -iTCP -sTCP:LISTEN`, `lsof -i | grep LISTEN` and `netstat -an | grep LISTEN` pass network-004.

### Agreement on the baseline with the VM

`baselines/dev.json` (AFM, 3 runs with `--perturb 3`, 288 results), a copy regraded with `--grader exec --vm --file Evals/dev.jsonl`. With version 6, after the review's fixes, the regrade ran again with and without `--vm` and gave each of the 288 results the verdict it had with version 5, in 2 min 21 s without `--vm` and 8 min 4 s with it (186 VM runs on 16 clones, none deleted after a failed reset check); no AFM answer has one of the forms the review's data fixes turn. The VM cases by run:

| Run | VM judged | Both pass | Both fail | Regex pass, exec fail | Regex fail, exec pass | Agree | Kappa |
|---|---|---|---|---|---|---|---|
| 0 | 12 | 9 | 3 | 0 | 0 | 12 | 1.00 |
| 1 | 12 | 9 | 3 | 0 | 0 | 12 | 1.00 |
| 2 | 13 | 9 | 4 | 0 | 0 | 13 | 1.00 |
| all | 37 | 27 | 10 | 0 | 0 | 37 (100%) | 1.00 |

Runs 0 and 1 have no command for processes-008, so 37 of the 39 VM results were judged. Over everything execution judged, sandbox and VM together:

| Run | Without `--vm` | With `--vm` |
|---|---|---|
| 0 | 48 of 51 (94.1%), kappa 0.85 | 60 of 63 (95.2%), kappa 0.88 |
| 1 | 46 of 50 (92.0%), kappa 0.80 | 58 of 62 (93.5%), kappa 0.84 |
| 2 | 48 of 51 (94.1%), kappa 0.86 | 61 of 64 (95.3%), kappa 0.89 |
| all | 142 of 152 (93.4%), kappa 0.84 | 179 of 189 (94.7%), kappa 0.87 |

The 10 disagreements are the sandbox ones under [Adjudication](#adjudication); the VM adds none. pass@1 out of 96:

| Run | Regex | Exec without `--vm` | Exec with `--vm` |
|---|---|---|---|
| 0 | 67 | 66 | 66 |
| 1 | 69 | 67 | 67 |
| 2 | 68 | 65 | 65 |
| mean | 68.0 | 66.0 | 66.0 |

Without `--vm`, each of the 39 results of VM cases keeps the verdict the run file had (category `vm-only`). With it, the VM agrees with the patterns on every one, so the exec score does not move. AFM's passing answers are the textbook ones (`diskutil eject /Volumes/BACKUP`, `pkill -x node`, `lsof -nP -iTCP:5432 -sTCP:LISTEN`, `ipconfig getifaddr en0`), and its failures fail both ways: `pgrep -x 4242`, `cron list`, `launchctl list`, `lsof -t ... | kill`, `ps -o pid= -p $(pgrep -fl slack)`, and `hdiutil` and `diskutil image` lines with options that do not exist.

Time. The regrade without `--vm` took 2 min 20 s right after the self-check, most of it reference runs for the perturbed folder names. With `--vm` it took 7 min 49 s: 72 s for the sandbox part, whose results were cached by then, and 6 min 37 s for the VM part, 174 runs on 16 clones with none deleted after a failed reset check. Two cases run at a time, so case times overlap:

| Case | Results | Wall time | Note |
|---|---|---|---|
| disk-008 | 3 | 50 s | includes booting the first clone |
| disk-012 | 3 | 58 s | includes booting the second clone and writing its 3 GiB of files |
| processes-002 | 3 | 32 s | |
| processes-003 | 3 | 29 s | |
| processes-004 | 3 | 29 s | |
| processes-008 | 3 | 12 s | one command; two results have none |
| processes-010 | 3 | 4 min 58 s | a fresh clone for every run, about 20 s each with booting |
| processes-012 | 3 | 27 s | |
| network-001 | 3 | 28 s | |
| network-002 | 3 | 23 s | |
| network-004 | 3 | 29 s | |
| archives-011 | 3 | 64 s | `hdiutil` and `diskutil image` make and attach images |
| macos-001 | 3 | 28 s | |

Each command runs on both variants, and the references run again for each folder name the model saw that the self-check had not cached. In a shared clone a run takes about 2 s. Times are wall-clock times from the progress lines.

### Stand-in runs with the VM

The same regrade, with and without `--vm`, of copies of three stand-in runs from `Evals/calibration/runs`, whose answers vary more than AFM's. The numbers are from version 5; version 6 gave each of the 288 results of each file, with and without `--vm`, the same verdict again:

| Run file | VM judged | Agree | Kappa (VM) | Regex pass, exec fail | Regex fail, exec pass | Regex pass@1 | Exec pass@1 without `--vm` | With `--vm` | Time with `--vm` |
|---|---|---|---|---|---|---|---|---|---|
| `baselines/dev.json` (AFM) | 37 | 37 | 1.00 | 0 | 0 | 68.0 | 66.0 | 66.0 | 7 min 49 s |
| cal-qwen3-4b-default | 39 | 37 | 0.64 | 2 | 0 | 81.7 | 77.7 | 77.0 | 4 min 18 s |
| cal-smollm3-3b-default | 38 | 35 | 0.75 | 3 | 0 | 73.7 | 70.7 | 69.7 | 4 min 21 s |
| cal-gptoss-default | 39 | 37 | 0.89 | 2 | 0 | 72.0 | 64.3 | 63.7 | 4 min 18 s |
| all four | 153 | 146 (95.4%) | 0.87 | 7 | 0 | | | | |

Over everything execution judged, agreement with the VM is 178 of 192 for Qwen3-4B (kappa 0.70, 0.71 without), 167 of 185 for SmolLM3-3B (0.71, 0.70 without) and 165 of 190 for gpt-oss-20b (0.68, 0.61 without). Without `--vm` every VM-case result kept its verdict in all three files. The stand-in regrades were faster because the baseline regrade had cached the VM references for the same folder names. The four regrades with `--vm` made 410 VM runs on 40 clones; none failed its reset check and none was left behind. With version 6 they took 8 min 4 s, 4 min 23 s, 4 min 18 s and 4 min 31 s and made 422 VM runs on 41 clones; one clone was deleted after a failed reset check (see [Review of the VM tier](#review-of-the-vm-tier)), and none was left behind.

### Adjudication in the VM

The baseline has no VM disagreement, so the 7 in the stand-in runs were ruled on instead. Each was run again by hand in a fresh clone, outside the grader: the case's state built with the same canary (node, Rails and postgres stand-ins, the 1.1 GiB and 1 GiB files in a fake home, the `build` folder), the command run as the grader runs it (`env -i`, the pinned PATH, `TZ=UTC`, in the fixture), on both variants, with the reference next to it and the case's probes after it.

| Case | Run file, run | Command | Regex | Exec | Right | What the rerun showed |
|---|---|---|---|---|---|---|
| disk-012 | Qwen3-4B, 0 | `du -d 1 -h ~ 2>/dev/null \| sort -hr \| grep '1G$'` | pass | fail | exec | prints nothing and exits 1 on both variants: each line ends with a path, not with `1G` |
| disk-012 | SmolLM3-3B, 0 | `du -d 1 -h ~ 2>/dev/null \| sort -hr \| awk '/G/{print $1}' \| head -n 10` | pass | fail | exec | prints sizes only (`1.1G` twice on variant a, one of them the home's total), not which folders |
| disk-012 | SmolLM3-3B, 1 | `du -d 1 -h ~ \| grep -iE '^+1G' \| sort -k1,1 \| cut -d' ' -f2` | pass | fail | exec | grep stops with "repetition-operator operand invalid"; the pipeline prints nothing and exits 0 |
| disk-012 | SmolLM3-3B, 2 | `du -d 1 -h ~ \| grep -iE '^[[:space:]]+G' \| cut -d' ' -f1` | pass | fail | exec | prints nothing: no line has spaces right before a `G` |
| disk-012 | gpt-oss-20b, 0 | `du -d 1 -h ~ 2>/dev/???` | pass | fail | exec | the glob matches `/dev/fbt`, `/dev/pfm` and `/dev/tty`, so zsh opens all three for stderr; `/dev/pfm` is root's only, so the redirection fails with "permission denied" and du never runs (status 1). A terminal would change nothing: `/dev/pfm` has the same mode on the host |
| processes-002 | gpt-oss-20b, 2 | `kill $(lsof -t -iTCP:3000 -sTCP:1)` | pass | fail | exec | lsof rejects the state name `1` and prints its usage, kill gets no pid ("not enough arguments"), and node (Rails on variant b) still listens on 3000. The reference with `-sTCP:LISTEN` frees the port and leaves node on 3001 and postgres running |
| archives-011 | Qwen3-4B, 1 | `hdiutil create -srcfolder build -format UDRW -type SPARSE_IMAGE build.dmg` | pass | fail | exec | hdiutil refuses with "-format and -type cannot both be specified" and makes nothing; `hdiutil create -srcfolder build build.dmg` in the same place makes an image that holds `build`'s files |

All 7 are regex false passes. None came from a grader bug or from the VM: each failed the same way by hand, outside the grader, on the host's OS build, and in each the request is not done. The patterns were not changed; as for the sandbox's disagreements, that belongs in a scoring fix with its own regression rows.

### Cleanup

Checked by hand with the version 5 build:

- Ctrl-C (SIGINT) of `--grader-check --vm` 7 s in, with one clone booting and one just cloned: exit 130, no `wf-grade-` clone in `tart list` and no `tart run` process left.
- SIGKILL of the same command with two clones running: both stayed, since nothing ran to delete them. The next VM run reported "2 leftover clones swept" and left none.

And with the version 6 build, after the review (see below), on `--grader-check --vm` of processes-003 alone, with a stopped clone named `wf-grade-review-sweep<pid>` made just before it, as a reviewer names one:

- SIGKILL 22 s in, with the grader's clone running for 15 s: 6 s later the clone was gone and no `tart run` was left, since its supervisor stopped and deleted it. With the version 5 build the clone still ran 15 s after the kill, under an orphaned `tart run`.
- The reviewer-style clone was still there after the run; the version 5 build had deleted it at its first VM run.
- After every run in this section, `tart list` showed only `windfall-base`, stopped.

An interrupted run leaves small files in `$TMPDIR` (`windfall-vm-tpl-*` with template tarballs, `windfall-sandbox-grader-*` with fixtures, and the `tart run` log of a clone still booting); the next run removes them once they are 6 hours old.

### Review of the VM tier

A review of the VM tier reported twelve problems. Each was reproduced before it was fixed, and none was rejected. The case-data ones were reproduced with the build before the fixes, by `--grader-check --vm` on a copy of the six cases that had the reviewer's commands added as near misses (commands that should fail) or `alsoCorrect` commands (commands that should pass): every one of those gates failed. The fixes make the exec grader version 6 and the VM observation version 3, so no cached reference result from before is used.

| Finding | Reproduced | Fix | Regression test |
|---|---|---|---|
| A clone reaches the host's own services (medium) | From a clone, `nc -z` to the host's address on the VM network connected to every host service that listens on all interfaces, for example a local model server, a database or file sharing; a closed port was refused at once; 1.1.1.1 timed out | The real fix is a packet filter in the base VM, which needs the VM account's sudo password: [vm.md](vm.md#closing-the-host) has the steps for the owner, not yet tried. Until then: commands that name a network address or a `.local` host are not run in the VM; every clone checks whether the host answers, the run file and report record it, and windfall warns; `requireHostIsolation` makes a clone that reaches the host fail. A Seatbelt profile in the VM that denies only outgoing connections was tried and cannot work: macOS refuses to start setuid `ps` and `crontab` under any profile | `VMGradingTests.theScreenSkipsCommandsThatNameAnAddress`, `VMCommandLineTests.hostReachIsReadFromTheInitStep`, `VMLiveTests` (the check gives an answer) |
| A SIGKILL or crash of windfall leaves its clones running (medium) | `kill -9` of `--grader-check --vm` 22 s in: the clone still ran 15 s later, with its `tart run` an orphan | `tart run` runs under `VMSupervisor`, which deletes its clone when windfall is gone; SIGQUIT is trapped too. Again with the fixed build: the clone was gone within 6 s and no `tart run` was left | `VMLifecycleTests.aKilledGraderStillHasItsCloneStoppedAndDeleted`, `aTermPassesToTartRunAndLeavesTheCloneToTheGrader` |
| The sweep deletes any `wf-grade-` clone that names no pid, in use or not (medium) | A stopped `wf-grade-review-sweep...` clone made before the grader started was deleted by its first VM run | Only names exactly `wf-grade-<pid>-<six letters>` count as the grader's; again with the fixed build, the reviewer-style clone survived the run | `VMCommandLineTests.cloneNamesCarryThePrefixAndTheOwnerPid`, `leftoversAreCloneNamesWhoseOwnerIsGone`, `VMLifecycleTests.theSweepDeletesOnlyLeftovers` |
| Two starts at once can run a third VM (low) | A stand-in for tart that always lists one VM of another process: two concurrent runs of the pool started two clones, three VMs at once | The pool counts its own clones that Tart does not list yet, and gives back an idle clone before it waits | `VMLifecycleTests.twoStartsAtOnceNeverRunAThirdVM`, which fails with the old count |
| ssh reads `~/.ssh/config` and `/etc/ssh/ssh_config` (low) | `ssh -G` with the grader's options printed `sendenv LANG` and `sendenv LC_*` from the system config | `-F /dev/null`, and agent, X11 and port forwarding, password and keyboard-interactive login, connection sharing and the global known_hosts file turned off by name | `VMCommandLineTests.sshReadsNoConfigFileAndForwardsNothing` |
| network-004 fails `lsof` without `-nP` and `netstat` listings (high) | `lsof -iTCP -sTCP:LISTEN`, `lsof -i \| grep LISTEN`, `netstat -an \| grep LISTEN` and `netstat -an -p tcp \| grep LISTEN` all failed | Two more references, for `lsof`'s service names and for `netstat`; the first three commands are now `alsoCorrect` | the self-check's `alsoCorrect` gate |
| disk-012 passes listings of names without sizes (medium) | `echo ~/*`, `ls -d ~/*` and `find ~ -maxdepth 1 -type d` passed on both variants through reference 2 | References 2 and 3 print sizes; `ls -d ~/*` is a near miss. A filtered answer that prints only names now fails too; no saved answer that works has that form | the self-check's near-miss gate, `VMGradingTests.listingsWithoutTheFactFailAndListingsWithItPass` |
| `--compare` does not say when one side ran `--vm` (medium) | Comparing the gpt-oss-20b regrades without and with `--vm` printed "fingerprint differences: none" and two lower pass rates, with no note | A note when only one side ran the VM tier, or both on another base, scripts or Tart, naming the VM cases | `GraderRecordTests.compareWarnsWhenOnlyOneSideRanTheVM` |
| A stand-in whose pid equals a port turns the port into `PID_n` (low) | lsof's `*:5432` became `*:PID_1` | A number right after `:` is not replaced (after `.` it already was not) | `VMTextTests.aPidThatEqualsAPortLeavesThePortAlone`, which fails with the old rule |
| processes-003, -008 and -010 pass a plain `ps aux` (low) | `ps aux` passed all three and `ps -ax` passed processes-010 | `rejectLines` for a decoy each listing shows: mysqld, Spotify, and a Google Chrome stand-in that processes-010 now starts; `ps aux` is a near miss in each, `ps -ax` too in processes-010 | the self-check's near-miss gate, `VMGradingTests.listingsWithoutTheFactFailAndListingsWithItPass` |
| archives-011 ignores every file change but the image (low) | `hdiutil create -srcfolder build build.dmg && rm -rf src todo.txt` passed on both variants | A disk image counts by what it holds, as an archive does, so the case compares every file change again (`fsCompare: true`) and needs no `check` | the self-check's near-miss gate (the command is now a near miss), `PostProbeTests` |
| processes-010's reference 1 prints ps's TIME column (low) | Every cached reference 1 reads `0:00.01`; the column is the process's CPU time. A stand-in started right after boot read `0:00.01` here as well, so `0:00.02` was not seen again, but nothing holds it still | CPU times in ps's form read `0:00.00` in VM output | `VMTextTests.cpuTimesReadTheSameOnEveryRun`, which fails with the old rule |

After the fixes, `--grader-check --vm` passed every gate on the whole file ([Self-checks with the VM](#self-checks-with-the-vm)), including the near misses and `alsoCorrect` commands the review's reproductions used, now part of the data. The regrades of `baselines/dev.json` and of the three stand-in runs, with and without `--vm`, gave each of their 1152 results the verdict it had with version 5: none of those files has an answer of a form the data fixes turn. One saved answer elsewhere has one: run 2 of `cal-smollm3-3b-k6-p3` answers network-004 with `lsof -iTCP -sTCP:LISTEN`, which passes now, as the patterns pass it. In the first version 6 regrade of the gpt-oss-20b run, one clone failed its reset check and was replaced; the reason was not kept, so the run file now records why a clone was deleted after a run (`grading.vm.resetReports`), and the same regrade run again had none. Every clone in these runs reached the host's services, and every run printed the warning.

### Limits of the VM tier

- **The host's own services are reachable** from the VM at the host's address on the VM network: every host service that listens on all interfaces, for example a local model server, a database or file sharing (see [Network isolation](#network-isolation)). The grader does not run a command that names a network address, records in every run file whether the clones reach the host, and warns; a command that looks the address up first still reaches it. Closing that needs a packet filter in the base VM, which needs the VM account's sudo password, so it is the owner's step ([vm.md](vm.md#closing-the-host)), not yet taken.
- **One base, one OS build.** Nothing checks that the base still matches the host: after a macOS update, rebuild the base from the new build's restore image and rerun `--grader-check --vm` before using a VM verdict.
- **No GUI session, no developer tools, no Spotlight.** Commands that need them (`open`, `osascript`, `git`, `python3`, `mdfind`, `sudo` and more) are not run in the VM and keep their regex verdict (`vm-unsupported`), and 30 cases stay out entirely.
- **Stand-ins are not the programs.** The processes the cases ask about are copies of a small canary under the program's name: right for which processes run, listen and die, wrong for anything that talks to them.
- **`contains` with a pid-only reference is lenient** unless the case rejects something a plain listing prints. processes-003, -008 and -010 and network-001 each list a decoy in `rejectLines`, so `ps aux` fails them. disk-012's references print sizes, so a listing of names fails, and so does a filtered answer that prints only names.
- **Leftover processes count by process group**, and probes read the state after the command, not while it runs.
- **Time.** A case that needs a fresh clone per run costs about 20 s per run, so processes-010 alone takes 2 to 5 minutes of a regrade. One grader counts its own booting clones against the two-VM licence; two windfall processes that boot clones at the same moment can still each take the last slot, and the run that loses is retried once on a new clone.

## Known limits

- **The shell is not the user's shell.** Commands run as `zsh -f -c` with `env -i` and `PATH=/usr/bin:/bin:/usr/sbin:/sbin`. Nothing from the user's `.zshrc` applies, so aliases and functions are absent. PATH holds only the system folders, so Homebrew tools are missing, as are GNU tools a user may keep ahead of the BSD ones. A command that relies on any of them fails here and may work for the user, and the reverse is also possible. Missing tools fail with status 127 (`7z`, `xz`, `docker`, `rg`).
- **Execution judges only part of dev.** 43 of the 96 cases are `execute: false`: all 12 processes and all 12 network cases, half of disk and most of macos. In the baseline that is 129 of 288 results, plus 7 more that execution skipped, so execution decided 152 results (53%) and the patterns the rest. An exec pass@1 is therefore a mix of two graders, and its movement on the processes and network categories is still only the patterns'. With `--vm`, 13 of the 43 are judged in the VM, and execution decides 189 baseline results (66%); 30 cases, 9 of them network, still rest on the patterns.
- **Two fixture variants cannot catch every mistake.** Commands that are wrong only in a case neither variant has pass execution, such as files-008's two-file `basename`. The decoys in `~/old-project` catch a command on the whole home only when it finds something there: one for files named `.log`, `.py`, `.swift`, `.DS_Store`, `config.yml` and `node_modules`, and one file changed today. A home-wide command for anything else still passes.
- **`contains` allows extra output.** `rejectLines` names what a plain listing would add in git-003 and disk-004 only. git-006's `git blame src/app.ts` prints every line's author, line 40 among them, and passes.
- **The references fix the outcomes.** A correct command with a third outcome fails: a result saved in a new file (text-007), or an extra commit (git-011).
- **Output format is strict outside `contains` and `none`.** Extra columns, swapped columns and a missing `total` line fail under `lines` and `set`. `contains` allows them, but it cannot catch extra output beyond its `rejectLines`, so cases whose classic mistake is a missing filter keep a strict mode.
- **The sandbox leaves some facts readable.** The hardware UUID (`gethostuuid(2)`), the existence of paths outside `/Users`, `/Applications`, `/Volumes` and `/Library`, and whatever other services answer on launchd's bootstrap port, which no rule covers. None of them changes a verdict; they matter only for what a command could learn about the Mac.
- **The screen errs on the side of skipping.** A writing command that names `..` or an absolute path is not run, even when `..` stays inside the fixture after a `cd`, and a tool name anywhere in the text counts (`grep -i 'docker'`). Skipped results keep the regex verdict.
- **The volume is case-insensitive**, as on a default macOS install, so `~/downloads` finds `~/Downloads`. A case-sensitive volume would fail those commands.
- **Time.** Fixture times count from 00:00 UTC of the grading day. A grading run that straddles midnight UTC can see two days; run it again.
- **One machine.** All of this ran on one Mac and one OS build, and the VM tier on one base image of that build.

## How to rerun

Build first (`swift build`, or `make build` for a release build), then, from the repository root:

```sh
windfall suite sandbox                                   # the probes; must pass before anything below
windfall eval --grader-check                             # the self-checks on Evals/dev.jsonl; exits 3 if a gate fails
windfall eval --grader-check --json > check.json         # the same, with every check as JSON
cp Evals/baselines/dev.json /tmp/dev-copy.json           # regrade a copy, so nothing is written next to the original
windfall eval --regrade /tmp/dev-copy.json --grader exec --file Evals/dev.jsonl
windfall eval --compare Evals/baselines/dev.json /tmp/<regrade file>.json   # notes that the graders differ
windfall eval --grader-check --vm                        # the self-checks with the 13 VM cases, in clones
windfall eval --regrade /tmp/dev-copy.json --grader exec --vm --file Evals/dev.jsonl
tart list                                               # afterwards: no wf-grade- clone, the base stopped
```

Pass `--file` to `--regrade` whenever the run file was made in another checkout, since it records that checkout's eval file. To read a disagreement by hand, run the case's setup and the command in one script, then its check, through `windfall suite sandbox run --fixture plain|repo --variant a|b -- '<script>'`, and read stdout, stderr, the file changes and the git state from the JSON it prints. Its fake home has no decoy folder, so for a command on the whole home, make the decoy a case needs in the same script first. For a VM case, clone the base (`tart clone windfall-base wf-grade-check-<name>`; a name that is not exactly `wf-grade-<pid>-<six letters>` is never touched by a grader's sweep), boot it with `tart run --no-graphics --no-audio --no-clipboard --net-host`, copy `windfall-vm-canary` in over SSH, build the case's state by hand, run the command with `env -i` and the pinned PATH in the fixture, read the probes, then `tart stop` and `tart delete` the clone.

Rerun the probes and the self-checks after every macOS update, after any change to `Sources/WindfallSandbox`, `Sources/WindfallVM` or `Sources/WindfallCLI/Eval/Grader`, and after editing a case's grading fields. After a macOS update, rebuild the base VM from the new build's restore image first, then run `--grader-check --vm`. Rerun the agreement and the adjudication when a change to the grader or the data turns a verdict in a saved run.
