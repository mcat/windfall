"""Split tldr pages into a seed side and a library side (roadmap items 8 and 9).

The split is the one the pre-registration `Evals/experiments/items-8-9.md`
fixes: a page named `n` is on the seed side when the first byte of the
SHA-256 of `windfall-items-8-9:n` is below 128, else on the library side.
The name is the page's file name without `.md`, so a page that exists in both
`pages/osx` and `pages/common` is on one side with both its files.

Only seed-side pages seed synthesized eval cases. `import_tldr.py` reads the
seed-side list this script writes and leaves those pages out, so no recipe
comes from a page a case was written from.

    python3 -I tools/tldr/seed_split.py --source ~/.windfall/tldr/9b9b9f1c
    python3 -I tools/tldr/seed_split.py --source ~/.windfall/tldr/9b9b9f1c \\
        --shards 6 --shard-dir "$TMPDIR/seeds"

The first writes `tools/tldr/seed-side.txt`. The second also writes
`shard-1.txt` to `shard-6.txt`: the seed-side page files, as absolute
paths, in shards of about the same number of examples, each mixing osx and
common pages. The tldr checkout is data: this script reads file names and
counts example lines, and runs nothing from it.
"""

import argparse
import hashlib
import re
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
DEFAULT_OUT = REPO / "tools" / "tldr" / "seed-side.txt"
PLATFORMS = ("osx", "common")
SALT = "windfall-items-8-9:"
COMMIT_LINE = re.compile(r"^# commit ([0-9a-f]{40})$")


def is_seed_side(name):
    """True when the page named `name` (no `.md`) is on the seed side."""
    return hashlib.sha256((SALT + name).encode("utf-8")).digest()[0] < 128


def page_files(source):
    """{name: [page files]} over pages/osx and pages/common, osx first."""
    pages = {}
    for platform in PLATFORMS:
        for page in sorted((source / "pages" / platform).glob("*.md")):
            pages.setdefault(page.stem, []).append(page)
    return pages


def read_commit(source):
    """The checkout's HEAD commit, read from `.git` without running git."""
    git = source / ".git"
    head = (git / "HEAD").read_text().strip() if (git / "HEAD").is_file() else ""
    if head.startswith("ref: "):
        ref = head[5:]
        loose = git / ref
        head = loose.read_text().strip() if loose.is_file() else ""
    return head if re.fullmatch(r"[0-9a-f]{40}", head) else None


def example_count(page):
    """The number of examples on a page: its lines that start with "- "."""
    return sum(1 for line in page.read_text(encoding="utf-8").split("\n") if line.strip().startswith("- "))


def read_list(path):
    """(commit or None, set of page names) from a seed-side list."""
    commit = None
    names = set()
    for line in Path(path).read_text(encoding="utf-8").split("\n"):
        line = line.strip()
        match = COMMIT_LINE.match(line)
        if match:
            commit = match.group(1)
        elif line and not line.startswith("#"):
            names.add(line)
    return commit, names


def list_text(commit, names, total):
    header = [
        "# Seed side of the tldr pages for roadmap items 8 and 9 (Evals/experiments/items-8-9.md).",
        "# A page named n is on the seed side when the first byte of SHA-256(\"windfall-items-8-9:\" + n) is below 128.",
        "# Made by: python3 -I tools/tldr/seed_split.py. tools/tldr/import_tldr.py leaves these pages out.",
        f"# commit {commit}",
        f"# {len(names)} of {total} page names, pages/osx and pages/common",
    ]
    return "\n".join(header + sorted(names)) + "\n"


def shards(pages, names, count):
    """Splits the seed-side names into `count` shards of about the same number of
    examples. Names go out largest first, osx names and common names taking
    turns, each to the shard with the fewest examples so far, so every shard
    mixes both folders. Returns a list of (examples, [page files])."""
    def weight(name):
        return sum(example_count(page) for page in pages[name])

    osx = sorted((n for n in names if pages[n][0].parent.name == "osx"), key=lambda n: (-weight(n), n))
    common = sorted((n for n in names if pages[n][0].parent.name != "osx"), key=lambda n: (-weight(n), n))
    order = []
    while osx or common:
        if osx:
            order.append(osx.pop(0))
        if common:
            order.append(common.pop(0))
    out = [[0, [], 0, 0] for _ in range(count)]  # examples, files, osx names, common names
    for name in order:
        is_osx = pages[name][0].parent.name == "osx"
        # Fewest examples first; among equals, the shard with fewer names from this folder.
        target = min(range(count), key=lambda i: (out[i][0], out[i][2 if is_osx else 3], i))
        out[target][0] += weight(name)
        out[target][1].extend(pages[name])
        out[target][2 if is_osx else 3] += 1
    return [(examples, sorted(files, key=lambda p: (p.parent.name, p.name))) for examples, files, _, _ in out]


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--source", required=True, type=Path, help="tldr checkout (holds pages/)")
    parser.add_argument("--commit", help="commit of --source, when it has no .git folder")
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT, help="the seed-side list (default: %(default)s)")
    parser.add_argument("--shards", type=int, default=0, help="also split the seed side into this many shards")
    parser.add_argument("--shard-dir", type=Path, help="folder for shard-1.txt ... (with --shards)")
    parser.add_argument("--check", action="store_true", help="only check that --out matches the split; write nothing")
    args = parser.parse_args()

    source = args.source.resolve()
    for platform in PLATFORMS:
        if not (source / "pages" / platform).is_dir():
            sys.exit(f"{source}/pages/{platform} is missing")
    commit = args.commit or read_commit(source)
    if commit is None or not re.fullmatch(r"[0-9a-f]{40}", commit):
        sys.exit("cannot read the commit from .git; pass --commit with the 40-character SHA")

    pages = page_files(source)
    seed = {name for name in pages if is_seed_side(name)}
    text = list_text(commit, seed, len(pages))
    if args.check:
        current = args.out.read_text(encoding="utf-8") if args.out.is_file() else ""
        if current != text:
            sys.exit(f"{args.out} does not match the split of {source} at {commit}")
        print(f"{args.out} matches: {len(seed)} of {len(pages)} page names on the seed side")
        return 0
    args.out.write_text(text, encoding="utf-8")
    print(f"wrote {args.out}: {len(seed)} of {len(pages)} page names on the seed side")

    if args.shards:
        if args.shards < 1 or args.shard_dir is None:
            sys.exit("--shards needs a positive count and --shard-dir")
        args.shard_dir.mkdir(parents=True, exist_ok=True)
        for index, (examples, files) in enumerate(shards(pages, seed, args.shards), start=1):
            path = args.shard_dir / f"shard-{index}.txt"
            path.write_text("".join(str(page) + "\n" for page in files), encoding="utf-8")
            osx = sum(1 for page in files if page.parent.name == "osx")
            print(f"wrote {path}: {len(files)} pages ({osx} osx, {len(files) - osx} common), {examples} examples")
    return 0


if __name__ == "__main__":
    sys.exit(main())
