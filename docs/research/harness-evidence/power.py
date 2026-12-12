import math, random
random.seed(7)
def mcnemar_p(b, c):
    n = b + c
    if n == 0: return 1.0
    k = min(b, c)
    s = sum(math.comb(n, i) for i in range(k + 1)) / 2**n
    return min(1.0, 2 * s)
def sim(n, pw, pl, reps=20000):
    hit = 0
    for _ in range(reps):
        b = c = 0
        for _ in range(n):
            u = random.random()
            if u < pw: b += 1
            elif u < pw + pl: c += 1
        if b > c and mcnemar_p(b, c) < 0.05: hit += 1
    return hit / reps
print("Power of exact McNemar (two-sided 0.05), win/loss expressed as expected cases at n=96")
for n in (96, 300, 500):
    for (w, l) in ((2, 0), (3, 1), (4, 1), (5, 2), (8, 3)):
        pw, pl = w / 96, l / 96
        print(f"n={n:4d}  expected wins/loss per 96 = {w}/{l} (net {100*(pw-pl):.1f} pp): power={sim(n, pw, pl, 4000 if n>96 else 20000):.2f}")
# Nightly gate: lower 95% bound of paired difference > -3 pp, for a build with NO true change
def gate_pass_rate(n, pd, reps=20000):
    ok = 0
    for _ in range(reps):
        b = c = 0
        for _ in range(n):
            u = random.random()
            if u < pd / 2: b += 1
            elif u < pd: c += 1
        d = (b - c) / n
        var = ((b + c) / n - d * d) / n
        lo = d - 1.96 * math.sqrt(max(var, 0))
        if lo > -0.03: ok += 1
    return ok / reps
print("\nNightly gate (lower 95% bound of paired diff > -3 pp), build with no true change")
for n in (96, 300):
    for pd in (0.01, 0.02, 0.04, 0.08, 0.12):
        print(f"n={n:4d} discordant share={pd:.2f}: passes {gate_pass_rate(n, pd, 5000 if n>96 else 20000):.2f}")
