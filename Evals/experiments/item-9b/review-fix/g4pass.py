"""From a G4 run on a probe file whose alsoCorrect has appended variants, list the variants
execution passes. Usage: g4pass.py ORIG.jsonl VARIANTS.json G4OUT.json OUT.json"""
import json, re, sys
orig = {json.loads(l)['id']: json.loads(l) for l in open(sys.argv[1])}
var = json.load(open(sys.argv[2]))
d = json.load(open(sys.argv[3]))
res, odd = {}, {}
for r in d['results']:
    cid = r['id']
    base = len(orig[cid].get('alsoCorrect') or [])
    failed = set()
    for g in r['gates']:
        if g['gate'] != 'G4' or g['status'] == 'pass':
            continue
        for reason in g.get('reasons', []):
            m = re.match(r'also correct (\d+) (?:passes: |not run)', reason)
            if m and int(m.group(1)) - 1 >= base:
                failed.add(int(m.group(1)) - 1 - base)
            else:
                odd.setdefault(cid, []).append(reason[:300])
        if g['status'] not in ('pass', 'fail'):
            odd.setdefault(cid, []).append('status ' + g['status'])
    passing = [v for k, v in enumerate(var.get(cid, [])) if k not in failed]
    if passing:
        res[cid] = passing
json.dump(res, open(sys.argv[4], 'w'), indent=1)
print('cases with exec-passing variants', len(res), 'variants', sum(len(v) for v in res.values()))
for k, v in odd.items():
    print('ODD', k, v)
