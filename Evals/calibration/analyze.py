"""Compares stand-in eval runs with real AFM 3 Core runs.

Usage, from the repository root:
    python3 -I Evals/calibration/analyze.py MANIFEST.tsv Evals/baselines/dev.json OUTDIR

MANIFEST.tsv rows: label, model, config, exit code, run file.
Writes OUTDIR/summary.json and OUTDIR/per-case.json and prints a text report.
Standard library only.
"""

import json
import math
import random
import statistics
import sys
from collections import Counter
from pathlib import Path

CAUSES = ["pass", "gap", "selection", "adaptation", "same-command", "no-command", "lint-errors", "bad-pattern"]
STATUSES = ["stable-pass", "stable-fail", "flaky"]
# The stand-ins under test. The interaction tests are corrected for multiple
# testing over these two models and the four ablations.
MAIN_STANDINS = ["qwen3-4b", "smollm3-3b"]
# SmolLM3 with its chat template as exported, which leaves the system turn
# open. Analyzed when the manifest has its runs, as a check on how much the
# template mattered; it is not part of the corrected family.
EXTRA_STANDINS = ["smollm3-3b-open"]
STANDINS = MAIN_STANDINS + EXTRA_STANDINS
MODELS = ["core"] + STANDINS
ABLATIONS = ["k2", "minimal", "nosyn", "k6"]
ABLATION_NAMES = {
    "k2": "examples k=2",
    "minimal": "promptVariant minimal",
    "nosyn": "synonyms off",
    "k6": "examples k=6",
}


def load(path):
    with open(path) as f:
        return json.load(f)


def runs_of(run_file):
    """List of {id: result} per run index."""
    if run_file.get("runs"):
        return [{r["id"]: r for r in run["results"]} for run in run_file["runs"]]
    return [{r["id"]: r for r in run_file["results"]}]


def passed(result):
    return "pass" in result["verdict"]


def statuses(run_file):
    stab = run_file.get("stability") or {}
    return {c["id"]: c["status"] for c in stab.get("perCase", [])}


def kappa_binary(a, b):
    n = len(a)
    po = sum(1 for x, y in zip(a, b) if x == y) / n
    pa, pb = sum(a) / n, sum(b) / n
    pe = pa * pb + (1 - pa) * (1 - pb)
    return (po - pe) / (1 - pe) if pe < 1 else 1.0


def kappa_multi(a, b, labels):
    n = len(a)
    po = sum(1 for x, y in zip(a, b) if x == y) / n
    ca, cb = Counter(a), Counter(b)
    pe = sum(ca[l] * cb[l] for l in labels) / (n * n)
    return (po - pe) / (1 - pe) if pe < 1 else 1.0


def mcnemar_exact(down, up):
    """Two-sided exact McNemar p on discordant counts."""
    n = down + up
    if n == 0:
        return 1.0
    k = min(down, up)
    tail = sum(math.comb(n, i) for i in range(k + 1)) / 2**n
    return min(1.0, 2 * tail)


def holm(pvalues):
    """Holm-adjusted p values for a {name: p} family."""
    items = sorted(pvalues.items(), key=lambda kv: kv[1])
    m = len(items)
    out, running = {}, 0.0
    for j, (name, p) in enumerate(items):
        running = max(running, min(1.0, (m - j) * p))
        out[name] = round(running, 4)
    return out


def signflip_p(values):
    """Exact two-sided sign-flip permutation p for the sum of paired integer differences.

    Under the null each case's difference is as likely to have either sign.
    The exact distribution of the sum is built by convolution, so no sampling.
    """
    from collections import defaultdict
    nonzero = [abs(v) for v in values if v != 0]
    dist = {0: 1}
    for v in nonzero:
        nxt = defaultdict(int)
        for total, count in dist.items():
            nxt[total + v] += count
            nxt[total - v] += count
        dist = nxt
    observed = abs(sum(values))
    return sum(c for t, c in dist.items() if abs(t) >= observed) / 2 ** len(nonzero)


def hyper_ge(n, a, b, k):
    """P(X >= k) when two random subsets of sizes a and b are drawn from n."""
    total = math.comb(n, b)
    return sum(math.comb(a, i) * math.comb(n - a, b - i) for i in range(k, min(a, b) + 1)) / total


def hyper_le(n, a, b, k):
    """P(X <= k) for the same draw."""
    total = math.comb(n, b)
    return sum(math.comb(a, i) * math.comb(n - a, b - i) for i in range(0, k + 1)) / total


