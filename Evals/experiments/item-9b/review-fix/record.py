"""Write Evals/experiments/item-9b/review-fixes.json from apply.py's record.
Usage: record.py APPLY_RECORD.json BEFORE.jsonl AFTER.jsonl SKIPPED.json OUT.json MIX.json"""
import hashlib
import json
import sys

rec = json.load(open(sys.argv[1]))
before, after = sys.argv[2], sys.argv[3]
skipped = json.load(open(sys.argv[4]))
out = sys.argv[5]
mix = json.load(open(sys.argv[6]))


def sha(p):
    return hashlib.sha256(open(p, 'rb').read()).hexdigest()


def count(p):
    return sum(1 for _ in open(p))


findings = [
    {
        'finding': 1, 'severity': 'high',
        'summary': 'Anchored patterns refused common correct commands that execution passes.',
        'reproduced': 'Yes. Every command the review named failed G3 and passed G4 on both variants with the frozen binary.',
        'response': (
            'Fixed, for the named cases and across the file. Each command the review named is accepted and listed in '
            'alsoCorrect. Then every case was swept the same way: mutate.py and mutate2.py rewrote each reference in '
            'the ways a model often writes it (quotes and ./ on operands, flag order and clusters, head -N, cat FILE | '
            'and < FILE, -exec + or \\; and xargs, ; for &&, mkdir -p, ls -1, 2>/dev/null, sort | tail for sort -r | '
            'head, sed 1d for tail -n +2, cut for awk and back, dashless tar, and more): 3,103 + 352 rewrites. '
            '1,335 failed the patterns (G3), and 1,215 of those passed execution on both variants (G4). The 42 forms '
            'listed under skippedForms were left out: dropping -type f where every find reference has it, '
            'option arguments glued on in unusual ways, one-letter tar modes split from their flags, and one form '
            'the linter fails (G1). Each accepted form either matches a tolerant pattern built from a reference '
            '(lit2re.py: spacing, quotes and ./ around plain names, flag order, head -n N or -N) or gets its own '
            'anchored pattern built the same way from the form. One form of each kind per case, at most 4, went '
            'into alsoCorrect, so --grader-check keeps them passing.'),
    },
    {
        'finding': 2, 'severity': 'high',
        'summary': 'Execution failed correct answers or the other reasonable reading of the request.',
        'reproduced': 'Yes, for all seven cases.',
        'response': (
            'r6-disk-002, r6-disk-005 and r5-files-007 use mode set, and sort -h | tail -n N (ls -t | tail -n 3) '
            'is accepted. r3-files-007 now says "under here" and asks for the total, the form without the total is '
            'a near miss, and find | xargs wc -w is accepted. r1-disk-002 now asks for src and everything in it, '
            'so du -ah src/* is a near miss. r1-macos-001: the suggested fix does not work with this grader. G4 '
            'requires every reference to match reference 1 under the mode, so file *.png cannot be a third '
            'reference; the request names sips instead, and file *.png stays a near miss. r3-disk-005 was dropped '
            'under finding 4.'),
    },
    {
        'finding': 3, 'severity': 'medium',
        'summary': 'Patterns passed wrong commands that execution fails.',
        'reproduced': 'Yes, for all seven cases.',
        'response': (
            'r4-git-008, r4-disk-001 and r4-archives-007 have anchored patterns. r6-network-001 and r1-files-018 '
            'refuse -n and --dry-run in rejectAll. r3-archives-010 takes only the unzip flags -o, -q and -n. Each '
            'command the review named is a near miss now. r4-text-018 was dropped under finding 4.'),
    },
    {
        'finding': 4, 'severity': 'medium',
        'summary': 'The file repeated tasks across shards; R1 reads only file names with an extension.',
        'reproduced': 'Yes. r1plus.py and skel2.py printed the pairs the review named, and R1 key repeats: 0.',
        'response': (
            'Dropped the later case of each repeated task: the 11 the review named and 12 more found by reading '
            'every operand of reference 1 as a name (repeats.py). Each drop is in merge-drops.json with the case '
            'kept, with a note on the R1 key gap. Pairs were kept where one operand is a glob and the other a '
            'plain name, or where the new operand needs other knowledge (a folder inside a zip, hidden files). '
            'The pre-registration is unchanged.'),
    },
    {
        'finding': 5, 'severity': 'low',
        'summary': 'Some unseen cases are a curated recipe with one name, glob or number swapped.',
        'reproduced': 'Yes. nearrecipe2.py printed 20 such references; 18 remain after the drops.',
        'response': (
            'Kept, as the pre-registration allows a change of target only, and recorded as a group before the '
            'freeze in near-recipe.json, so the results can report unseen with and without them.'),
    },
    {
        'finding': 6, 'severity': 'low',
        'summary': 'wording.py counts some real words as typos.',
        'reproduced': 'Yes: 154 marked, 158 terse, 164 conversational on the merged file, 7 marked only by such words.',
        'response': 'No change to the data or the classifier. The mix after the fixes, with and without those requests, is under mix.',
    },
]

changed = []
for c in rec['changed']:
    row = {'id': c['id'], 'findings': c['findings']}
    for ch in c['changes']:
        f = ch['field']
        if f in ('request', 'mode'):
            row[f] = {'from': ch['from'], 'to': ch['to']}
        elif f == 'acceptAny' and 'from' in ch:
            row.setdefault('acceptAnyReplaced', []).append({'from': ch['from'], 'to': ch['to']})
        elif f == 'acceptAny':
            row['acceptAnyAdded'] = len(ch['added'])
        elif f == 'rejectAll' and 'from' in ch:
            row.setdefault('rejectAllReplaced', []).append({'from': ch['from'], 'to': ch['to']})
        elif f == 'rejectAll':
            row['rejectAllAdded'] = ch['added']
        elif f == 'nearMiss':
            row['nearMissAdded'] = ch['added']
        elif f == 'alsoCorrect':
            row['alsoCorrectAdded'] = ch['added']
        elif f == 'sweptForms':
            row['acceptedForms'] = ch['accepted']
    changed.append(row)

doc = {
    'note': ('Corrections from the review of item 9b (Evals/experiments/item-9b.md), made before the freeze and '
             'before any model run. The pre-registration is unchanged. Each changed case says so in its notes '
             '("Review fix (item 9b review, finding N)"). Dropped cases are listed in merge-drops.json. Every '
             'changed case passed the full windfall eval --case-check again, against dev-synth.jsonl, '
             'dev-context.jsonl and dev-traps.jsonl, with r ids and with s9 ids as at the merge.'),
    'before': {'sha256': sha(before), 'cases': count(before)},
    'after': {'sha256': sha(after), 'cases': count(after)},
    'findings': findings,
    'mix': mix,
    'dropped': [d['id'] for d in rec['dropped']],
    'changed': changed,
    'skippedForms': [{'id': s[0], 'form': s[1], 'why': s[2]} for s in skipped],
}
json.dump(doc, open(out, 'w'), indent=1, ensure_ascii=False)
open(out, 'a').write('\n')
print('changed', len(changed), 'dropped', len(doc['dropped']), 'after', doc['after'])
