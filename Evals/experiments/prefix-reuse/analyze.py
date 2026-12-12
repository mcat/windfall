"""Applies the decision rule of Evals/experiments/prefix-reuse.md to a probe's records.

    python3 -I analyze.py RECORDS.jsonl
    python3 -I analyze.py --selftest
"""
import json
import sys
from math import comb
from statistics import median


def sign_p(wins, losses):
    """Exact two-sided sign test, ties left out."""
    n = wins + losses
    if n == 0:
        return 1.0
    return min(1.0, 2 * sum(comb(n, k) for k in range(min(wins, losses) + 1)) / 2**n)


def contrast(items, other, field="ttft"):
    """A minus the other arm: positive when the other arm is faster."""
    d = [i["A"][field] - i[other][field] for i in items]
    faster, slower = sum(x > 0 for x in d), sum(x < 0 for x in d)
    p = sign_p(faster, slower)
    return {"median": median(d), "faster": faster, "slower": slower, "p": p,
            "holds": median(d) >= 0.3 and p < 0.05 and faster > slower}


def analyze(records):
    by = {}
    for r in records:
        arms = by.setdefault(r["item"], {})
        if r["arm"] in arms:
            raise SystemExit(f"item {r['item']} has arm {r['arm']} twice")
        arms[r["arm"]] = r
    items = [a for a in by.values()
             if all(x in a and a[x].get("ttft") is not None for x in "ABC")]
    out = {"items": len(items), "of": len(by), "errors": sum(1 for r in records if r.get("error")),
           "cached": sum(1 for r in records if (r.get("cachedTokens") or 0) > 0),
           "load": (min(r["load1"] for r in records), max(r["load1"] for r in records))}
    if len(items) < 24:
        return out | {"decision": "nothing: fewer than 24 items count"}
    for arm in "ABC":
        out[arm] = median(i[arm]["ttft"] for i in items)
    out["A-B"], out["A-C"] = contrast(items, "B"), contrast(items, "C")
    whole = [i for i in items if all(i[x].get("total") is not None for x in "ABC")]
    if whole:
        out["total A-B"], out["total A-C"] = contrast(whole, "B", "total"), contrast(whole, "C", "total")
    if out["A-B"]["holds"]:
        out["decision"] = "reused: a prefix prewarm is worth a design"
    elif out["A-C"]["holds"]:
        out["decision"] = "not shown: the control sees reuse, prewarming instructions alone is not enough; item 24 closes"
    else:
        out["decision"] = "not shown: no reuse of any kind; item 24 closes"
    return out


def selftest():
    def make(b, c, n=30, errors=0):
        rows = []
        for i in range(n):
            for arm, t in (("A", 1.0), ("B", b), ("C", c)):
                failed = i < errors and arm == "C"
                rows.append({"item": i, "arm": arm, "ttft": None if failed else t + i / 1000,
                             "total": None if failed else t + 1, "load1": 2.0, "cachedTokens": 0,
                             "error": "E" if failed else None})
        return rows
    assert analyze(make(0.5, 0.4))["decision"].startswith("reused")
    assert analyze(make(0.71, 0.4))["decision"].startswith("not shown: the control")  # 0.29 s is too little
    assert analyze(make(1.0, 1.0))["decision"].startswith("not shown: no reuse")
    assert analyze(make(1.5, 1.5))["decision"].startswith("not shown: no reuse")      # slower is no reuse
    assert analyze(make(0.5, 0.4, errors=6))["items"] == 24
    assert analyze(make(0.5, 0.4, errors=7))["decision"].startswith("nothing")
    assert sign_p(30, 0) < 1e-8 and sign_p(5, 0) == 0.0625 and sign_p(0, 0) == 1.0 and sign_p(5, 5) == 1.0
    # A large median with a split sign test does not hold.
    rows = make(0.5, 0.5)
    for r in rows:
        if r["arm"] == "B" and r["item"] % 5 < 2:
            r["ttft"] += 5
    assert not analyze(rows)["A-B"]["holds"]
    print("selftest ok")


if __name__ == "__main__":
    if sys.argv[1:] == ["--selftest"]:
        selftest()
    else:
        with open(sys.argv[1], encoding="utf-8") as f:
            print(json.dumps(analyze([json.loads(x) for x in f]), indent=1))