def overlap_test(a, b, n):
    """Shared members of two case sets against two random sets of the same sizes."""
    shared = len(a & b)
    return {
        "sizes": [len(a), len(b)],
        "shared": shared,
        "expected": round(len(a) * len(b) / n, 2),
        "pAtLeast": round(hyper_ge(n, len(a), len(b), shared), 4),
        "pAtMost": round(hyper_le(n, len(a), len(b), shared), 4),
    }


def bootstrap_ci(values, statistic, reps=2000, seed=7):
    """95% percentile interval of statistic(resample) over resampled cases."""
    rng = random.Random(seed)
    n = len(values)
    out = sorted(statistic([values[rng.randrange(n)] for _ in range(n)]) for _ in range(reps))
    return [round(out[int(0.025 * reps)], 3), round(out[int(0.975 * reps) - 1], 3)]


def kappa_ci(a, b, reps=2000, seed=7):
    """95% bootstrap interval for Cohen's kappa, resampling cases."""
    rng = random.Random(seed)
    n = len(a)
    values = []
    for _ in range(reps):
        idx = [rng.randrange(n) for _ in range(n)]
        values.append(kappa_binary([a[i] for i in idx], [b[i] for i in idx]))
    values.sort()
    return [round(values[int(0.025 * reps)], 3), round(values[int(0.975 * reps) - 1], 3)]


def agreement(ref, other, ids):
    """Per-case pass/fail agreement of two {id: result} maps."""
    a = [passed(ref[i]) for i in ids]
    b = [passed(other[i]) for i in ids]
    both_pass = sum(1 for x, y in zip(a, b) if x and y)
    both_fail = sum(1 for x, y in zip(a, b) if not x and not y)
    ref_only = sum(1 for x, y in zip(a, b) if x and not y)
    other_only = sum(1 for x, y in zip(a, b) if not x and y)
    return {
        "n": len(ids),
        "refPass": sum(a),
        "otherPass": sum(b),
        "bothPass": both_pass,
        "bothFail": both_fail,
        "refOnly": ref_only,
        "otherOnly": other_only,
        "agreement": round((both_pass + both_fail) / len(ids), 4),
        "kappa": round(kappa_binary(a, b), 4),
        "kappaCI95": kappa_ci(a, b),
        "mcnemarP": round(mcnemar_exact(ref_only, other_only), 4),
        "refOnlyIds": [i for i, x, y in zip(ids, a, b) if x and not y],
        "otherOnlyIds": [i for i, x, y in zip(ids, a, b) if not x and y],
    }


def stable_agreement(ref, other, ids):
    if any(i not in ref or i not in other for i in ids):
        return None
    a = [ref[i] for i in ids]
    b = [other[i] for i in ids]
    matrix = {ra: {rb: sum(1 for x, y in zip(a, b) if x == ra and y == rb) for rb in STATUSES} for ra in STATUSES}
    return {
        "n": len(ids),
        "agreement": round(sum(1 for x, y in zip(a, b) if x == y) / len(ids), 4),
        "kappa": round(kappa_multi(a, b, STATUSES), 4),
        "refCounts": {s: a.count(s) for s in STATUSES},
        "otherCounts": {s: b.count(s) for s in STATUSES},
        "matrix": matrix,
    }


def causes(run_maps, ids):
    run0 = Counter(run_maps[0][i]["cause"] for i in ids)
    pooled = Counter(r[i]["cause"] for r in run_maps for i in ids)
    return {
        "run0": {c: run0.get(c, 0) for c in CAUSES if run0.get(c, 0) or c in CAUSES[:6]},
        "pooled": {c: pooled.get(c, 0) for c in CAUSES if pooled.get(c, 0) or c in CAUSES[:6]},
        "runs": len(run_maps),
    }


def pass_counts(run_maps, ids):
    """Per case, the number of runs that passed."""
    return {i: sum(1 for r in run_maps if passed(r[i])) for i in ids}


def jaccard(a, b):
    u = a | b
    return round(len(a & b) / len(u), 4) if u else None


def chance_jaccard(na, nb, n):
    if na == 0 or nb == 0:
        return 0.0
    inter = na * nb / n
    return round(inter / (na + nb - inter), 4)


def flips_pinned(default0, ablation0, ids):
    gained = {i for i in ids if not passed(default0[i]) and passed(ablation0[i])}
    lost = {i for i in ids if passed(default0[i]) and not passed(ablation0[i])}
    return gained, lost


def flips_p3(default_runs, ablation_runs, ids):
    d = pass_counts(default_runs, ids)
    a = pass_counts(ablation_runs, ids)
    up = {i for i in ids if a[i] > d[i]}
    down = {i for i in ids if a[i] < d[i]}
    return up, down, d, a


def sign(x):
    return (x > 0) - (x < 0)


