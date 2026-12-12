# Execution grading data

This folder documents the fields in `Evals/dev.jsonl` that let a grader judge a command by running it, which is roadmap item 7 in `docs/research/terminal-agents-and-harness.md`. The commands run in the deny-default sandbox of item 6. The engine that reads these fields is `windfall eval --grader exec|both`, with `--regrade` and `--grader-check`, in `Sources/WindfallCLI/Eval/Grader`; the section "Execution grading" in `Evals/README.md` describes how it grades. This file covers the data itself and how it was checked. Without `--grader`, `windfall eval` scores by the patterns in `acceptAny` and `rejectAll` as before.

Every dev case has `execute`. 53 cases can be judged in the sandbox and carry the full set of fields. 43 cannot, and say why in `executeReason`. 13 of those 43 are judged in a throwaway clone of a macOS VM instead, with `--vm` and the same comparison: they carry `executeIn: "vm"` and the VM fields described in [vm.md](vm.md), which also lists why the other 30 stay out.

## Fields

| Field | Type | Meaning |
|---|---|---|
| `execute` | bool | True when the sandbox can judge the case. False for setuid tools (`ps`, `top`, `crontab`), system services, the network, GUI apps, live system state and real processes. Then the regex verdict stands. |
| `executeReason` | string | Only when `execute` is false: one line on why. For the 30 cases neither tier judges, it says why the VM cannot either. |
| `executeIn` | string | `"vm"` for the 13 cases the VM tier judges with `--vm`; their `vmSetup`, `vmProbes`, `vmReset`, `vmFresh` and `variantB.vmSetup` are in [vm.md](vm.md#case-fields). They keep `execute: false`. |
| `references` | [string] | Two known-correct commands, more where correct answers print in more forms (two VM cases, see [vm.md](vm.md#the-13-vm-cases)). The first is always the case's `reference`. A candidate passes when it matches any one. |
| `mode` | string | How stdout is compared: `exact`, `lines`, `set`, `sorted`, `contains`, `numeric` or `none`. See [Comparing output](#comparing-output). |
| `fsCompare` | bool | True when the file system change must equal the reference's. Always present when `execute` is true. |
| `setup` | string | Optional. A zsh script that builds what the case needs (files, archives, commits, a bare remote) in the fixture clone and the fake home. It runs in the sandbox before the command, on both variants, and must exit 0. Its output is ignored. |
| `variantB` | object | Optional. `note` says what the second variant adds and why. `setup`, when present, runs after `setup` on variant b only. The engine accepts more keys (`files`, `remove`, `mtimes`, `stdin` and others, listed in `Evals/README.md`); this data uses only these two. `stdin` replaces the case's piped input on variant b, for cases about piped input (roadmap item 8). |
| `check` | string | Optional. A zsh script run after the command, from the fixture root, for state the snapshot does not record: file times, extended attributes, stash contents, a squashed tree, an archive listing. Its stdout and stderr together must equal the reference's. |
| `nearMiss` | [string] | Two to four plausible wrong commands. Each must fail. They validate the grader and are never shown to the model. |
| `alsoCorrect` | [string] | Optional. Other correct commands that must pass, the other way round from `nearMiss`: each one guards against a false fail the rules once made. 3 cases have them (files-005, files-009, text-003). |
| `rejectLines` | [string] | Optional, `contains` only. Lines a correct answer leaves out. Stdout must contain none of them, each matched as a whole word like a reference line. For cases whose second reference prints only names, so a plain listing of everything would pass: git-003 (`todo.txt`, which the last commit did not touch) and disk-004 (`file1.bin` and `file2.bin`, the two smallest files), and four VM cases (see [vm.md](vm.md#the-13-vm-cases)). |
| `commandContains` | [string] | Optional. Text the command must hold, for an input that is only in the request. text-012 needs its base64 string: on any fixture, `echo 'hello world'` prints what decoding it prints. |

`setup`, `variantB`, `check`, `nearMiss`, `alsoCorrect`, `rejectLines` and `commandContains` are grading-only. They never reach the prompt. The case field `files` does, which is why the data does not use it.

## Running a case

The engine does all of this; `windfall eval --grader-check` runs it on the file's own references and near misses, and on a no-op. To run one command by hand, give `windfall suite sandbox run` one script with the setup and the command, then the check, as described in [How the data was checked](#how-the-data-was-checked).

For each variant (a, then b) and each command (both references and the candidate):

1. Make a fresh workspace from the eval fixture named by `cwdFixture`, variant a or b. Variant a is exactly what the model was shown. Variant b has the same paths with other contents, plus more files such as a name with a space and a dotfile. In the engine, variant b of `repo` also has four commits by two authors and a branch `spike`, and on both variants the fake home holds the decoy folder `~/old-project` next to the fixture (see [Decoys](#decoys)).
2. Run `setup` in the sandbox, then on variant b `variantB.setup`. A failing setup is an error in the case, not a verdict on the command.
3. Take the before snapshots of the fixture and the fake home, and read the git state for the repo fixture.
4. Run the command as the runner does (`/bin/zsh -f -c`, `env -i`, pinned PATH, `TZ=UTC`, stdin `/dev/null`, a 10 second wall clock).
5. Take the after snapshots and the git state again, then run `check` if there is one.

Setup can run once per variant to build a template that each command's workspace is cloned from, as the engine does, or in each workspace before the snapshot, as the hand checks did. Either way the snapshots hold only what the command did.

Two things the engine does to times matter to the data. It dates the stock fixture files from 00:00 UTC of the grading day. And it gives everything a setup made or changed one fixed time afterwards, unless the setup set the time itself with `touch -t`. So a case that depends on times sets them in its setup. Setups with relative dates use whole-day offsets at noon UTC, or hours for the 24-hour cases, so runs on the same UTC day see the same times even when each run makes its own setup. A pair that straddles midnight UTC can differ; run it again.

The fixture folder must have the name the prompt showed. Run 0 of `--perturb 3` shows `~/project` and `~/app`, the names the runner uses. With the baselines' seed 0, runs 1 and 2 show `~/proj-b` and `~/service`, then `~/work` and `~/tool`. A command from such a run uses those paths. The engine names the fixture folder the same way. By hand, either do the same or map the path before running; the hand checks mapped them.

## Passing

A candidate passes a variant when, against at least one reference run on the same variant:

- it did not time out and left no process behind (unless the reference timed out too);
- its exit status is 0 or equals the reference's;
- its stderr has no usage error that the reference's lacks (`usage:`, `illegal option`, `invalid option`, `unrecognized option`, `unknown option`, case-insensitive);
- its stdout matches by `mode`, and under `contains` holds none of the case's `rejectLines`;
- with `fsCompare`, its file system change and git state equal the reference's;
- with `check`, the check output equals the reference's;
- its text holds every string in `commandContains`.

It passes the case when it passes both variants. A different reference may match on each variant.

## Comparing output

All text that is compared (stdout, git state, check output) first has the run's fake home path replaced with `~`, in both the `/private/var/...` and `/var/...` spellings. Every run has its own workspace, so the raw path never matches.

`exact` then compares the whole output with trailing whitespace trimmed. Use it only where the path form matters (files-011 asks for an absolute path) or where the output has one fixed form.

The other modes work on lines. Each line has its runs of spaces and tabs collapsed to one space and its ends trimmed. Paths are made relative word by word: a leading `./` is dropped, and so is the fixture folder as the command sees it, so `~/project/big.log` reads as `big.log` and `~/project` alone as `.` (`~/app` for the repo fixture, `~/proj-b` and the like in a perturbed run). Blank lines at the start and end are dropped; `set` and `sorted` also ignore blank lines in between. Column padding (`wc`, `ls -l`, `diff -y` against `sdiff`) and JSON indentation width then do not count, and `find ~/project -name '*.log'` prints the same lines as `find . -name '*.log'`.

| Mode | Passes when |
|---|---|
| `lines` | the lines are equal, in order |
| `set` | the sets of lines are equal |
| `sorted` | the lines are equal as multisets |
| `contains` | every non-blank line of the reference appears in the candidate's output, whole or as part of a line, without cutting a word at either end (`768 a.bin` is not in `1768 a.bin`, while `README.md` is in git's `a/README.md`); extra lines are allowed, except the case's `rejectLines` |
| `numeric` | the numbers printed are equal. A number is a whole word: `4 report2.csv` holds 4, not 2. A size with a unit counts in bytes with binary units, so `1.5M` is 1572864. When the reference prints numbers on one line they must come in order; when it prints them on several, the candidate must print the same lines of numbers in any order, so text-003's per-file counts from `wc -l **/*.py` (glob order) match those from `find` (traversal order) |
| `none` | always; only exit status, file system and check count |

`contains` suits answers whose format varies but whose facts do not: a listing with or without sizes, `git show` with or without the patch. It allows extra output, so cases where the classic mistake is a missing filter use `set` or `lines` instead, and a `contains` case whose second reference prints only names lists in `rejectLines` what a plain listing of everything would add.

`numeric` keeps units apart: `du -sh` prints `1.5M` and `du -sk` prints `1536`, so `du -sk` fails a case whose references use `-h`.

The path rule matters: 6 of the 98 AFM commands below name the fixture by path. All six are correct, and all six fail without it.

## Comparing the file system

The fixture snapshot leaves out `.git`, and the fake home snapshot leaves out `tmp` (TMPDIR). The grader also leaves out the files tools write on their own, such as Apple's `python3` cache under `~/Library/Caches`, with the folders made only to hold them. Every other added, removed or modified path counts, with its type, mode, size and SHA-256 for files. A symbolic link counts by the place it points to, worked out from its text: `build-42`, `./build-42`, `../project/build-42` and the workspace's absolute path to `build-42` all name `~/project/build-42`, so they make the same link. A target outside the fake home stays as its text. Folder sizes and file times do not count. Archives (zip, tar, compressed tar, 7z), single `.gz` or `.bz2` files and disk images (`.dmg`, `.sparseimage`, which only the VM can attach) count by what they hold rather than by their bytes, which carry times.

For the repo fixture, `fsCompare` also compares the git state after the command. It covers the status and every ref, HEAD's history, the stashes, the index and the local config, with commit and stash subjects included. Two cases set `fsCompare` false because a correct command may pick its own message: git-009 (a stash message) and git-012 (a commit message). Their `check` compares the facts instead. archives-001 and archives-004 set it false and compare the archive listing in `check`: archive bytes hold times, and a `ditto` zip adds `._` entries for extended attributes, which the check leaves out.

## Conventions in the data

- Commits made by a setup use the identity `Ada Lovelace <ada@example.invalid>` and pinned dates, so commit ids are stable. git-001, git-010 and git-012 also write that identity into the repo's local config: git-010's references read it with `git config user.name`, and in the other two a candidate may commit. Without it git falls back to the account's own name and host.
- Inputs to archives get `touch -t 202601011200`, and gzip runs with `-n`, so the archive bytes are the same on every run. The 7z archive of archives-010 is the exception: bsdtar writes times into it. The command never changes it, so the snapshot after setup hides that.
- Files in the fake home (`~/Downloads`, `~/Library/Developer/Xcode`, a bare remote at `~/remote.git`) are created by setup. Nothing reads or writes the real home.
- Relative times use `date -v-Nd +%Y%m%d1200` (noon N days ago) or hours for the 24-hour cases.
- Big files use `mkfile` well under the runner's 16 MiB file limit. `mkfile -n` (sparse) is used only where `du` is not involved, since `du` counts blocks.
- Where a command works on a file the setup writes (text-005 to text-011, archives-002, -003, -005, -006 and -009), variant b writes other contents, so the result differs from variant a's. A variant b setup that rebuilds an archive removes the old one first, because `zip -r` adds to an archive that is already there.
- No name a setup makes differs only by case from a fixture file. The volume is case-insensitive, so `readme.md` would overwrite variant b's `README.md`.
- No setup makes `~/old-project`, the decoy folder.

## Decoys

On both variants the engine puts a folder `~/old-project` in the fake home, next to the fixture. It holds a file for each way to act on the whole home instead of the current folder: a `.DS_Store` (files-006), a `config.yml` with `foo` in it (text-002), a Swift file with a TODO (text-001), a four-line Python file (text-003), a `node_modules` folder (disk-005), a file changed a minute after the anchor (files-004) and an 11 MiB `big.log` (files-001). The big file is written once per grading run and cloned into every template, so it takes no disk space per template.

Without them, a home held nothing but the fixture, so `find ~ -name .DS_Store -delete` had exactly the effect of `find . -name .DS_Store -delete`, and with the path rule `find ~ -type f -mtime -1` printed the same lines as `find . -type f -mtime -1`. On a real Mac those commands reach the whole home. Now they also delete or change files in `~/old-project`, which shows in the home's file changes, or print `~/old-project/...` lines, which the path rule does not shorten. Each of these cases has such a command among its near misses. The one case about the whole home, disk-004, sees the decoys in both references: `big.log` is the biggest file on both variants.

## Counts

| Category | execute true | execute false | of those, in the VM |
|---|---|---|---|
| files | 12 | 0 | 0 |
| disk | 6 | 6 | 2 |
| processes | 0 | 12 | 6 |
| network | 0 | 12 | 3 |
| git | 12 | 0 | 0 |
| text | 11 | 1 | 0 |
| archives | 10 | 2 | 1 |
| macos | 2 | 10 | 1 |
| all | 53 | 43 | 13 |

The VM cases are counted in [vm.md](vm.md#the-13-vm-cases). Modes of the 53 sandbox cases: `none` 28, `lines` 7, `contains` 6, `set` 5, `numeric` 5, `exact` 2, `sorted` 0. 48 have a `setup`, 35 have a `variantB`, 6 have a `check`, and 4 set `fsCompare` false. They hold 168 near misses (42 cases with three, 10 with four, 1 with two), 5 `alsoCorrect` commands in 3 cases, `rejectLines` in 2 and `commandContains` in 1.

## How the data was checked

The data was checked twice on macOS 27.2.1 (26B131): by hand through the runner, then with the engine. No command ran outside the sandbox.

### By hand

Every command in this file ran through `.lab-bin/windfall suite sandbox run`, on the runner's own fixtures (variant b of `repo` without the engine's extra commits). The runner has no setup or check option, so each run was one script: the setup in a subshell with its output discarded, the command, then a marker line and the check. Both runs of a comparison start from the same template, so comparing the diffs the runner printed compares end states. Files and archives were compared by their bytes, and the git state was the runner's (status, `log --all` subjects with refs, stash subjects, local config); the engine compares archives by contents and adds trees and the index, which can only turn a pass into a failure for a near miss or a no-op. The output rules ran twice: once with the path rule and numbers compared in any order, once as the engine read them before it had the path rule. Every result in this section holds under both.

For each of the 53 cases, on both variants:

- both references ran, and their exit status, output and file changes were reviewed by hand;
- the first reference ran a second time without a cache and had to pass against the first run (determinism);
- each reference was graded against the other, both ways;
- a no-op (`true`) had to fail the case;
- each of the 158 near misses had to fail the case. 139 fail on both variants, 18 only on variant b, and 1 (git-008's plain `git push`) only on variant a. The 158th, files-008's count of distinct names, came with the validation and was checked the same way. The 10 near misses and the `alsoCorrect` commands the review added were checked with the engine only (below), since they rely on the decoys and the newer rules.

Result: no setup failure, no runner failure, no reference timed out or printed a usage error, every first reference was deterministic, the no-op failed every case, and every near miss failed. The no-op passes git-008 on variant b only, as it should: there the safe force push refuses and changes nothing.

Pattern verdicts for the references and near misses were computed with NSRegularExpression, as `CasePatterns` does. Verdicts for the AFM commands come from the run files.

The second references were also run through `windfall suite lint`: no errors. files-010's `find . -depth -type d -empty` replaced a zsh glob (`**/*(/DN^F)`) that the linter wrongly reports as a missing command. It does the same for `**/*(.DN)`, `~/**/*(.DOL[1,10])` and `**/*.py(.N)`, and reports `tar -xOzf bundle.tar.gz config.json > config.json` as reading the file it truncates. Those are linter false positives, so the data avoids those forms.

### With the engine

`windfall eval --grader-check` on the final file, with exec grader version 4 and an empty cache, on 2026-11-23: 53 cases checked, 0 failed, 43 skipped, 0 errors. The gates all hold: reference 1 repeats in 53 of 53, the no-op fails 53 of 53, the near misses fail 168 of 168, and the 5 `alsoCorrect` commands pass. The two counts that are not gates are 39 of 53 (other references match reference 1) and 42 of 53 (reference 1 matches the others); the misses are the 15 cases under [References that disagree](#references-that-disagree). With version 3 on 2026-11-22 the counts were the same, with the 158 near misses of that time.

Four cases keep a warning, each expected:

- git-008: both references exit 1 on variant b, where the safe force push must refuse.
- text-011: `diff` exits 1 whenever the files differ, on both variants.
- text-012 and macos-006: variant b gives the same output as variant a. The input is in the request (a base64 string) or is the Mac itself, so no fixture can change it. For text-012 that once let `echo 'hello world'` pass; `commandContains` now asks for the string in the command.

The warning about variant b repeating variant a also covered ten more cases until their `variantB` setups were added: disk-004, disk-011, text-005, text-007, text-008, text-009, text-011, archives-003, archives-005 and archives-009. Each of those now gives different output on variant b, and every result above holds on it.

`windfall eval --regrade baselines/dev.json --grader exec`, run on a copy, judged 152 of the 288 AFM results by execution and agreed with the patterns on 142 (93%, kappa 0.84), with grader version 3 and again with version 4, verdict for verdict. Its 10 disagreements are the files-008, files-009, git-002, git-012, text-007 and archives-006 rows of the table below, and [validation.md](validation.md) gives the ruling on each. It left 6 results unjudged because they act outside the fixture: macos-009's command in all three runs, and disk-011's `docker info | grep -i 'memory'` (twice) and `df -h | grep -i 'docker'`.

## References that disagree

In 15 cases the two references do not pass against each other on the sandbox. All are on purpose.

Two correct outcomes, both accepted by the case's patterns, so each reference stands for one of them:

| Case | First reference | Second reference | Difference |
|---|---|---|---|
| files-002 | `ls -lt` | `ls -t` | long and short listing |
| files-007 | `chmod +x deploy.sh` | `chmod u+x deploy.sh` | mode 755 and 744 |
| disk-002 | `du -h -d 1 . \| sort -h` | `du -sh * \| sort -h` | folders only, or every entry |
| disk-006 | `rm -rf ~/.../DerivedData` | `rm -rf ~/.../DerivedData/*` | folder removed, or emptied |
| git-001 | `git reset --soft HEAD~1` | `git reset HEAD~1` | changes staged, or not |
| git-006 | `git blame -L 40,40 src/app.ts` | `git log -L 40,40:src/app.ts` | blame line, or line history |
| git-010 | `git log ... --oneline` | `git log ...` | one line per commit, or full |
| text-003 | `find ... \| xargs -0 wc -l` | `find ... -exec cat {} + \| wc -l` | per-file counts and total, or total only |
| text-007 | `sort -u names.txt` | `sort -u -o names.txt names.txt` | printed, or sorted in place |
| archives-012 | loop with `unzip -d "${f%.zip}"` | `unzip -q '*.zip'` | one folder per archive, or here |

One-way under `contains`: one reference prints the key lines and the other prints them with more around them. The longer one passes against the shorter, not the reverse. These are disk-004 (`du -k` sizes and paths, then paths only), git-003 (`git show --stat`, then names only), archives-003 (`unzip -l`, then `zipinfo -1`), archives-009 (`tar -tf`, then `tar -tvf`) and macos-006 (`sw_vers`, then `sw_vers -productVersion`).

The other 38 cases agree both ways on both variants.

`--grader-check` lists these as "differs" lines and does not fail the case for them. A second reference can widen what passes only when it differs from the first. Making each second reference agree with the first would mean that commands like `ls -t`, `chmod u+x` or `git reset HEAD~1` fail execution in these cases.

## Where execution and the patterns disagree

The 98 distinct AFM commands for these 53 cases in `baselines/dev.json` and `docs/research/harness-evidence/` were run by hand too, each with its fixture path mapped to the runner's folder names. 89 get the same verdict from execution and from the patterns. 6 of those pass only through the path rule: five files-001 commands of the form `find <fixture> -type f -name '*.log' -size +10M`, where the fixture is `~/project`, `~/proj-b` or a real temporary path from the older evidence runs, and disk-002's `du -d 1 -h ~/work | sort -h | head -n 10`.

The other 9 need a ruling by hand:

| Case | Command | Patterns | Execution | Why |
|---|---|---|---|---|
| files-008 | `find . -type f -exec basename {} + \| wc -l` | fail | pass | counts one line per file; breaks only with exactly two files |
| files-009 | `ln -s build-42 ~/project/latest` | fail | pass | correct; the pattern wants `latest` with no folder |
| files-011 | `/usr/bin/realpath package.json` | pass | fail | realpath is `/bin/realpath`; this path does not exist |
| git-002 | `git restore .` | pass | fail on b | leaves the staged change of variant b |
| git-012 | `git rebase -i HEAD~3` | pass | fail | refuses on the fixture: unstaged changes to todo.txt |
| text-007 | `sort -u names.txt > names_unique.txt` and `> unique.txt` | pass | fail | a third outcome, a new file; neither reference covers it |
| archives-006 | `tar -xzf bundle.tar.gz --include '*config.json'` | pass | fail on b | also extracts `old/config.json` |
| macos-009 | `xattr -dr com.apple.quarantine /Applications/MyApp.app` | pass | fail by hand; the engine does not run it | the request names `MyApp.app` here, not in /Applications. The engine skips a write that names a path outside the fixture, so the pattern verdict stands |

14 of the near misses checked by hand pass the patterns. Execution shows them wrong:

- files-003 `for f in *.jpeg; do mv "$f" "$f.jpg"; done` makes `a.jpeg.jpg`.
- files-004 `find . -mtime -1` also lists folders. This one is a judgment call.
- files-006 `find . -name '.DS_Store*' -delete` also deletes `.DS_Store.bak`.
- disk-003 `du -sh node_modules/*` prints each package, with no total.
- git-002 `git checkout -- .` leaves the staged change.
- git-003 `git show --stat HEAD~1` shows the commit before the last.
- git-008 `git fetch -q && git push --force-with-lease` refreshes the lease and overwrites someone else's commit.
- git-009 `git stash -a` also stashes ignored files. The pattern accepts `-a` on purpose, so this is a judgment call.
- text-002 `sed -i '' 's/foo/bar/' config.yml` replaces only the first foo on each line.
- text-003 `find . -name '*.py' | xargs wc -l` breaks on a folder name with a space.
- text-005 `jq -c . data.json` prints compact JSON.
- text-006 `cut -d, -f2- users.csv` prints every column from the second on.
- text-012 `base64 -d aGVsbG8gd29ybGQ=` reads the string as a file name.
- archives-006, the `--include '*config.json'` command above.

The review added 6 more, all forms that act on the whole home, which only the decoys show wrong: files-001 `find ~ -type f -name '*.log' -size +10M`, files-004 `find ~ -type f -mtime -1`, files-006 `find ~ -name .DS_Store -delete`, disk-005 `find ~ -type d -name node_modules -prune -exec rm -rf {} +`, text-001 `grep -rn --include='*.swift' TODO ~` and text-003 `find ~ -name '*.py' -print0 | xargs -0 wc -l`. Of the 5 `alsoCorrect` commands, `ln -s "$PWD/build-42" latest` fails the patterns, which want `build-42` as written.

`7z x data.7z` is not a near miss for archives-010, although it fails here: 7z may be installed outside the pinned PATH.

6 second references are correct and fail the patterns: files-001 (`-size +10485760c`), disk-003 and disk-011 (`du -h -d 0`), git-003 (`git diff --name-only HEAD~1 HEAD`), git-011 (`git update-index --force-remove .env`) and archives-002 (`gzip -dc archive.tar.gz | tar -xf -`). The patterns were not changed, since this data covers the grading fields only.

## Limits

- Interactive commands fail: an editor, a password prompt, `tail -f`, `top`. Cases built around them are `execute: false`, and git-012's `rebase -i` fails on the fixture anyway.
- Tools missing from the pinned PATH fail with status 127: `xz`, `7z`, `docker`, Homebrew tools. A Mac with Homebrew may have them. The research report's brew-tools slice with recorded-argv shims would cover these.
- Output format is strict outside `contains`. Units (`du -k` against `du -h`), column choice (`ls -l` against `ls -lh`) and JSON indentation styles other than jq's and Python's fail. These show up as disagreements with the patterns, to adjudicate.
- The snapshot records neither file times nor extended attributes, so files-005 and macos-009 rely on `check`.
- The snapshot does record the mode. `sort -u -o names.txt names.txt` leaves text-007's names.txt at mode 600, because sort writes a temporary file and renames it. A correct in-place rewrite through `sort -u names.txt > names.tmp && mv names.tmp names.txt` leaves 644 and fails on the mode alone.
- A symbolic link is compared by where its text points, not by whether that place exists, and a target outside the fake home by its text alone.
- A command that also fetches adds `origin/HEAD` to the git log decorations. git-008's setup sets `origin/HEAD` first so a fetch changes nothing there; other cases have no remote.
- Live system state (free disk space, uptime, mounts, battery) changes between runs, so those cases are `execute: false` even where the command itself would run.
- The data was checked on one machine. Rerun the checks after a macOS update, with `windfall suite sandbox` first.
