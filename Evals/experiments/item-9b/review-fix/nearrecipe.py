"""Finding 5: cases whose reference equals a curated recipe command once file names, folders,
globs and numbers are read as one placeholder (the review's key, nearrecipe2.py).
Usage: nearrecipe.py REPO CASES.jsonl OUT.json"""
import json, re, sys, glob, os
repo, cases_path, out = sys.argv[1:4]
fileName = re.compile(r'(?<![\w./-])[\w-]+\.[A-Za-z0-9]{1,5}(?![\w/-])')
def key(cmd):
    k = fileName.sub('F', ' '.join(cmd.split()))
    k = re.sub(r"(?<![\w$-])~?[\w.-]*/[\w./*-]*", 'D', k)
    k = re.sub(r"'\*\.\w+'|\*\.\w+", 'G', k)
    k = re.sub(r'\b\d+\b', 'N', k); k = re.sub(r'\b[FGD]\b', 'X', k)
    return k
recipes = []
for f in sorted(glob.glob(os.path.join(repo, 'Sources/WindfallRecall/Recipes/*.json'))):
    recipes += [dict(r, file=os.path.basename(f)) for r in json.load(open(f))]
rk = {}
for r in recipes:
    rk.setdefault(key(r['command']), r)
rows = []
for line in open(cases_path):
    c = json.loads(line)
    for i, ref in enumerate(c['references']):
        k = key(ref)
        if k in rk:
            r = rk[k]
            rows.append({'id': c['id'], 'slices': c['slices'], 'request': c['request'], 'reference': ref,
                         'referenceIndex': i + 1, 'recipeFile': r['file'], 'recipeRequest': r['request'],
                         'recipeCommand': r['command']})
            break
doc = {
    'note': ("Finding 5 of the item 9b review, recorded before the freeze. These cases carry the computed "
             "tag unseen, yet a curated recipe answers them once one file name, folder, glob or number is "
             "swapped: a reference equals a recipe command when file names with an extension, folder "
             "operands, *.ext globs and numbers are each read as one placeholder. The pre-registration "
             "allows a case that changes only the target, so they stay in the file. The results report "
             "them as their own group, and the unseen slice with and without them."),
    'key': "file names with an extension -> F, operands with a slash -> D, *.ext globs -> G, numbers -> N; then F, G and D -> X",
    'count': len(rows),
    'cases': rows,
    'requestNearCopies': {
        'note': ("Also named by the review: requests whose word Jaccard with a curated recipe request is 0.57, "
                 "under the 0.6 of G8. Their references are not recipe commands, so they are not in the group; "
                 "they are listed so the results can say so."),
        'cases': [
            {'id': 'r2-git-016', 'recipeRequest': 'list tags with the newest version first', 'jaccard': 0.57},
            {'id': 'r4-network-002', 'recipeRequest': 'pretty print response.json', 'jaccard': 0.57},
        ],
    },
}
json.dump(doc, open(out, 'w'), indent=1, ensure_ascii=False)
open(out, 'a').write('\n')
print('near-recipe cases', len(rows))
for r in rows: print(' ', r['id'], '|', r['reference'], '||', r['recipeCommand'])