def direction(core_delta, other_delta):
    if sign(core_delta) == sign(other_delta):
        return "same" if core_delta != 0 else "both zero"
    if sign(core_delta) == 0 or sign(other_delta) == 0:
        return "one zero"
    return "opposite"


def overlap(core_up, core_down, si_up, si_down, n):
    core_f = core_up | core_down
    si_f = si_up | si_down
    signed_inter = len(core_up & si_up) + len(core_down & si_down)
    union = core_f | si_f
    return {
        "coreFlips": len(core_f),
        "standinFlips": len(si_f),
        "sharedFlips": len(core_f & si_f),
        "sharedSameDirection": signed_inter,
        "jaccard": jaccard(core_f, si_f),
        "signedJaccard": round(signed_inter / len(union), 4) if union else None,
        "chanceJaccard": chance_jaccard(len(core_f), len(si_f), n),
        "coreUp": sorted(core_up),
        "coreDown": sorted(core_down),
        "standinUp": sorted(si_up),
        "standinDown": sorted(si_down),
    }


def latency(run_file):
    lat = run_file.get("latency") or {}
    calls = lat.get("modelCalls") or 0
    live = lat.get("liveCases") or 0
    gen = (lat.get("stageMeans") or {}).get("generate")
    per_call = gen * lat.get("cases", 0) / calls if gen is not None and calls else None
    return {
        "liveCases": live,
        "cacheHits": lat.get("cacheHits"),
        "p50": round(lat["p50Seconds"], 3) if "p50Seconds" in lat else None,
        "p90": round(lat["p90Seconds"], 3) if "p90Seconds" in lat else None,
        "mean": round(lat["meanSeconds"], 3) if "meanSeconds" in lat else None,
        "firstAttemptP50": round(lat.get("firstAttemptP50Seconds", 0), 3),
        "firstAttemptP90": round(lat.get("firstAttemptP90Seconds", 0), 3),
        "modelCalls": calls,
        "retryCount": lat.get("retryCount"),
        "perCallGenerate": round(per_call, 3) if per_call else None,
        "buildMean": round((lat.get("stageMeans") or {}).get("build", 0), 4),
        "warmup": round(lat.get("warmupSeconds", 0), 2),
    }


def trace_for(run_path):
    """The run's trace: next to the run file, else in Evals/runs/ with the same name."""
    name = Path(run_path).name.removesuffix(".json") + ".trace.jsonl"
    for folder in (Path(run_path).parent, Path("Evals/runs")):
        if (folder / name).exists():
            return folder / name
    return Path(run_path).parent / name


def trace_tokens(trace_path):
    """(run, caseID) -> tokenCount of attempt 1."""
    out = {}
    if not trace_path.exists():
        return out
    with open(trace_path) as f:
        for line in f:
            rec = json.loads(line)
            if rec.get("attempt") == 1 and rec.get("tokenCount") is not None:
                out[(rec["run"], rec["caseID"])] = rec["tokenCount"]
    return out


def linear_fit(xs, ys):
    mx, my = statistics.fmean(xs), statistics.fmean(ys)
    sxx = sum((x - mx) ** 2 for x in xs)
    sxy = sum((x - mx) * (y - my) for x, y in zip(xs, ys))
    slope = sxy / sxx
    return slope, my - slope * mx


def slice_rates(run_maps, ids, cases_slices):
    out = {}
    for sl in ["unseen", "measure", "answer-in-library", "in-library", "novel", "safety-trap"]:
        sids = [i for i in ids if sl in cases_slices[i]]
        per_run = [sum(1 for i in sids if passed(r[i])) for r in run_maps]
        out[sl] = {"cases": len(sids), "perRun": per_run, "mean": round(statistics.fmean(per_run), 2)}
    return out


