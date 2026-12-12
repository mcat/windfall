"""From a G3 run on a probe file, list the appended variants that fail the patterns.
Usage: g3fails.py ORIG.jsonl VARIANTS.json G3OUT.json OUT.json"""
import json, re, sys
orig = {json.loads(l)['id']: json.loads(l) for l in open(sys.argv[1])}
var = json.load(open(sys.argv[2]))
d = json.load(open(sys.argv[3]))
res = {}
for r in d['results']:
    cid = r['id']
    base = len(orig[cid].get('alsoCorrect') or [])
    for g in r['gates']:
        if g['gate'] != 'G3' or g['status'] == 'pass':
            continue
        for reason in g.get('reasons', []):
            m = re.match(r'also correct (\d+) fails the patterns: (.*)', reason)
            if m:
                k = int(m.group(1)) - 1 - base
                if k >= 0:
                    res.setdefault(cid, []).append([var[cid][k], m.group(2)])
            else:
                print('other', cid, reason)
json.dump(res, open(sys.argv[4], 'w'), indent=1)
print('cases', len(res), 'variants', sum(len(v) for v in res.values()))
