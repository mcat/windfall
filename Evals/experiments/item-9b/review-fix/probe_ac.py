"""Append variant commands to each case's alsoCorrect (or nearMiss). Usage: probe_ac.py CASES VARIANTS.json OUT [nm]"""
import json, sys
cases = [json.loads(l) for l in open(sys.argv[1])]
var = json.load(open(sys.argv[2]))
field = 'nearMiss' if len(sys.argv) > 4 and sys.argv[4] == 'nm' else 'alsoCorrect'
n = 0
with open(sys.argv[3], 'w') as out:
    for c in cases:
        vs = var.get(c['id'])
        if not vs:
            continue
        c = dict(c)
        c[field] = list(c.get(field) or []) + vs
        out.write(json.dumps(c) + '\n')
        n += 1
print('cases', n)
