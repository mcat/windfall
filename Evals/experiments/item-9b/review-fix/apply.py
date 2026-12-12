"""Apply the item 9b review corrections to the merged file.

Usage: apply.py MERGED.jsonl sweep-forms.json OUT.jsonl RECORD.json

How the inputs were made, all with the frozen release binary and no model:
  1. mutate.py and mutate2.py rewrite each reference in common ways (variants as JSON).
  2. probe_ac.py appends the variants to alsoCorrect; windfall eval --case-check --gates G3 --json;
     g3fails.py keeps the variants the patterns refuse.
  3. probe_ac.py again with those; --case-check --gates G4 --json; g4pass.py keeps the variants
     execution passes on both fixture variants.
  4. filter_forms.py drops the uncommon or unsafe kinds and writes sweep-forms.json.
spec.py holds the drops (finding 4) and the hand edits (findings 1 to 3); lit2re.py builds the
anchored pattern for an accepted form; record.py and merge_drops.py write the records.
"""
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lit2re import lit2re  # noqa: E402
from classify import classify  # noqa: E402
import spec  # noqa: E402

orig = [json.loads(l) for l in open(sys.argv[1])]
sweep = json.load(open(sys.argv[2])) if os.path.exists(sys.argv[2]) else {}
out_path, rec_path = sys.argv[3], sys.argv[4]


def accepts(c, cmd):
    if any(re.search(p, cmd) for p in c.get('rejectAll') or []):
        return False
    return any(re.search(p, cmd) for p in c['acceptAny'])


def note(c, text):
    n = c.get('notes', '').rstrip()
    c['notes'] = (n + ' ' if n else '') + text


