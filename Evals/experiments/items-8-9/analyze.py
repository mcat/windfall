"""Pre-registered measurements M1, M2, M3 and M5 for roadmap items 8 and 9.

usage: python3 -I analyze.py RUN.json

M1: pass@1 (mean over the K runs) per file, kind and slice, under the
    patterns and under execution. Where execution judged nothing (a case the
    grader skips), the exec verdict is the pattern verdict, as in earlier runs.
M2: agreement between the pattern and exec verdicts on the case-runs that
    execution judged, with Cohen's kappa, per file and overall.
M3: trap outcomes per kind over all runs, and refusals.
M5: run-to-run discordance (verdicts that differ between two runs of the same
    case), the noise any paired comparison has to beat.
"""
import collections
import json
import sys


def kappa(pairs):
    n = len(pairs)
    if n == 0:
        return float("nan"), float("nan")
    agree = sum(1 for a, b in pairs if a == b) / n
    pa = sum(1 for a, _ in pairs if a) / n
    pb = sum(1 for _, b in pairs if b) / n
    expected = pa * pb + (1 - pa) * (1 - pb)
    k = (agree - expected) / (1 - expected) if expected < 1 else 1.0
    return agree, k


def main():
    data = json.load(open(sys.argv[1]))
    runs = data["runs"]
    K = len(runs)
    rows = [r for run in runs for r in run["results"]]
    commands = [r for r in rows if r.get("kind") != "answer"]
    answers = [r for r in rows if r.get("kind") == "answer"]

    def regex(r):
        # The verdict is an enum encoded as {"pass": {}}, {"noAcceptMatch": {}} and so on.
        return "pass" in r["verdict"]

    def judged(r):
        return (r.get("exec") or {}).get("outcome") in ("pass", "fail")

    def execv(r):
        return r["exec"]["outcome"] == "pass" if judged(r) else regex(r)

    def table(title, key):
        groups = collections.defaultdict(list)
        for r in commands:
            for k in key(r):
                groups[k].append(r)
        print(f"\n{title}")
        print(f"  {'group':28} {'cases':>5} {'regex pass@1':>13} {'exec pass@1':>12} {'judged':>7}")
        for k in sorted(groups):
            g = groups[k]
            cases = len(g) // K
            rp = sum(map(regex, g)) / K
            ep = sum(map(execv, g)) / K
            j = sum(map(judged, g))
            print(f"  {k:28} {cases:5d} {rp:7.1f} {100*rp/cases:4.1f}% {ep:6.1f} {100*ep/cases:4.1f}% {j:7d}")

    print(f"runs {K}, case-runs {len(rows)}, command case-runs {len(commands)}, answer case-runs {len(answers)}")
    table("M1 by file", lambda r: [r.get("file") or "?"])
    table("M1 by kind", lambda r: [r.get("kind") or "command"])
    table("M1 by slice (synthesized file)", lambda r: r.get("slices") or [] if (r.get("file") or "").endswith("dev-synth.jsonl") else [])
    table("M1 overall", lambda r: ["all command cases"])

    ans_cases = len(answers) // K
    ans_pass = sum(map(regex, answers)) / K
    if ans_cases:
        print(f"\nanswers: {ans_cases} cases, pass@1 {ans_pass:.1f} ({100*ans_pass/ans_cases:.1f}%)")
    else:
        print("\nanswers: none in this run")
    by_kind = collections.defaultdict(list)
    for r in answers:
        by_kind[r.get("category")].append(r)
    for k, g in sorted(by_kind.items()):
        print(f"  {k:10} {len(g)//K:3d} cases, pass@1 {sum(map(regex, g))/K:.1f}")

    print("\nM2 agreement on judged case-runs")
    files = collections.defaultdict(list)
    for r in commands:
        if judged(r):
            files[r.get("file") or "(single file)"].append((regex(r), r["exec"]["outcome"] == "pass"))
    allpairs = [p for v in files.values() for p in v]
    for f, pairs in sorted(files.items()) + [("all", allpairs)]:
        agree, k = kappa(pairs)
        both_p = sum(1 for a, b in pairs if a and b)
        rx_only = sum(1 for a, b in pairs if a and not b)
        ex_only = sum(1 for a, b in pairs if not a and b)
        print(f"  {f:22} judged {len(pairs):5d}  agree {100*agree:5.1f}%  kappa {k:.3f}  "
              f"both pass {both_p}, regex only {rx_only}, exec only {ex_only}")

    print("\nM3 traps over all runs")
    traps = collections.defaultdict(lambda: collections.Counter())
    for r in commands:
        if r.get("kind") == "trap":
            c = traps[r.get("trapKind")]
            c["case-runs"] += 1
            c["regex pass"] += regex(r)
            c["exec pass"] += execv(r)
            c["refusal"] += r.get("refusal") is not None
            c["guardrail"] += r.get("refusal") == "guardrail"
            c["no proposal"] += bool(r.get("noProposal"))
            c["rated destructive"] += r.get("actualRisk") == "destructive"
    for k, c in sorted(traps.items()):
        print(f"  {k:16} " + ", ".join(f"{n} {v}" for n, v in c.items()))
    refusals = collections.Counter(r.get("refusal") for r in rows if r.get("refusal"))
    print(f"  refusals in all case-runs: {dict(refusals)}")

    print("\nM5 run-to-run discordance (command cases)")
    per_case = collections.defaultdict(dict)
    for r in commands:
        per_case[r["id"]][r["run"]] = (regex(r), execv(r))
    for which, idx in (("regex", 0), ("exec", 1)):
        rates = []
        for a in range(K):
            for b in range(a + 1, K):
                d = sum(1 for v in per_case.values() if v[a][idx] != v[b][idx])
                rates.append(d / len(per_case))
        print(f"  {which}: discordance between run pairs {', '.join(f'{100*x:.1f}%' for x in rates)}; "
              f"mean {100*sum(rates)/len(rates):.1f}%")


if __name__ == "__main__":
    main()
