"""Second set of rewrites: common equivalent forms that change a tool or a step.
Usage: python3 -I mutate2.py CASES.jsonl OUT.json [EXCLUDE.json]"""
import json, re, sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from mutate import lex, join, commands, cmdword, rep, Tok

def variants2(ref):
    out = []
    def add(c):
        if c and c != ref:
            out.append(c)
    # sort -rn | head -n N  ->  sort -n | tail -n N  (and -rh/-hr, -r alone)
    m = re.search(r'sort\s+(-rn|-nr|-rh|-hr|-r)\s*\|\s*head\s+(-n\s*(\d+)|-(\d+))', ref)
    if m:
        f = {'-rn': '-n', '-nr': '-n', '-rh': '-h', '-hr': '-h', '-r': ''}[m.group(1)]
        n = m.group(3) or m.group(4)
        add(ref[:m.start()] + ('sort ' + f if f else 'sort') + ' | tail -n ' + n + ref[m.end():])
    m = re.search(r'sort\s+(-n|-h)\s*\|\s*tail\s+(-n\s*(\d+)|-(\d+))', ref)
    if m:
        n = m.group(3) or m.group(4)
        add(ref[:m.start()] + 'sort -r' + m.group(1)[1] + ' | head -n ' + n + ref[m.end():])
    # find ... -delete  ->  -exec rm {} +  and  | xargs rm
    if re.search(r'\bfind\b.*\s-delete\s*$', ref):
        add(re.sub(r'\s-delete\s*$', ' -exec rm {} +', ref))
        add(re.sub(r'\s-delete\s*$', ' -exec rm {} \\;', ref))
    m = re.search(r"-exec\s+rm\s+(-f\s+)?\{\}\s*(\+|\;)\s*$", ref)
    if m and 'find' in ref:
        add(ref[:m.start()] + '-delete')
    # cut -d ' ' -f N  <->  awk '{print $N}'
    m = re.search(r"cut\s+-d\s*(' '|\" \"|\\\\ )\s*-f\s*(\d+)", ref)
    if m:
        add(ref[:m.start()] + "awk '{print $" + m.group(2) + "}'" + ref[m.end():])
    m = re.search(r"awk\s+'\{\s*print\s+\$(\d+)\s*\}'", ref)
    if m:
        add(ref[:m.start()] + "cut -d ' ' -f " + m.group(1) + ref[m.end():])
    m = re.search(r"awk\s+-F\s*(','|,|\",\")\s+'\{\s*print\s+\$(\d+)\s*\}'", ref)
    if m:
        add(ref[:m.start()] + "cut -d , -f " + m.group(2) + ref[m.end():])
    m = re.search(r"cut\s+-d\s*(','|,|\",\")\s*-f\s*(\d+)", ref)
    if m:
        add(ref[:m.start()] + "awk -F, '{print $" + m.group(2) + "}'" + ref[m.end():])
    # tail -n +2  <->  sed 1d
    m = re.search(r"tail\s+-n\s*\+2", ref)
    if m:
        add(ref[:m.start()] + "sed 1d" + ref[m.end():])
        add(ref[:m.start()] + "sed '1d'" + ref[m.end():])
    m = re.search(r"sed\s+'?1d'?(?=\s|$)", ref)
    if m:
        add(ref[:m.start()] + "tail -n +2" + ref[m.end():])
    # sort | uniq  <->  sort -u
    m = re.search(r"sort\s*\|\s*uniq(?=\s*(\||$))", ref)
    if m:
        add(ref[:m.start()] + "sort -u" + ref[m.end():])
    m = re.search(r"sort\s+-u(?=\s*(\||$))", ref)
    if m:
        add(ref[:m.start()] + "sort | uniq" + ref[m.end():])
    # head -n 1 F  ->  sed -n 1p F ; sed -n Np -> head | tail
    m = re.search(r"head\s+(-n\s*1|-1)(?=\s|$)", ref)
    if m:
        add(ref[:m.start()] + "sed -n 1p" + ref[m.end():])
    # tar: dashless cluster
    m = re.search(r"\btar\s+-([a-zA-Z]+)\s", ref)
    if m:
        add(ref[:m.start()] + 'tar ' + m.group(1) + ' ' + ref[m.end():])
    # 2>/dev/null after the first find or du
    toks = lex(ref)
    for s, e in commands(list(toks)):
        w = cmdword(toks, s, e)
        if w < e and toks[w] in ('find', 'du') and '2>' not in toks[s:e]:
            add(join(toks[:e] + [Tok('2>/dev/null', ' ')] + toks[e:]))
            break
    # git: swap two adjacent long options
    if ref.startswith('git '):
        toks = lex(ref)
        for i in range(2, len(toks) - 1):
            a, b = str(toks[i]), str(toks[i + 1])
            if re.match(r'^(--[a-z-]+(=\S+)?|-\d+)$', a) and re.match(r'^(--[a-z-]+(=\S+)?|-\d+)$', b):
                t = toks[:]
                t[i], t[i + 1] = rep(toks[i], b), rep(toks[i + 1], a)
                add(join(t))
    # wc -l F -> wc -l < F handled by pass 1; cat F | wc -l too
    return out

cases = [json.loads(l) for l in open(sys.argv[1])]
excl = json.load(open(sys.argv[3])) if len(sys.argv) > 3 else {}
res, total = {}, 0
for c in cases:
    known = set(c.get('references') or []) | set(c.get('alsoCorrect') or []) | set(c.get('nearMiss') or []) | set(excl.get(c['id'], []))
    vs = []
    for ref in c.get('references') or []:
        for v in variants2(ref):
            if v not in known and v not in vs:
                vs.append(v)
    if vs:
        res[c['id']] = vs
        total += len(vs)
json.dump(res, open(sys.argv[2], 'w'), indent=1)
print('cases', len(res), 'variants', total)
