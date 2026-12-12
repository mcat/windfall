"""Upper bound for a prefix prewarm (roadmap item 24, second part).

usage: python3 -I Evals/experiments/prewarm-bound/bound.py [TRACE.jsonl]

Computes what Evals/experiments/prewarm-bound.md registers, from the trace of
the session-retry run, and prints it as Markdown. With no argument it reads
Evals/runs/20261125-224452-4a256c1-dirty-session-retry.trace.jsonl under the
current folder, so run it from the root of the main checkout, where that
git-ignored trace lives, or pass the trace's path. It stops unless the trace
and the pre-registration have the SHA-256 the pre-registration names and the
results file records.

It makes no model call and runs nothing. It reads only numbers, the
`instructions` and `prompt` text (for the position of the example block and
character counts) and the length of `rawCommand` and `rawExplanation`. It
prints case ids and numbers only, never a request, a command or file content.
Standard library only.

Each step names the part of the pre-registration it follows.
"""
import hashlib
import json
import random
import statistics
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
PREREGISTRATION = HERE.parent / "prewarm-bound.md"
DEFAULT_TRACE = Path("Evals/runs/20261125-224452-4a256c1-dirty-session-retry.trace.jsonl")
EXPECTED_PREREG_SHA256 = "dd65d391b55ae33fc23de35742f9f37b2db7e76a7e027780c93dd41f7d0961ff"
EXPECTED_TRACE_SHA256 = "caf596c969cdd61a2356ef3e5660e77d477db4a324616275614a3d61662aa757"

# "Data": first attempts of runs 0 and 2 only.
SELECTED_RUNS = (0, 2)
ALL_RUNS = (0, 1, 2)
# "Method": 2,000 bootstrap resamples with a fixed seed, 95% intervals.
RESAMPLES = 2000
SEED = 20261125
INTERVAL = (0.025, 0.975)
# "Method": the bound uses the 90th percentile of prefix tokens.
PREFIX_PERCENTILE = 0.90
# "Decision rule": 0.3 s.
THRESHOLD_SECONDS = 0.3
# "Method": the prefix is the input text before this word.
EXAMPLES_HEADER = "Examples:"


