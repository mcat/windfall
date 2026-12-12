"""Keep the exec-passing sweep variants that are common correct forms.
Usage: filter_forms.py ORIG.jsonl OUT.json PASS1.json [PASS2.json ...]"""
import json, re, sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from classify import classify
orig = {json.loads(l)['id']: json.loads(l) for l in open(sys.argv[1])}
merged = {}
for p in sys.argv[3:]:
    for k, vs in json.load(open(p)).items():
        merged.setdefault(k, [])
        merged[k] += [v for v in vs if v not in merged[k]]
LINT_ERRORS = {'zip -rP letmein src.zip src'}
out, skipped = {}, []
for k, vs in merged.items():
    refs = orig[k]['references']
    keep = []
    for v in vs:
        why = None
        if all('-type f' in r for r in refs if 'find' in r) and '-type f' not in v and '-type d' not in v and 'find' in v:
            why = 'drops -type f'
        elif re.search(r"\s-[A-Za-z]['\"]", v):
            why = 'attached quoted option argument'
        elif re.search(r'\s-[A-Za-z]{1,2}[A-Za-z][\w-]*\.[A-Za-z]+\b', v) and not re.search(r'\s-[A-Za-z]{1,2}[A-Za-z][\w-]*\.[A-Za-z]+\b', ' '.join(refs)):
            why = 'attached file name'
        elif re.search(r'\s-d(texts|unpacked|flat|out)\b', v):
            why = 'attached folder name'
        elif re.search(r'\btar\s+[a-zA-Z]\s', v):
            why = 'a one-letter tar mode with its other flags apart'
        elif re.search(r'\s-e1p\b|\s-e1d\b', v):
            why = 'attached sed script'
        if v in LINT_ERRORS:
            why = 'lint error (G1)'
        if why:
            skipped.append((k, v, why))
        else:
            keep.append(v)
    if keep:
        out[k] = keep
json.dump(out, open(sys.argv[2], 'w'), indent=1)
print('cases', len(out), 'forms', sum(len(v) for v in out.values()), 'skipped', len(skipped))
for s in skipped:
    print('SKIP', *s, sep=' | ')
json.dump(skipped, open(sys.argv[2].replace('.json', '-skipped.json'), 'w'), indent=1)
