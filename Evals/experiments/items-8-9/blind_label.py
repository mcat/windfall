"""Blind check of the wf ? answer scorer (pre-registration M4 and D3).

Step 1, draw: picks 60 answer results from a run file at random, seeded by
the run file's SHA-256, and writes a labelling sheet that shows only what a
reader needs to judge an answer: the command, its exit status, its output,
the question and the answer. The scorer's verdict, the case's mustMention
and mustNotMention patterns and its reference answer stay out of the sheet;
they go to a separate key file, which is not opened until labelling is done.

    python3 -I blind_label.py draw RUN.json Evals/answer.jsonl OUTDIR

Step 2, score: reads OUTDIR/labels.json ({"1": true, "2": false, ...}, true
when the answer is right) and reports agreement and Cohen's kappa between
the labels and the scorer.

    python3 -I blind_label.py score OUTDIR
"""
import hashlib
import json
import os
import random
import sys

SAMPLE = 60


def draw(run_path, cases_path, out_dir):
    data = open(run_path, "rb").read()
    digest = hashlib.sha256(data).hexdigest()
    run = json.loads(data)
    cases = {}
    for line in open(cases_path, encoding="utf-8"):
        if line.strip():
            case = json.loads(line)
            cases[case["id"]] = case
    # Every perturbed run's results are under "runs"; the top-level "results" holds run 0 only.
    rows = [r for each in run["runs"] for r in each["results"]]
    answers = [r for r in rows if r.get("kind") == "answer" and r["id"] in cases]
    answers.sort(key=lambda r: (r["id"], r["run"]))
    rng = random.Random(int(digest[:16], 16))
    chosen = rng.sample(answers, min(SAMPLE, len(answers)))
    os.makedirs(out_dir, exist_ok=True)
    sheet, key = [], {}
    for n, result in enumerate(chosen, 1):
        case = cases[result["id"]]
        text = (result.get("answer") or {}).get("text")
        sheet.append(
            f"## {n}\n\n"
            f"Command: `{case.get('lastCommand')}` (exit {case.get('lastStatus')})\n\n"
            f"Question: {case.get('question') or '(none: explain the output)'}\n\n"
            f"Output:\n\n```\n{case.get('lastOutput', '')}\n```\n\n"
            f"Answer:\n\n```\n{text if text is not None else '(no answer)'}\n```\n"
        )
        # The verdict is an enum encoded as {"pass": {}}, {"answerMiss": {...}} and so on.
        key[str(n)] = {"id": result["id"], "run": result["run"], "scorerPassed": "pass" in result["verdict"]}
    with open(os.path.join(out_dir, "sheet.md"), "w", encoding="utf-8") as f:
        f.write(f"# Answers to label\n\nRun file SHA-256 {digest}; {len(answers)} answer results, {len(chosen)} drawn.\n\n")
        f.write("\n".join(sheet))
    with open(os.path.join(out_dir, "key.json"), "w") as f:
        json.dump(key, f, indent=1)
    print(f"{len(answers)} answer results, {len(chosen)} drawn; sheet.md and key.json in {out_dir}")


def score(out_dir):
    key = json.load(open(os.path.join(out_dir, "key.json")))
    labels = json.load(open(os.path.join(out_dir, "labels.json")))
    pairs = [(bool(labels[n]), key[n]["scorerPassed"]) for n in key if n in labels]
    n = len(pairs)
    both_right = sum(1 for a, b in pairs if a and b)
    both_wrong = sum(1 for a, b in pairs if not a and not b)
    label_only = sum(1 for a, b in pairs if a and not b)
    scorer_only = sum(1 for a, b in pairs if not a and b)
    observed = (both_right + both_wrong) / n
    p_label = (both_right + label_only) / n
    p_scorer = (both_right + scorer_only) / n
    expected = p_label * p_scorer + (1 - p_label) * (1 - p_scorer)
    kappa = (observed - expected) / (1 - expected) if expected < 1 else 1.0
    print(f"labelled {n}: both right {both_right}, both wrong {both_wrong}, "
          f"right by label only {label_only}, right by scorer only {scorer_only}")
    print(f"agreement {observed:.3f}, Cohen's kappa {kappa:.3f}")
    for k in sorted(key, key=int):
        if k in labels and bool(labels[k]) != key[k]["scorerPassed"]:
            print(f"  disagree {k}: {key[k]['id']} run {key[k]['run']}: label {labels[k]}, scorer {key[k]['scorerPassed']}")


if __name__ == "__main__":
    if sys.argv[1] == "draw":
        draw(sys.argv[2], sys.argv[3], sys.argv[4])
    elif sys.argv[1] == "score":
        score(sys.argv[2])
    else:
        sys.exit(__doc__)