record = {'dropped': [], 'changed': []}
cases = []
for c in orig:
    cid = c['id']
    if cid in spec.DROPS:
        kept, why = spec.DROPS[cid]
        record['dropped'].append({'id': cid, 'kept': kept, 'request': c['request'],
                                  'reference': c['references'][0], 'reason': why})
        continue
    c = json.loads(json.dumps(c))
    changes = []
    findings = set()
    e = spec.EDITS.get(cid)
    if e:
        findings.add(e['finding'])
        if 'request' in e:
            changes.append({'field': 'request', 'from': c['request'], 'to': e['request']})
            c['request'] = e['request']
        if 'mode' in e:
            changes.append({'field': 'mode', 'from': c.get('mode', 'lines'), 'to': e['mode']})
            c['mode'] = e['mode']
        if 'acceptAny' in e:
            changes.append({'field': 'acceptAny', 'from': c['acceptAny'], 'to': e['acceptAny']})
            c['acceptAny'] = list(e['acceptAny'])
        for a, b in e.get('patternSub', []):
            new = [p.replace(a, b) for p in c['acceptAny']]
            assert new != c['acceptAny'], (cid, a)
            changes.append({'field': 'acceptAny', 'from': c['acceptAny'], 'to': new})
            c['acceptAny'] = new
        for a, b in e.get('rejectSub', []):
            new = [p.replace(a, b) for p in c['rejectAll']]
            assert new != c['rejectAll'], (cid, a)
            changes.append({'field': 'rejectAll', 'from': c['rejectAll'], 'to': new})
            c['rejectAll'] = new
        if e.get('addReject'):
            c['rejectAll'] = list(c.get('rejectAll') or []) + e['addReject']
            changes.append({'field': 'rejectAll', 'added': e['addReject']})
        if e.get('addNearMiss'):
            c['nearMiss'] = list(c.get('nearMiss') or []) + [x for x in e['addNearMiss'] if x not in c.get('nearMiss', [])]
            changes.append({'field': 'nearMiss', 'added': e['addNearMiss']})
        note(c, 'Review fix (item 9b review, finding %d): %s' % (e['finding'], e['why']))
    explicit = []
    if e and e.get('addAlso'):
        explicit += [(f, e['finding']) for f in e['addAlso']]
    for f in spec.REVIEW_FORMS.get(cid, []):
        explicit.append((f, 1))
    added_also, added_pat, swept = [], [], []
    for f, fnd in explicit:
        if f in (c.get('references') or []) or f in (c.get('alsoCorrect') or []):
            continue
        findings.add(fnd)
        c['alsoCorrect'] = list(c.get('alsoCorrect') or []) + [f]
        added_also.append(f)
        if not accepts(c, f):
            p = lit2re(f)
            assert re.search(p, f), (cid, f, p)
            if any(re.search(r, f) for r in c.get('rejectAll') or []):
                print('REJECTED BY rejectAll', cid, f)
            c['acceptAny'] = c['acceptAny'] + [p]
            added_pat.append(p)
    # sweep forms: execution passed them on both variants and the patterns refused them
    sw = [f for f in sweep.get(cid, []) if f not in (c.get('references') or []) and f not in (c.get('alsoCorrect') or [])]
    ref_pats = [lit2re(r) for r in c['references']]
    kinds = {}
    for f in sw:
        if accepts(c, f):
            continue
        findings.add(1)
        swept.append(f)
        hit = [p for p in ref_pats if re.search(p, f)]
        p = hit[0] if hit else lit2re(f)
        assert re.search(p, f), (cid, f, p)
        if any(re.search(r, f) for r in c.get('rejectAll') or []):
            print('REJECTED BY rejectAll', cid, f)
            continue
        if p not in c['acceptAny']:
            c['acceptAny'] = c['acceptAny'] + [p]
            added_pat.append(p)
        k = classify(f, c['references'])
        kinds.setdefault(k, []).append(f)
    # keep one form of each kind in alsoCorrect, at most 4 per case
    keep = [v[0] for v in kinds.values()][:4]
    for f in keep:
        c['alsoCorrect'] = list(c.get('alsoCorrect') or []) + [f]
        added_also.append(f)
    if added_also:
        changes.append({'field': 'alsoCorrect', 'added': added_also})
    if swept:
        changes.append({'field': 'sweptForms', 'accepted': swept})
    if added_pat:
        changes.append({'field': 'acceptAny', 'added': added_pat})
    n_ref = len([f for f in spec.REVIEW_FORMS.get(cid, []) if f in added_also])
    if n_ref or swept:
        what = []
        if n_ref:
            what.append('the review named %s' % ('a correct form' if n_ref == 1 else '%d correct forms' % n_ref))
        if swept:
            words = {'quotes': 'quoting', 'dotslash': './', 'spacing': 'spacing', 'counts': 'flag spelling',
                     'flags': 'flag order', 'cat-pipe': 'cat FILE |', 'redirect-in': '< FILE', 'xargs': 'xargs',
                     'exec-end': '-exec ending', 'and-semicolon': '; for &&', 'mkdir-p': 'mkdir -p', 'ls-1': 'ls -1',
                     'rm-rf': 'rm -rf', 'cp-r': 'cp -R', 'home-var': '$HOME', 'stderr': '2>/dev/null',
                     'type-f': '-type f', 'other': 'other rewrites', 'trailing-slash': 'a trailing slash',
                     'long-opt': 'long option spelling', 'awk-space': 'spacing in awk', 'sort-tail': 'sort | tail',
                     'tool': 'another tool or step'}
            ks = sorted({words.get(classify(f, c['references']), 'other rewrites') for f in swept})
            what.append('a sweep of common rewrites found %d more (%s)' % (len(swept), ', '.join(ks)))
        note(c, 'Review fix (item 9b review, finding 1): The patterns refused correct commands that execution passes: %s. '
                'They are accepted now, and %s listed in alsoCorrect.' % (
                    '; '.join(what), 'one of each kind is' if swept else 'each is'))
    # self-check with Python's re (the binary's G3 has the last word)
    for r in (c.get('references') or []) + (c.get('alsoCorrect') or []):
        if not accepts(c, r):
            print('PY-G3 refuses', cid, r)
    for r in c.get('nearMiss') or []:
        if accepts(c, r):
            print('PY-G3 passes near miss', cid, r)
    if changes:
        record['changed'].append({'id': cid, 'findings': sorted(findings), 'changes': changes})
    cases.append(c)

with open(out_path, 'w') as fh:
    for c in cases:
        fh.write(json.dumps(c, ensure_ascii=False) + '\n')
json.dump(record, open(rec_path, 'w'), indent=1, ensure_ascii=False)
print('cases', len(cases), 'dropped', len(record['dropped']), 'changed', len(record['changed']))