def sha256(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def quantile(values, q):
    """The q quantile by linear interpolation between order statistics
    (the "linear" or type 7 rule): position q * (n - 1) in the sorted list."""
    xs = sorted(values)
    pos = q * (len(xs) - 1)
    lo = int(pos)
    hi = min(lo + 1, len(xs) - 1)
    return xs[lo] + (xs[hi] - xs[lo]) * (pos - lo)


def ols(rows, ys):
    """Ordinary least squares with an intercept column already in `rows`.
    Solves the normal equations X'X beta = X'y by Gaussian elimination with
    partial pivoting. Returns (beta, R squared)."""
    k = len(rows[0])
    xtx = [[sum(r[i] * r[j] for r in rows) for j in range(k)] for i in range(k)]
    xty = [sum(r[i] * y for r, y in zip(rows, ys)) for i in range(k)]
    m = [xtx[i] + [xty[i]] for i in range(k)]
    for col in range(k):
        pivot = max(range(col, k), key=lambda i: abs(m[i][col]))
        m[col], m[pivot] = m[pivot], m[col]
        for i in range(k):
            if i != col:
                f = m[i][col] / m[col][col]
                m[i] = [a - f * b for a, b in zip(m[i], m[col])]
    beta = [m[i][k] / m[i][i] for i in range(k)]
    fitted = [sum(b * x for b, x in zip(beta, r)) for r in rows]
    mean = sum(ys) / len(ys)
    ss_res = sum((y - f) ** 2 for y, f in zip(ys, fitted))
    ss_tot = sum((y - mean) ** 2 for y in ys)
    return beta, 1 - ss_res / ss_tot


# ---------------------------------------------------------------------------
# Data selection ("Data")
# ---------------------------------------------------------------------------

def load(path):
    return [json.loads(line) for line in Path(path).read_text().splitlines() if line.strip()]


def has_command(line):
    """"a command": the trace's `command`, the command after output cleanup,
    is present and not empty."""
    return bool(line.get("command"))


def has_sdk_count(line):
    """"an SDK totalTokenCount": `totalTokenCount` is present."""
    return line.get("totalTokenCount") is not None


def select(lines, runs):
    """First attempts (`attempt` 1) of `runs` with a command and an SDK count."""
    return [l for l in lines if l["attempt"] == 1 and l["run"] in runs and has_command(l) and has_sdk_count(l)]


# ---------------------------------------------------------------------------
# Characters per token of the answer ("Method", output tokens)
# ---------------------------------------------------------------------------

def answer_characters(line):
    """The length in characters of `rawCommand` plus `rawExplanation`."""
    return len(line["rawCommand"]) + len(line["rawExplanation"])


def characters_per_token(selected):
    """The trace holds no SDK count of the answer alone, so the ratio is set
    on the calls where the answer's tokens can be checked against the SDK:
    the selected first attempts. In each, `totalTokenCount` is the SDK's
    count of input and answer, and `tokenCount` is the on-device
    tokenizer's count of the instructions and the prompt, the text the call
    sends. Their difference is the answer's tokens plus tokens that do not
    depend on the answer (the SDK's turn markers, the response schema it adds,
    the JSON around the two fields). So an OLS line of that difference on
    the answer's characters, with an intercept, has the answer's tokens per
    character as its slope, and the ratio is 1 / slope.

    Returns the ratio and the line's details."""
    xs = [answer_characters(l) for l in selected]
    ys = [l["totalTokenCount"] - l["tokenCount"] for l in selected]
    (intercept, slope), r2 = ols([[1.0, x] for x in xs], ys)
    n = len(xs)
    mean_x = sum(xs) / n
    resid = [y - intercept - slope * x for x, y in zip(xs, ys)]
    resid_sd = (sum(e * e for e in resid) / (n - 2)) ** 0.5
    slope_se = resid_sd / sum((x - mean_x) ** 2 for x in xs) ** 0.5
    return 1 / slope, {"n": n, "intercept": intercept, "slope": slope, "slope_se": slope_se,
                       "r2": r2, "resid_sd": resid_sd}


# ---------------------------------------------------------------------------
# Definitions ("Method", the table)
# ---------------------------------------------------------------------------

def prefix_share(line):
    """The share of the input text that comes before "Examples:", by
    character count. The input text is `instructions` followed by `prompt`.
    With no example block the prefix is all of `instructions`."""
    instructions, prompt = line["instructions"], line["prompt"]
    text = instructions + prompt
    at = text.find(EXAMPLES_HEADER)
    if at < 0:
        assert line["examplesInPrompt"] == 0, line["caseID"]
        return len(instructions) / len(text)
    # The example block is the last part of the instructions; check that the
    # word found is its header and nothing earlier.
    assert line["examplesInPrompt"] > 0 and at < len(instructions), line["caseID"]
    assert instructions[at - 2:at] == "\n\n" and instructions[at:].startswith(EXAMPLES_HEADER + "\n"), line["caseID"]
    return at / len(text)


def derive(line, ratio):
    """One first attempt's quantities."""
    time = line["stages"]["generate"]                       # time, seconds
    total = line["totalTokenCount"]                         # total tokens, SDK
    output = answer_characters(line) / ratio                # output tokens, estimated
    inp = total - output                                    # input tokens
    share = prefix_share(line)
    return {"case": line["caseID"], "run": line["run"], "time": time, "total": total,
            "output": output, "input": inp, "share": share, "prefix": inp * share}


# ---------------------------------------------------------------------------
# The fit and its bootstrap ("Method")
# ---------------------------------------------------------------------------

def fit(points):
    """time = a + b * input tokens + c * output tokens, by OLS."""
    beta, r2 = ols([[1.0, p["input"], p["output"]] for p in points], [p["time"] for p in points])
    return beta, r2


def bootstrap(points, seed, groups=None):
    """2,000 resamples of the attempts, with replacement, each the size of
    the sample, refitted each time. The ratio stays the one set above.
    With `groups` (a sensitivity check, not registered) whole cases are
    resampled instead, each drawn case bringing all its attempts.
    Returns the list of (a, b, c)."""
    rng = random.Random(seed)
    out = []
    if groups is None:
        n = len(points)
        for _ in range(RESAMPLES):
            sample = [points[i] for i in rng.choices(range(n), k=n)]
            out.append(fit(sample)[0])
    else:
        keys = sorted(groups)
        for _ in range(RESAMPLES):
            sample = [p for key in rng.choices(keys, k=len(keys)) for p in groups[key]]
            out.append(fit(sample)[0])
    return out


def intervals(draws):
    return [(quantile([d[j] for d in draws], INTERVAL[0]), quantile([d[j] for d in draws], INTERVAL[1])) for j in range(3)]


def analyse(points, seed):
    beta, r2 = fit(points)
    draws = bootstrap(points, seed)
    ci = intervals(draws)
    p90_prefix = quantile([p["prefix"] for p in points], PREFIX_PERCENTILE)
    median_prefix = quantile([p["prefix"] for p in points], 0.5)
    return {"beta": beta, "r2": r2, "ci": ci, "p90_prefix": p90_prefix, "median_prefix": median_prefix,
            "bound": ci[1][1] * p90_prefix, "point_median": beta[1] * median_prefix}


# ---------------------------------------------------------------------------
# Printing
# ---------------------------------------------------------------------------

def row(*cells):
    print("| " + " | ".join(str(c) for c in cells) + " |")


def header(*cells):
    row(*cells)
    row(*["---"] * len(cells))


def coefficient_table(result):
    header("Coefficient", "Point", "95% interval, low", "95% interval, high")
    names = ("a, seconds", "b, seconds per input token", "c, seconds per output token")
    for name, value, (lo, hi) in zip(names, result["beta"], result["ci"]):
        row(name, f"{value:.6f}", f"{lo:.6f}", f"{hi:.6f}")


def main():
    trace = Path(sys.argv[1]) if len(sys.argv) > 1 else DEFAULT_TRACE
    first_prereg, first_trace = sha256(PREREGISTRATION), sha256(trace)
    if first_prereg != EXPECTED_PREREG_SHA256 or first_trace != EXPECTED_TRACE_SHA256:
        sys.exit(f"hash mismatch: pre-registration {first_prereg}, trace {first_trace}")

    print("## Hashes at the start\n")
    header("File", "SHA-256")
    row("`Evals/experiments/prewarm-bound.md`", f"`{first_prereg}`")
    row(f"`{trace.name}`", f"`{first_trace}`")
    print(f"\nPython {sys.version.split()[0]}, seed {SEED}, {RESAMPLES} resamples.\n")

    lines = load(trace)

    # Selection counts.
    print("## Selection\n")
    header("Run", "Trace lines", "First attempts", "First attempts without a command", "Without an SDK count",
           "Selected")
    for run in ALL_RUNS:
        mine = [l for l in lines if l["run"] == run]
        first = [l for l in mine if l["attempt"] == 1]
        row(run, len(mine), len(first), sum(not has_command(l) for l in first),
            sum(not has_sdk_count(l) for l in first), len(select(lines, (run,))))
    selected = select(lines, SELECTED_RUNS)
    row("0 and 2", sum(l["run"] in SELECTED_RUNS for l in lines),
        sum(l["attempt"] == 1 and l["run"] in SELECTED_RUNS for l in lines),
        sum(l["attempt"] == 1 and l["run"] in SELECTED_RUNS and not has_command(l) for l in lines),
        sum(l["attempt"] == 1 and l["run"] in SELECTED_RUNS and not has_sdk_count(l) for l in lines),
        len(selected))
    left_out = [(l["run"], l["caseID"]) for l in lines
                if l["attempt"] == 1 and l["run"] in SELECTED_RUNS and not (has_command(l) and has_sdk_count(l))]
    print("\nFirst attempts of runs 0 and 2 left out: " + ", ".join(f"`{c}` run {r}" for r, c in sorted(left_out)) + ".")
    no_block = sum(1 for l in selected if EXAMPLES_HEADER not in l["instructions"] + l["prompt"])
    print(f"Selected attempts without an example block: {no_block}.\n")

    # Characters per token.
    ratio, line = characters_per_token(selected)
    print("## Characters per token of the answer\n")
    header("Quantity", "Value")
    row("Attempts", line["n"])
    row("Intercept, tokens", f"{line['intercept']:.2f}")
    row("Slope, tokens per answer character", f"{line['slope']:.4f}")
    row("Slope standard error", f"{line['slope_se']:.4f}")
    row("R squared", f"{line['r2']:.4f}")
    row("Residual standard deviation, tokens", f"{line['resid_sd']:.2f}")
    row("**Characters per token, 1 / slope**", f"**{ratio:.4f}**")
    print()

    points = [derive(l, ratio) for l in selected]

    # Distributions.
    print("## Distributions over the selected attempts\n")
    header("Quantity", "Min", "p10", "p25", "Median", "p75", "p90", "Max", "Mean")
    for key, name, fmt in (("time", "time, s", ".3f"), ("total", "total tokens", ".1f"),
                           ("output", "output tokens", ".1f"), ("input", "input tokens", ".1f"),
                           ("share", "prefix share of input text", ".4f"), ("prefix", "prefix tokens", ".1f")):
        vals = [p[key] for p in points]
        qs = [min(vals)] + [quantile(vals, q) for q in (0.10, 0.25, 0.50, 0.75, 0.90)] + [max(vals), statistics.fmean(vals)]
        row(name, *[format(v, fmt) for v in qs])
    print()

    # The fit and the bound.
    main_result = analyse(points, SEED)
    print("## Fit: time = a + b x input tokens + c x output tokens (runs 0 and 2)\n")
    print(f"n = {len(points)}, R squared = {main_result['r2']:.4f}\n")
    coefficient_table(main_result)
    print("\n## Bound\n")
    header("Quantity", "Value")
    row("Upper end of b's 95% interval, s per token", f"{main_result['ci'][1][1]:.6f}")
    row("90th percentile of prefix tokens", f"{main_result['p90_prefix']:.1f}")
    row("**Bound, s**", f"**{main_result['bound']:.4f}**")
    row("Threshold, s", f"{THRESHOLD_SECONDS}")
    row("Bound under the threshold", "yes" if main_result["bound"] < THRESHOLD_SECONDS else "no")
    print()
    if main_result["bound"] < THRESHOLD_SECONDS:
        print("Decision: the bound is under 0.3 s, so a prefix prewarm is not worth a live run. Item 24 closes.\n")
    else:
        print(f"Decision: the bound is {main_result['bound']:.3f} s, not under 0.3 s, so a live latency "
              "experiment gets its own pre-registration.\n")

    # Reported, deciding nothing.
    print("## Reported, deciding nothing\n")
    header("Quantity", "Value")
    row("R squared of the fit", f"{main_result['r2']:.4f}")
    row("Median prefix tokens", f"{main_result['median_prefix']:.1f}")
    row("b's point estimate x median prefix, s", f"{main_result['point_median']:.4f}")
    print()

    all_points = [derive(l, ratio) for l in select(lines, ALL_RUNS)]
    all_result = analyse(all_points, SEED)
    print("### The same fit on all three runs\n")
    print(f"n = {len(all_points)}, R squared = {all_result['r2']:.4f}, the same ratio and seed.\n")
    coefficient_table(all_result)
    print(f"\nFor reading only: upper end of b x 90th percentile of prefix tokens "
          f"({all_result['p90_prefix']:.1f}) = {all_result['bound']:.4f} s.\n")

    print("### Time against input tokens, by decile of input tokens (runs 0 and 2)\n")
    print("Attempts sorted by input tokens (ties by run and case id), group k holding "
          "positions floor(k n / 10) to floor((k + 1) n / 10) - 1.\n")
    header("Decile", "n", "Input tokens, min", "Input tokens, max", "Input tokens, median", "Time median, s",
           "Time mean, s", "Time p90, s")
    ordered = sorted(points, key=lambda p: (p["input"], p["run"], p["case"]))
    n = len(ordered)
    for k in range(10):
        group = ordered[k * n // 10:(k + 1) * n // 10]
        ins, ts = [p["input"] for p in group], [p["time"] for p in group]
        row(k + 1, len(group), f"{min(ins):.1f}", f"{max(ins):.1f}", f"{quantile(ins, 0.5):.1f}",
            f"{quantile(ts, 0.5):.3f}", f"{statistics.fmean(ts):.3f}", f"{quantile(ts, 0.9):.3f}")
    print()

    # Sensitivity checks, not registered and deciding nothing.
    print("## Sensitivity checks, not registered\n")
    print("Other characters-per-token ratios. b and a do not depend on the ratio: input tokens are total "
          "tokens minus answer characters / ratio, so the fit spans the same columns for any ratio.\n")
    first_all = [l for l in lines if l["attempt"] == 1 and has_sdk_count(l)]
    input_ratio = statistics.median(len(l["instructions"] + "\n\n" + l["prompt"]) / l["tokenCount"]
                                    for l in first_all)
    by_case = {}
    for l in lines:
        by_case.setdefault((l["run"], l["caseID"]), {})[l["attempt"]] = l
    turn_x, turn_y = [], []
    for attempts in by_case.values():
        first, turn = attempts.get(1), attempts.get(2)
        if first and turn and turn.get("session") == "turn" and has_sdk_count(first) and has_sdk_count(turn):
            turn_x.append(answer_characters(turn))
            turn_y.append(turn["totalTokenCount"] - first["totalTokenCount"] - turn["tokenCount"])
    (_, turn_slope), _ = ols([[1.0, x] for x in turn_x], turn_y)
    header("Ratio, characters per token", "Where it comes from", "b, s per token", "b high", "p90 prefix tokens",
           "Bound, s")
    for value, source in ((ratio, "registered: first attempts of runs 0 and 2"),
                          (input_ratio, "median of the tokenizer's input text ratio, first attempts"),
                          (1 / turn_slope, f"turns, total minus first total minus tokenCount, n = {len(turn_x)}")):
        result = analyse([derive(l, value) for l in selected], SEED)
        row(f"{value:.3f}", source, f"{result['beta'][1]:.6f}", f"{result['ci'][1][1]:.6f}",
            f"{result['p90_prefix']:.1f}", f"{result['bound']:.4f}")
    print("\nThe fit on each run alone, point estimates, the registered ratio.\n")
    header("Run", "n", "a, s", "b, s per input token", "c, s per output token", "R squared")
    for run in ALL_RUNS:
        beta, r2 = fit([derive(l, ratio) for l in select(lines, (run,))])
        row(run, len(select(lines, (run,))), f"{beta[0]:.6f}", f"{beta[1]:.6f}", f"{beta[2]:.6f}", f"{r2:.4f}")
    groups = {}
    for p in points:
        groups.setdefault(p["case"], []).append(p)
    case_ci = intervals(bootstrap(points, SEED, groups=groups))
    print(f"\nResampling whole cases ({len(groups)} cases) instead of attempts: b's 95% interval "
          f"{case_ci[1][0]:.6f} to {case_ci[1][1]:.6f}, bound {case_ci[1][1] * main_result['p90_prefix']:.4f} s.\n")

    last_prereg, last_trace = sha256(PREREGISTRATION), sha256(trace)
    print("## Hashes at the end\n")
    header("File", "SHA-256")
    row("`Evals/experiments/prewarm-bound.md`", f"`{last_prereg}`")
    row(f"`{trace.name}`", f"`{last_trace}`")
    if (last_prereg, last_trace) != (first_prereg, first_trace):
        sys.exit("a file changed during the computation")


if __name__ == "__main__":
    main()
