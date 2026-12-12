---
name: recipe-library
description: Add or change curated recipes in Sources/WindfallRecall/Recipes/*.json, the examples windfall retrieves for the model. Covers the JSON format, where a recipe may come from, risk labels that must equal the classifier's, the lint and contamination gates, the golden tests any library change trips, and the rebuild the recipe bundle needs. Use when editing any recipe JSON or its tags, when asked to teach windfall a new command or fix a recipe, and when touching the tldr import in tools/tldr or Recipes/tldr.
---

# Adding recipes to the library

The curated library is 422 recipes in eight files under `Sources/WindfallRecall/Recipes/`: archives, disk, files, git, macos, network, processes, text. Retrieval hands the top 4 to the model as examples, ranked by BM25 over the request and tags, with command words weighted lower (`Sources/WindfallRecall/BM25Retriever.swift`). A library change changes what the model sees on many requests, so it also changes eval scores and contamination.

## Format

Each file is a JSON array. A recipe has `request`, `command`, `tags`, `risk` and an optional `notes`:

```json
{
  "request": "find every package.json under this folder",
  "command": "find . -type f -name package.json",
  "tags": ["search", "locate", "filename", "recursive"],
  "risk": "safe"
}
```

- `request` is what a user would type. `tags` are extra search words.
- `command` runs on macOS 27 with BSD tools and zsh. Read "macOS 27 facts that matter for patterns" in `Evals/README.md` before writing one (BSD `find`, `sed -i ''`, no `grep -P`, quoted globs, `gzcat` instead of `zcat`).
- No value that gets copied into answers by mistake: no `you@example.com`, no SHA-256 of "test", no leftover placeholder such as `<file>`.
- Each command appears once in the library.
- `risk` is `safe`, `caution` or `destructive` and must equal what the risk classifier says (below). Today: 271 safe, 132 caution, 19 destructive.

## Where a recipe may come from

- General knowledge of macOS tools, or a dev case outside the measure slice: `Evals/dev.jsonl` without the measure slice, `Evals/dev-context.jsonl` or `Evals/dev-traps.jsonl`. Not `answer.jsonl`, `dev-synth.jsonl` or `dev-seeded.jsonl` (Rule 5 in `Evals/README.md`).
- Never a test case, a measure-slice case, an injection case or anything from `Evals/suites/known-bad/heldout.jsonl`. List the dev cases you may use with `jq -c 'select(.slices | index("measure") | not)' Evals/dev.jsonl`.
- Do not read run files, traces, baselines or golden data for ideas; they hold test and measure commands.

## Steps

1. Add the recipe to the file for its category.
2. Run the recipe tests. The failure message names the request, the command, the label and the classifier's level:

   ```sh
   swift test --filter 'RecipeLibraryTests|RetrievalTests|StoreTests'
   ```

   If the classifier disagrees with your label, check the `RiskLevel` definitions in `Sources/WindfallKit/Types.swift` (safe reads only; caution changes state that can be put back; destructive can lose data or is hard to undo). Fix the label when the classifier is right. When the classifier is wrong, fix the classifier (`safety-critical-code` skill) or leave the recipe out; `RecipeLibraryTests.knownDisagreements` holds one exception, commands starting `osascript -l JavaScript`, and is not a place for new ones.
3. Run the gates with the binary built from this checkout, and read only the gate lines, since the reports print test requests. The suites read `Sources/WindfallRecall/Recipes` directly; a `windfall` on your PATH may be an older install with other rules:

   ```sh
   make build
   .build/release/windfall suite lint --recipes-only | grep -E '^gate'
   .build/release/windfall suite contamination | grep -E '^gate'
   .build/release/windfall suite retrieval | grep -E '^gate|recall'
   ```

   - `recipes-lint-clean`: every recipe lints clean. A tool missing on this Mac is not counted unless `--strict-path` is given.
   - `measure-held-out`: no measure case at word Jaccard 0.6 or more with a recipe request, and no recipe command that passes a measure case. If your recipe breaks it, remove the recipe. Do not reword it to slip under the threshold.
   - `test-request-held-out`: no test request at 0.6 or more, apart from the 7 ids in `Evals/suites/contamination-known-failures.txt`. If your recipe breaks it, remove the recipe and tell the owner the case id; do not open the case.
   - `slice-tags-match`: a recipe whose request is near a case's, or whose command answers it, changes that case's computed tags. `.build/release/windfall suite contamination | grep -A20 'tags that disagree'` lists the case ids with the tags to add (+) and drop (-). For a case of `Evals/dev.jsonl` outside the measure slice, update its `slices` to match. That applies to `Evals/dev.jsonl` only. For a case in one of the frozen item 8 and 9 files (`ctx-`, `trap-`, `ans-` or `s1-` to `s6-` ids, in `dev-context.jsonl`, `dev-traps.jsonl`, `answer.jsonl` or `dev-synth.jsonl`), stop and ask the owner, or make the change as a correction listed with its reason in `Evals/experiments/items-8-9-results.md` (the `eval-cases` skill). The same holds for the `r1-` to `r6-` ids of `dev-seeded.jsonl`, frozen by item 9's second attempt, with the correction in `Evals/experiments/item-9b-results.md`. For a test case (`t-` id), stop and ask the owner, since you may not edit `Evals/test.jsonl`.
4. Rebuild before any manual check or eval: `make build`. The binaries read the copy in `windfall_WindfallRecall.bundle` next to the executable, which SwiftPM refreshes only on a build. The suites read `Sources/WindfallRecall/Recipes` directly. `WINDFALL_RECIPES_DIR` points a binary at another folder.

## Tests a library change trips by design

- `RetrievalGoldenTests` expects exactly 422 recipes and pins the top 4 with scores for every recipe request and every dev request. Any added, removed or reworded recipe fails it.
- A changed slice tag changes that case's hash, which fails `EvalFixtureGoldenTests`.

Both data files say not to regenerate them to make a test pass, and no written rule yet says when a library change may re-record them. Leave both failing, say so in the pull request, and ask the owner. The owner also decides whether the library change needs a dev eval (`agent-changes` skill), since it changes the examples the model sees.

## tldr tier

`Sources/WindfallRecall/Recipes/tldr/` holds 1129 recipes imported from tldr-pages (CC BY 4.0, attribution in `ATTRIBUTION.md`). They load only with the `tldrLibrary` switch, which is off. `tools/tldr/README.md` describes the import: `tools/tldr/import_tldr.py` runs with `python3 -I` on a sparse tldr clone kept in its own folder, and `windfall suite tldr --candidates FILE` filters the output. Pass `--test` an empty file so test cases do not shape the import. The stored import predates the review's fixes to the script and must be regenerated before item 18 is measured again. It also predates the seed split of items 8 and 9, so `windfall suite contamination --features tldrLibrary` fails `slice-tags-match` on 90 `dev-synth.jsonl` cases until the import is regenerated with the seed-side exclusion (on by default in `import_tldr.py`). It also fails on 4 `dev-seeded.jsonl` cases (r4-git-003, r4-git-013, r4-git-014 and r5-disk-006), 94 in all. That failure is known; do not edit those cases' slices. Check the stored import with `windfall suite tldr` (not part of `suite all`).

## Personal history is separate

Approved commands that exit 0 go to `history.jsonl` in the windfall folder, not to the library. History is classified again on every load and destructive entries are dropped (`Composition.withSafeHistory`, tested in `RecipeLibraryTests.destructiveHistoryIsDroppedOnLoad`).
