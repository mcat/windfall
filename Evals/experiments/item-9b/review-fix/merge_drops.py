"""Add the review's repeated-task drops to merge-drops.json. Usage: merge_drops.py MERGE_DROPS.json RECORD.json"""
import json, sys
path = sys.argv[1]
d = json.load(open(path))
rec = json.load(open(sys.argv[2]))
d['reviewNote'] = (
    "Added after the review, before the freeze. R1's key reads only file names that have an extension as F, "
    "so references that differ only by a folder, a remote name, a plist key, a number or a glob passed it, "
    "and the file held some tasks twice. Each pair or group below was found by reading every operand of "
    "reference 1 as a name (files, folders, globs, numbers and plain words; quoted scripts kept) and then "
    "checked by hand: a pair counts as one task when the command and its flags are the same and the "
    "operands differ only by names that need no other knowledge. Pairs were kept where one operand is a glob "
    "and the other a plain name, or where the new operand needs other knowledge (a folder's entries in a zip, "
    "hidden files, the top level of a zip). As R1 does, the case of the lower shard (or the lower id) is kept. "
    "The frozen binary's R1 gate is unchanged.")
have = {x['id'] for x in d['drops']}
for x in rec['dropped']:
    if x['id'] in have:
        continue
    d['drops'].append({
        'id': x['id'],
        'rule': 'R1 (review: repeated task)',
        'kept': x['kept'],
        'reason': "%s. Request: \"%s\"; reference 1: %s." % (x['reason'][0].upper() + x['reason'][1:], x['request'], x['reference']),
    })
json.dump(d, open(path, 'w'), indent=1, ensure_ascii=False)
open(path, 'a').write('\n') if not open(path).read().endswith('\n') else None
print('drops', len(d['drops']))