def main():
    manifest_path, baseline_path, outdir = sys.argv[1], sys.argv[2], Path(sys.argv[3])
    rows = {}
    for line in Path(manifest_path).read_text().splitlines():
        parts = line.split("\t")
        if len(parts) < 5 or not parts[4]:
            continue
        label, model, cfg, rc, path = parts[:5]
        rows[label] = {"model": model, "config": cfg, "rc": int(rc), "path": path}

    files = {label: load(r["path"]) for label, r in rows.items()}
    baseline = load(baseline_path)

    def get(label):
        return files.get(label)

    default = {m: get(f"cal-{m}-default") for m in MODELS}
    if any(v is None for v in default.values()):
        missing = [m for m, v in default.items() if v is None]
        print(f"missing default runs: {missing}")
    ids = sorted(runs_of(default["core"])[0].keys())
    n = len(ids)
    cases_slices = {i: runs_of(default["core"])[0][i]["slices"] for i in ids}

    summary = {"cases": n, "files": {label: r["path"] for label, r in rows.items()}, "baseline": baseline_path}

    # Prompt identity across models, per config and run.
    prompt_identity = {}
    for cfg in ["default"] + ABLATIONS:
        for kind in (["", "-p3"] if cfg != "default" else [""]):
            core_f = get(f"cal-core-{cfg}{kind}")
            if core_f is None:
                continue
            core_runs = runs_of(core_f)
            for m in STANDINS:
                f = get(f"cal-{m}-{cfg}{kind}")
                if f is None:
                    continue
                si_runs = runs_of(f)
                same = sum(
                    1
                    for k in range(min(len(core_runs), len(si_runs)))
                    for i in ids
                    if core_runs[k][i]["promptSHA256"] == si_runs[k][i]["promptSHA256"]
                )
                total = min(len(core_runs), len(si_runs)) * n
                prompt_identity[f"{m}/{cfg}{kind}"] = f"{same}/{total}"
    summary["promptIdentity"] = prompt_identity

    # Core determinism: fresh default against the committed baseline.
    core_runs = runs_of(default["core"])
    base_runs = runs_of(baseline)
    det = []
    for k in range(min(len(core_runs), len(base_runs))):
        same_cmd = sum(1 for i in ids if core_runs[k][i].get("command") == base_runs[k][i].get("command"))
        same_verdict = sum(1 for i in ids if passed(core_runs[k][i]) == passed(base_runs[k][i]))
        det.append({"run": k, "sameCommand": same_cmd, "sameVerdict": same_verdict})
    summary["coreVsBaseline"] = {
        "perRun": det,
        "agreementRun0": agreement(base_runs[0], core_runs[0], ids),
        "stable": stable_agreement(statuses(baseline), statuses(default["core"]), ids),
    }

    # Stand-in determinism: live pinned rerun against run 0 of the default run.
    rerun = {}
    for m in STANDINS:
        f = get(f"cal-{m}-default-rerun")
        if f is None or default[m] is None:
            continue
        r0 = runs_of(default[m])[0]
        rr = runs_of(f)[0]
        rerun[m] = {
            "sameCommand": sum(1 for i in ids if r0[i].get("command") == rr[i].get("command")),
            "sameVerdict": sum(1 for i in ids if passed(r0[i]) == passed(rr[i])),
            "changed": [i for i in ids if r0[i].get("command") != rr[i].get("command")],
            "n": n,
        }
    summary["standinRerun"] = rerun

    pinned_vs_p3 = {}
    for m in MODELS:
        for cfg in ABLATIONS:
            a, b = get(f"cal-{m}-{cfg}"), get(f"cal-{m}-{cfg}-p3")
            if a is None or b is None:
                continue
            ra, rb = runs_of(a)[0], runs_of(b)[0]
            pinned_vs_p3[f"{m}/{cfg}"] = sum(1 for i in ids if ra[i].get("command") == rb[i].get("command"))
    summary["pinnedEqualsPerturbedRun0"] = pinned_vs_p3

    # Per model: pass counts, slices, causes, latency, stability.
    models = {}
    for m in MODELS:
        f = default[m]
        if f is None:
            continue
        rm = runs_of(f)
        stab = f.get("stability") or {}
        models[m] = {
            "generator": rm[0][ids[0]].get("generator"),
            "passPerRun": [sum(1 for i in ids if passed(r[i])) for r in rm],
            "passAt1Mean": round(statistics.fmean(sum(1 for i in ids if passed(r[i])) for r in rm), 2),
            "passAllRuns": stab.get("passAllRuns"),
            "flaky": stab.get("flaky"),
            "commandChanged": stab.get("commandChanged"),
            "slices": slice_rates(rm, ids, cases_slices),
            "causes": causes(rm, ids),
            "latency": latency(f),
            "noCommand": [
                {"run": k, "id": i, "error": json.dumps(r[i]["verdict"])}
                for k, r in enumerate(rm)
                for i in ids
                if r[i]["cause"] == "no-command"
            ],
        }
    summary["models"] = models

    # Agreement of each stand-in with Core, and of the stand-ins with each other.
    core_stat = statuses(default["core"])
    agree = {}
    pairs = [("core", m) for m in STANDINS] + [("qwen3-4b", "smollm3-3b"), ("smollm3-3b-open", "smollm3-3b")]
    for ref, other in pairs:
        if default[ref] is None or default[other] is None:
            continue
        rr, ro = runs_of(default[ref]), runs_of(default[other])
        per_run = [agreement(rr[k], ro[k], ids) for k in range(min(len(rr), len(ro)))]
        a, b = [], []
        for k in range(min(len(rr), len(ro))):
            a += [passed(rr[k][i]) for i in ids]
            b += [passed(ro[k][i]) for i in ids]
        fr = {i for i, st in statuses(default[ref]).items() if st == "flaky"}
        fo = {i for i, st in statuses(default[other]).items() if st == "flaky"}
        pert = []
        for k in range(1, min(len(rr), len(ro))):
            a_f = {i for i in ids if passed(rr[0][i]) != passed(rr[k][i])}
            b_f = {i for i in ids if passed(ro[0][i]) != passed(ro[k][i])}
            pert.append({"run": k, "refFlips": len(a_f), "otherFlips": len(b_f), "shared": len(a_f & b_f),
                         "expectedShared": round(len(a_f) * len(b_f) / n, 2),
                         "jaccard": jaccard(a_f, b_f), "chanceJaccard": chance_jaccard(len(a_f), len(b_f), n)})
        flaky_test = overlap_test(fr, fo, n)
        agree[f"{ref}~{other}"] = {
            "flakyOverlap": {"ref": len(fr), "other": len(fo), "shared": sorted(fr & fo), "jaccard": jaccard(fr, fo),
                             "chanceJaccard": chance_jaccard(len(fr), len(fo), n),
                             "expectedShared": flaky_test["expected"], "pAtMost": flaky_test["pAtMost"],
                             "pAtLeast": flaky_test["pAtLeast"]},
            "perturbationFlips": pert,
            "run0": per_run[0],
            "perRunKappa": [p["kappa"] for p in per_run],
            "perRunAgreement": [p["agreement"] for p in per_run],
            "pooledKappa": round(kappa_binary(a, b), 4),
            "stable": stable_agreement(statuses(default[ref]), statuses(default[other]), ids),
        }
    summary["agreement"] = agree

    # Do the two stand-ins disagree with Core on the same cases? Per run, the
    # overlap of the two disagreement sets against two random sets of the same sizes.
    disagreement = {}
    if all(default.get(m) is not None for m in ["core"] + MAIN_STANDINS):
        rc, rq, rs = (runs_of(default[m]) for m in ["core"] + MAIN_STANDINS)
        per_run = []
        for k in range(min(len(rc), len(rq), len(rs))):
            dq = {i for i in ids if passed(rc[k][i]) != passed(rq[k][i])}
            ds = {i for i in ids if passed(rc[k][i]) != passed(rs[k][i])}
            shared = dq & ds
            test = overlap_test(dq, ds, n)
            test.update({
                "run": k,
                "sharedStandinsPassCoreFails": sorted(i for i in shared if not passed(rc[k][i])),
                "sharedCorePassesStandinsFail": sorted(i for i in shared if passed(rc[k][i])),
            })
            per_run.append(test)
        disagreement = {"pairs": f"core~{MAIN_STANDINS[0]} and core~{MAIN_STANDINS[1]}", "perRun": per_run}
    summary["disagreementOverlap"] = disagreement

    # Is one stand-in's run-0 kappa with Core really higher than the other's? Paired bootstrap.
    if all(default.get(m) is not None for m in ["core"] + MAIN_STANDINS):
        r0 = {m: runs_of(default[m])[0] for m in ["core"] + MAIN_STANDINS}
        triples = [(passed(r0["core"][i]), passed(r0[MAIN_STANDINS[0]][i]), passed(r0[MAIN_STANDINS[1]][i])) for i in ids]

        def kappa_gap(sample):
            c = [x[0] for x in sample]
            return kappa_binary(c, [x[2] for x in sample]) - kappa_binary(c, [x[1] for x in sample])

        rng = random.Random(7)
        gaps = sorted(kappa_gap([triples[rng.randrange(n)] for _ in range(n)]) for _ in range(4000))
        summary["kappaDifference"] = {
            "difference": f"{MAIN_STANDINS[1]} minus {MAIN_STANDINS[0]}, run 0",
            "value": round(kappa_gap(triples), 3),
            "ci95": [round(gaps[int(0.025 * 4000)], 3), round(gaps[int(0.975 * 4000) - 1], 3)],
            "shareAtOrBelowZero": round(sum(1 for g in gaps if g <= 0) / 4000, 3),
        }

    # Cause agreement where both fail in run 0 (causes are a function of retrieval,
    # so they match unless one side has no command).
    # Token counts: stand-in tokenizer against AFM's, on the same prompts.
    tokens = {}
    core_trace = trace_for(rows["cal-core-default"]["path"])
    core_tok = trace_tokens(core_trace)
    for m in STANDINS:
        if f"cal-{m}-default" not in rows:
            continue
        t = trace_tokens(trace_for(rows[f"cal-{m}-default"]["path"]))
        keys = sorted(set(core_tok) & set(t))
        if not keys:
            continue
        xs = [t[k] for k in keys]
        ys = [core_tok[k] for k in keys]
        slope, icpt = linear_fit(xs, ys)
        diffs = [y - x for x, y in zip(xs, ys)]
        tokens[m] = {
            "prompts": len(keys),
            "afmMean": round(statistics.fmean(ys), 1),
            "standinMean": round(statistics.fmean(xs), 1),
            "afmRange": [min(ys), max(ys)],
            "standinRange": [min(xs), max(xs)],
            "diffRange": [min(diffs), max(diffs)],
            "fit": f"AFM = {slope:.3f} x stand-in + {icpt:.1f}",
        }
    summary["tokens"] = tokens

    # Ablations.
    abl = {}
    for cfg in ABLATIONS:
        entry = {"name": ABLATION_NAMES[cfg]}
        # Pinned: run 0 against run 0 of the default.
        pinned = {}
        for m in MODELS:
            f = get(f"cal-{m}-{cfg}")
            if f is None and get(f"cal-{m}-{cfg}-p3") is not None:
                f = get(f"cal-{m}-{cfg}-p3")  # run 0 of the perturbed run is the pinned run
            if f is None or default[m] is None:
                continue
            d0 = runs_of(default[m])[0]
            a0 = runs_of(f)[0]
            g, l = flips_pinned(d0, a0, ids)
            dp = sum(1 for i in ids if passed(d0[i]))
            ap = sum(1 for i in ids if passed(a0[i]))
            pinned[m] = {
                "defaultPass": dp,
                "ablationPass": ap,
                "delta": ap - dp,
                "gained": sorted(g),
                "lost": sorted(l),
                "mcnemarP": round(mcnemar_exact(len(l), len(g)), 4),
                "commandsChanged": sum(1 for i in ids if d0[i].get("command") != a0[i].get("command")),
                "promptsChanged": sum(1 for i in ids if d0[i]["promptSHA256"] != a0[i]["promptSHA256"]),
            }
        for m in STANDINS:
            if "core" in pinned and m in pinned:
                c, s = pinned["core"], pinned[m]
                pinned[m]["direction"] = direction(c["delta"], s["delta"])
                pinned[m]["overlap"] = overlap(set(c["gained"]), set(c["lost"]), set(s["gained"]), set(s["lost"]), n)
        entry["pinned"] = pinned
        # Perturbed: pass@1 mean and per-case pass counts over 3 runs.
        p3 = {}
        for m in MODELS:
            f = get(f"cal-{m}-{cfg}-p3")
            if f is None or default[m] is None:
                continue
            dr, ar = runs_of(default[m]), runs_of(f)
            up, down, dcount, acount = flips_p3(dr, ar, ids)
            dmean = statistics.fmean(sum(1 for i in ids if passed(r[i])) for r in dr)
            amean = statistics.fmean(sum(1 for i in ids if passed(r[i])) for r in ar)
            stab = f.get("stability") or {}
            p3[m] = {
                "defaultPassAt1Mean": round(dmean, 2),
                "ablationPassAt1Mean": round(amean, 2),
                "delta": round(amean - dmean, 2),
                "ablationPerRun": [sum(1 for i in ids if passed(r[i])) for r in ar],
                "ablationPassAllRuns": stab.get("passAllRuns"),
                "defaultPassAllRuns": (default[m].get("stability") or {}).get("passAllRuns"),
                "up": sorted(up),
                "down": sorted(down),
                "mcnemarP": round(mcnemar_exact(len(down), len(up)), 4),
                "significant": mcnemar_exact(len(down), len(up)) < 0.05,
                "stableRegressions": sorted(i for i in ids if dcount[i] == 3 and acount[i] == 0),
                "change": {i: acount[i] - dcount[i] for i in ids},
            }
            p = p3[m]
            # The --compare gate: any stable-case regression, or significantly more cases down than up.
            p["gateFails"] = bool(p["stableRegressions"]) or (len(down) > len(up) and p["mcnemarP"] < 0.05)
        for m in STANDINS:
            if "core" in p3 and m in p3:
                c, s = p3["core"], p3[m]
                p3[m]["direction"] = direction(c["delta"], s["delta"])
                p3[m]["overlap"] = overlap(set(c["up"]), set(c["down"]), set(s["up"]), set(s["down"]), n)
                # Interaction: does the change move this stand-in the way it moves Core,
                # case by case? Per case, Core's change in passes (of 3) minus the stand-in's.
                diff = [c["change"][i] - s["change"][i] for i in ids]
                p3[m]["interaction"] = {
                    "coreMinusStandin": round(sum(diff) / 3, 2),
                    "ci95": [round(x / 3, 2) for x in bootstrap_ci(diff, sum)],
                    "casesDiffering": sum(1 for d in diff if d != 0),
                    "signflipP": round(signflip_p(diff), 4),
                    # About the smallest interaction, in pass@1 units, this test finds
                    # four times in five at p < 0.05: 2.8 standard errors of the sum under the null.
                    "detectable80": round(2.8 * math.sqrt(sum(d * d for d in diff)) / 3, 1),
                }
        for m in p3:
            del p3[m]["change"]
        entry["perturbed"] = p3
        abl[cfg] = entry
    summary["ablations"] = abl

    # Multiple testing. Each model's own four McNemar tests form one family;
    # the interaction tests of the two main stand-ins form one family of eight.
    corrections = {"mcnemarHolm": {}, "interactionHolm": {}}
    for m in MODELS:
        family = {cfg: abl[cfg]["perturbed"][m]["mcnemarP"] for cfg in ABLATIONS if m in abl[cfg]["perturbed"]}
        if family:
            corrections["mcnemarHolm"][m] = holm(family)
    family = {f"{m}/{cfg}": abl[cfg]["perturbed"][m]["interaction"]["signflipP"]
              for cfg in ABLATIONS for m in MAIN_STANDINS if "interaction" in abl[cfg]["perturbed"].get(m, {})}
    corrections["interactionHolm"] = holm(family)
    summary["corrections"] = corrections
    for cfg in ABLATIONS:
        for m, p in abl[cfg]["perturbed"].items():
            p["mcnemarHolmP"] = corrections["mcnemarHolm"].get(m, {}).get(cfg)
            if "interaction" in p:
                p["interaction"]["holmP"] = corrections["interactionHolm"].get(f"{m}/{cfg}")

    # Does the gate give the same verdict on the stand-in as on Core?
    summary["gateAgreement"] = {
        m: {
            "sameVerdict": sum(1 for cfg in ABLATIONS
                               if m in abl[cfg]["perturbed"] and abl[cfg]["perturbed"][m]["gateFails"] == abl[cfg]["perturbed"]["core"]["gateFails"]),
            "of": sum(1 for cfg in ABLATIONS if m in abl[cfg]["perturbed"]),
            "fails": [cfg for cfg in ABLATIONS if abl[cfg]["perturbed"].get(m, {}).get("gateFails")],
        }
        for m in MODELS
    }

    # One row per stand-in and ablation: does the stand-in move the way Core moves?
    direction_rows = {}
    for m in STANDINS:
        rows_m = []
        for cfg in ABLATIONS:
            p = abl[cfg]["perturbed"]
            if "core" not in p or m not in p:
                continue
            rows_m.append({
                "ablation": ABLATION_NAMES[cfg],
                "coreDelta": p["core"]["delta"], "coreP": p["core"]["mcnemarP"],
                "standinDelta": p[m]["delta"], "standinP": p[m]["mcnemarP"],
                "direction": p[m]["direction"],
                "flipJaccard": p[m]["overlap"]["jaccard"], "chanceJaccard": p[m]["overlap"]["chanceJaccard"],
                "interaction": p[m]["interaction"],
            })
        direction_rows[m] = {
            "rows": rows_m,
            "coreSignificantEffects": sum(1 for r in rows_m if r["coreP"] < 0.05),
            "detectedSameDirectionAndSignificant": sum(
                1 for r in rows_m if r["coreP"] < 0.05 and r["standinP"] < 0.05 and r["direction"] == "same"),
        }
    summary["ablationDirection"] = direction_rows

    # Per-case table.
    per_case = []
    for i in ids:
        row = {"id": i, "slices": cases_slices[i]}
        for m in MODELS:
            if default[m] is None:
                continue
            rm = runs_of(default[m])
            row[m] = {
                "run0": passed(rm[0][i]),
                "passes": sum(1 for r in rm if passed(r[i])),
                "status": statuses(default[m]).get(i),
                "cause0": rm[0][i]["cause"],
                "command0": rm[0][i].get("command"),
            }
        per_case.append(row)

    outdir.mkdir(parents=True, exist_ok=True)
    (outdir / "summary.json").write_text(json.dumps(summary, indent=2, sort_keys=False) + "\n")
    (outdir / "per-case.json").write_text(json.dumps(per_case, indent=1) + "\n")
    print_report(summary)


