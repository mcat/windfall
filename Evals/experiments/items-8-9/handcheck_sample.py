"""Draw the items 8 and 9 hand-check sample, as the pre-registration fixes it.

The seed is the first 16 hex digits of the SHA-256 of the accepted file's
bytes, so the draw is fixed by the data and cannot be chosen after looking.
The sample is 10% of the cases, rounded up, and at least 34.

usage: python3 -I handcheck_sample.py Evals/dev-synth.jsonl OUT.md
"""
import hashlib
import json
import math
import random
import sys


def main():
    path, out = sys.argv[1], sys.argv[2]
    data = open(path, "rb").read()
    digest = hashlib.sha256(data).hexdigest()
    cases = [json.loads(line) for line in data.decode("utf-8").splitlines() if line.strip()]
    ids = sorted(case["id"] for case in cases)
    k = max(34, math.ceil(0.1 * len(ids)))
    rng = random.Random(int(digest[:16], 16))
    chosen = sorted(rng.sample(ids, k))
    by_id = {case["id"]: case for case in cases}
    with open(out, "w") as f:
        f.write(f"# Hand-check sample\n\nFile {path}, SHA-256 {digest}, {len(ids)} cases, sample {k}.\n\n")
        for case_id in chosen:
            f.write(f"## {case_id}\n\nVerdict: \nReason: \n\n```json\n{json.dumps(by_id[case_id], indent=1)}\n```\n\n")
    print(f"{len(ids)} cases, sample {k}, sha256 {digest}, written to {out}")


if __name__ == "__main__":
    main()
