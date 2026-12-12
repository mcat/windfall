"""Group cases whose reference 1 is the same once operands are abstracted.
Operands that are files, folders, globs, numbers or plain words read as A; quoted scripts
(sed, awk, jq programs, formats) stay as they are. Prints each group of two or more cases;
which of them repeat a task was then decided by hand (spec.DROPS). Usage: repeats.py CASES.jsonl"""
import json, re, sys, collections
sys.path.insert(0, __import__("os").path.dirname(__import__("os").path.abspath(__file__)))
from mutate import lex, commands, cmdword
cases = [json.loads(l) for l in open(sys.argv[1])]
OPS = {'|', '||', '&&', ';', '<', '>', '>>', '2>', '&>', '(', ')'}
def key(cmd):
    toks = lex(cmd)
    out = []
    for s, e in commands(list(toks)):
        w = cmdword(toks, s, e)
        out.append(' '.join(str(t) for t in toks[s:w + 1]))
        for i in range(w + 1, e):
            t = str(toks[i])
            if t.startswith('-') and not re.match(r'^-\d+$', t):
                out.append(t)
            elif re.match(r'''^(['"]?)[\w.*/?~@{}\[\]-]+\1$''', t):
                out.append('A')
            else:
                out.append(t)
        out.append('|')
    return ' '.join(out)
g = collections.defaultdict(list)
for c in cases:
    g[key(c['references'][0])].append(c)
for k, cs in sorted(g.items()):
    if len(cs) > 1:
        print(k)
        for c in cs:
            print('   ', c['id'], '|', c['request'], '|', c['references'][0])
