# tldr import

`import_tldr.py` turns tldr-pages examples into windfall recipes for roadmap item 18 (`HarnessFeatures.tldrLibrary`). The recipes go to `Sources/WindfallRecall/Recipes/tldr/`, apart from the curated library, with an `ATTRIBUTION.md` for the CC BY 4.0 licence of the pages. With the switch off, nothing reads that folder.

## Make the import

The tldr checkout is data: the script reads its pages as text and runs nothing from it. Keep it in its own new folder, and run the script from this checkout with `python3 -I`.

```sh
mkdir "$TMPDIR/tldr-pages" && cd "$TMPDIR/tldr-pages"
git -c core.hooksPath=/dev/null clone --depth 1 --filter=blob:none --sparse https://github.com/tldr-pages/tldr src
git -C src -c core.hooksPath=/dev/null sparse-checkout set pages/osx pages/common
cd -   # back to this checkout
swift build -c release --product windfall
python3 -I tools/tldr/import_tldr.py --source "$TMPDIR/tldr-pages/src" --windfall .build/release/windfall
```

The script reads `pages/osx` and `pages/common`; a common page with an osx page of the same name is skipped. It fills in each example's placeholders from fixed tables and drops examples:

- whose placeholders have no concrete value;
- that use sudo;
- that need interactive input: an editor, a pager, a prompt, a password or a session;
- that run a tool macOS ships only as a stub (the Java tools and `rails`);
- that start a daemon;
- that never end and that a recipe should bound: `yes` with nowhere to send its output, and ping without `-c`, `-t` or `-o` (`tail -f`, `log stream` and `caffeinate` stay, as in the curated library);
- where sips gets no input file, or where the page's own example is wrong (a qlmanage thumbnail folder without `-o`);
- that do not run the tool their page is about, such as a page for a Perl script whose example runs `perl`.

Placeholder values fit the tool: audio tools get audio files and sips an image, `path/to/output` after `-d` or `--out` is a folder, and a value loses an extension the page writes after the placeholder (`{{path/to/archive}}.zip` becomes `archive.zip`). nettop without `-l`, `-L` or `-h` counts as interactive, like top.

`windfall suite tldr --candidates` then drops, in order:

1. repeats of an earlier example;
2. anything that fails `zsh -n`;
3. anything that runs a command missing from /usr/bin, /bin, /usr/sbin and /sbin, or a git subcommand this Mac's git does not have (git-lfs, git-extras);
4. anything with an option missing from the item 16 flag table;
5. anything another lint rule rejects;
6. anything the risk classifier rates destructive (the classifier also sets every kept recipe's risk);
7. repeats of a curated recipe;
8. recipes that make a `windfall suite contamination` gate fail. Only counts are reported, never the eval cases behind them.

The last step reads the dev cases and, unless `--test` names another file, the test cases. Dropping recipes because of test cases fits the import to the test set and makes the contamination gates pass by construction: the stored import lost 89 recipes at that step, and with dev cases alone the step drops 16. For an import that the test set can still judge, pass `--test` an empty file, so that only dev cases decide, and report the test gates afterwards as measures.

The ATTRIBUTION.md it writes lists the commit, the licence and the count after each step. The stored import in `Sources/WindfallRecall/Recipes/tldr/` was made before the review of the items 16 to 18 experiment added the tool-fitting values and the never-ending, no-input and wrong-example drops, so it still has commands such as `unzip archive.zip.zip -d notes.txt`. It is kept as the import item 18 was measured with; regenerate it before item 18 is measured again. Without `--windfall` the script only writes the candidates and a report to `--work`. Rerunning it on the same commit, macOS build and developer tools gives the same files; the PATH lookup, the git subcommands and the flag table depend on this Mac.

## The seed split (roadmap items 8 and 9)

The pre-registration `Evals/experiments/items-8-9.md` splits the pages of commit `9b9b9f1c854096634999ca0dd163d284c4e7ccdc`: a page named `n` (its file name without `.md`) is on the seed side when the first byte of SHA-256 of `windfall-items-8-9:n` is below 128, else on the library side. Only seed-side pages seed synthesized eval cases. `seed_split.py` writes the seed-side names to `seed-side.txt`, which is committed, and `import_tldr.py` leaves those pages out by default (`--seed-side` names another list; `--no-seed-exclusion` is for tests only). The stored import predates the split.

The pages live outside the checkout, as data, in `~/.windfall/tldr/9b9b9f1c`, fetched with hooks off and nothing run from them:

```sh
D=~/.windfall/tldr/9b9b9f1c
git -c core.hooksPath=/dev/null init -q "$D" && git -C "$D" config core.hooksPath /dev/null
git -C "$D" remote add origin https://github.com/tldr-pages/tldr
git -C "$D" sparse-checkout set pages/osx pages/common
git -C "$D" fetch -q --depth 1 --filter=blob:none origin 9b9b9f1c854096634999ca0dd163d284c4e7ccdc
git -C "$D" checkout -q --detach FETCH_HEAD
python3 -I tools/tldr/seed_split.py --source "$D"            # writes tools/tldr/seed-side.txt
python3 -I tools/tldr/seed_split.py --source "$D" --check    # checks it
python3 -I tools/tldr/seed_split.py --source "$D" --shards 6 --shard-dir "$TMPDIR/seeds"
```

At that commit 2503 of 5112 page names are on the seed side. `--shards N` also writes `shard-1.txt` to `shard-N.txt`: the seed-side page files as absolute paths, about the same number of examples in each, osx and common pages mixed, a page's osx and common files in the same shard. `windfall eval --case-check` reads the library-side pages of the same folder for its gate G8.

## Check it

```sh
windfall suite tldr                                   # each stored recipe passes the import's lint, risk and provenance checks
windfall suite contamination --features tldrLibrary   # every gate with the import in the library
windfall suite retrieval --features tldrLibrary       # recall with and without the import, with exact McNemar
```

## Tests

`fixtures/` is a made-up checkout in the tldr page format, and `fixtures-review/` holds made-up pages for the cases the review found. `Tests/WindfallSuitesTests/TldrImportScriptTests.swift` runs the script on both with `/usr/bin/python3 -I`, and `seed_split.py` on `fixtures/`; it also checks that the committed `seed-side.txt` agrees with the split as Swift computes it. `Tests/WindfallRecallTests/TldrLibraryTests.swift` checks the shipped import and the off path.