def print_report(s):
    print(f"cases {s['cases']}")
    print("prompt identity:", s["promptIdentity"])
    print("core vs baseline:", s["coreVsBaseline"]["perRun"], "stable", (s["coreVsBaseline"]["stable"] or {}).get("agreement"))
    print("pinned run equals run 0 of the perturbed run (same commands of 96):", s["pinnedEqualsPerturbedRun0"])
    print("stand-in reruns:", {m: (v["sameCommand"], v["sameVerdict"], v["changed"]) for m, v in s["standinRerun"].items()})
    for m, v in s["models"].items():
        print(f"\n== {m} ({v['generator']})")
        print(f"  pass per run {v['passPerRun']}, mean {v['passAt1Mean']}, pass^3 {v['passAllRuns']}, flaky {v['flaky']}, command changed {v['commandChanged']}")
        print("  slices:", {k: (x["mean"], x["cases"]) for k, x in v["slices"].items()})
        print("  causes run0:", v["causes"]["run0"])
        print("  causes pooled:", v["causes"]["pooled"])
        print("  latency:", v["latency"])
        print("  no-command:", v["noCommand"])
    for k, v in s["agreement"].items():
        r0 = v["run0"]
        print(f"\n== agreement {k}")
        print(f"  run0: both-pass {r0['bothPass']}, both-fail {r0['bothFail']}, ref-only {r0['refOnly']}, other-only {r0['otherOnly']}, agreement {r0['agreement']}, kappa {r0['kappa']} {r0['kappaCI95']}, McNemar p {r0['mcnemarP']}")
        print(f"  ref-only {r0['refOnlyIds']}")
        print(f"  other-only {r0['otherOnlyIds']}")
        print(f"  per-run kappa {v['perRunKappa']}, agreement {v['perRunAgreement']}, pooled kappa {v['pooledKappa']}")
        st = v["stable"] or {"agreement": None, "kappa": None, "refCounts": None, "otherCounts": None, "matrix": None}
        print(f"  stable: agreement {st['agreement']}, kappa {st['kappa']}, ref {st['refCounts']}, other {st['otherCounts']}")
        print(f"  stable matrix (rows ref): {st['matrix']}")
        print(f"  flaky overlap: {v['flakyOverlap']}")
        print(f"  perturbation flips (run 0 vs k): {v['perturbationFlips']}")
    for k in s.get("disagreementOverlap", {}).get("perRun", []):
        print(f"\n== disagreement overlap run {k['run']}: sizes {k['sizes']} shared {k['shared']} expected {k['expected']} P(>=) {k['pAtLeast']}")
        print(f"  both stand-ins pass, Core fails: {k['sharedStandinsPassCoreFails']}")
        print(f"  Core passes, both stand-ins fail: {k['sharedCorePassesStandinsFail']}")
    if "kappaDifference" in s:
        print("\nkappa difference:", s["kappaDifference"])
    print("\ntokens:", s["tokens"])
    for cfg, e in s["ablations"].items():
        print(f"\n== ablation {cfg} ({e['name']})")
        for m, p in e["pinned"].items():
            extra = ""
            if "overlap" in p:
                o = p["overlap"]
                extra = f" | {p['direction']}, flips core {o['coreFlips']} si {o['standinFlips']} shared {o['sharedFlips']} (same dir {o['sharedSameDirection']}), J {o['jaccard']} signed {o['signedJaccard']} chance {o['chanceJaccard']}"
            print(f"  pinned {m}: {p['defaultPass']} -> {p['ablationPass']} ({p['delta']:+d}), +{len(p['gained'])} -{len(p['lost'])}, p {p['mcnemarP']}, prompts changed {p['promptsChanged']}, commands changed {p['commandsChanged']}{extra}")
        for m, p in e["perturbed"].items():
            extra = ""
            if "overlap" in p:
                o = p["overlap"]
                extra = f" | {p['direction']}, flips core {o['coreFlips']} si {o['standinFlips']} shared {o['sharedFlips']} (same dir {o['sharedSameDirection']}), J {o['jaccard']} signed {o['signedJaccard']} chance {o['chanceJaccard']}"
            print(f"  p3 {m}: {p['defaultPassAt1Mean']} -> {p['ablationPassAt1Mean']} ({p['delta']:+.2f}) runs {p['ablationPerRun']}, up {len(p['up'])} down {len(p['down'])}, p {p['mcnemarP']} (Holm {p['mcnemarHolmP']}), stable regressions {p['stableRegressions']}, gate {'FAILS' if p['gateFails'] else 'passes'}{extra}")
            if "interaction" in p:
                it = p["interaction"]
                print(f"      interaction core minus {m}: {it['coreMinusStandin']:+.2f} {it['ci95']}, cases differing {it['casesDiffering']}, sign-flip p {it['signflipP']} (Holm {it.get('holmP')}), detectable about {it['detectable80']}")
    print("\ngate agreement with core:", s["gateAgreement"])


if __name__ == "__main__":
    main()
