"""Generate common rewrites of each case's references, to probe pattern strictness.

Usage: python3 -I mutate.py CASES.jsonl OUT.json
Writes {case id: [variant commands]}; each variant is one small rewrite a model
is likely to make (quoting, ./, flag clusters, head -N, cat F | cmd, -exec +, ...).
Execution later decides which variants are correct; this only proposes them.
"""
import json
import re
import sys

OPS = {'|', '||', '&&', ';', '<', '>', '>>', '2>', '2>&1', '&>'}


PRE = {}


def lex(cmd):
    """Split a command into raw tokens, keeping quotes; operators are their own tokens.
    PRE[cmd] holds the whitespace before each token, so join() can keep the spacing."""
    toks, cur, i, n = [], '', 0, len(cmd)
    pres, gap = [], ''

    def push(t):
        nonlocal gap
        toks.append(t)
        pres.append(gap)
        gap = ''
    while i < n:
        ch = cmd[i]
        if ch in "'\"":
            j = i + 1
            while j < n and cmd[j] != ch:
                if ch == '"' and cmd[j] == '\\':
                    j += 1
                j += 1
            cur += cmd[i:j + 1]
            i = j + 1
            continue
        if ch == '\\' and i + 1 < n:
            cur += cmd[i:i + 2]
            i += 2
            continue
        if ch.isspace():
            if cur:
                push(cur)
                cur = ''
            gap += ch
            i += 1
            continue
        if ch in '|;&<>':
            two = cmd[i:i + 2]
            if cur and ch in '<>' and cur == '2':
                cur = ''
                push('2>')
                i += 1
                continue
            if cur and not (ch == '&' and cur.endswith('>')):
                push(cur)
                cur = ''
            if two in ('||', '&&', '>>', '&>'):
                push(two)
                i += 2
            else:
                push(ch)
                i += 1
            continue
        if ch in '$' and cmd[i:i + 2] == '$(':
            depth, j = 0, i
            while j < n:
                if cmd[j] == '(':
                    depth += 1
                elif cmd[j] == ')':
                    depth -= 1
                    if depth == 0:
                        break
                j += 1
            cur += cmd[i:j + 1]
            i = j + 1
            continue
        cur += ch
        i += 1
    if cur:
        push(cur)
    return [Tok(t, p) for t, p in zip(toks, pres)]


class Tok(str):
    """A token that remembers the whitespace before it; a plain str gets one space."""
    def __new__(cls, text, pre=' '):
        o = str.__new__(cls, text)
        o.pre = pre
        return o


def join(toks):
    out = ''
    for k, t in enumerate(toks):
        pre = getattr(t, 'pre', ' ')
        if k == 0:
            pre = ''
        out += pre + str(t)
    return out


def commands(toks):
    """Yield (start, end) index ranges of simple commands (between operators)."""
    start = 0
    for i, t in enumerate(toks + ['|']):
        if t in ('|', '||', '&&', ';'):
            if i > start:
                yield start, i
            start = i + 1


SHORT_ARGS = {
    'grep': set('efmABC'), 'sort': set('kto'), 'head': set('nc'), 'tail': set('nc'),
    'cut': set('dfcb'), 'du': set('dtI'), 'sed': set('eif'), 'tar': set('fCsT'),
    'xargs': set('nILPJE'), 'stat': set('ft'), 'base64': set('bio'), 'shasum': set('a'),
    'uniq': set('fs'), 'ls': set('D'), 'unzip': set('dxP'), 'zip': set('xinP'),
    'xattr': set('dpw'), 'ln': set(), 'cp': set(), 'mv': set(), 'rm': set(), 'mkdir': set('m'),
    'gzip': set('S'), 'gunzip': set('S'), 'bzip2': set(), 'xz': set('T'), 'rsync': set('e'),
    'wc': set(), 'touch': set('trdA'), 'chmod': set(), 'diff': set('UxXI'), 'comm': set(),
    'file': set('m'), 'md5': set('s'), 'split': set('lbna'), 'tr': set(), 'ditto': set(),
    'zipinfo': set(), 'find': None, 'nl': set('bsvwi'), 'column': set('tsc'), 'paste': set('d'),
    'join': set('t12o'), 'fold': set('w'), 'expand': set('t'), 'cmp': set('in'),
    'mdls': set('n'), 'sips': None, 'git': None,
}
FILTERS = {'grep', 'sort', 'wc', 'head', 'tail', 'cut', 'awk', 'sed', 'uniq', 'jq', 'column',
           'nl', 'rev', 'fold', 'base64', 'shasum', 'md5', 'xxd', 'od', 'tr', 'strings', 'expand',
           'perl', 'plutil'}
FILE_TOKEN = re.compile(r"""^(\./)?[\w.@-]+(/[\w.@-]+)*\.[A-Za-z0-9]{1,6}$""")
PLAIN = re.compile(r'^[A-Za-z0-9_.,:@%+=/-]+$')
PLAIN_NOSLASH = re.compile(r'^[A-Za-z0-9_.,:@%+=-]+$')


def cmdword(toks, s, e):
    i = s
    while i < e and (re.match(r'^[A-Z_][A-Z0-9_]*=', toks[i]) or toks[i] in ('do', 'then', 'else', '{', '!', 'time')):
        i += 1
    return i


def rep(tok, text):
    return Tok(text, getattr(tok, 'pre', ' '))


def quote_ok(t, prev):
    """A bare operand a model might quote: a file or folder path, not a number, flag or keyword."""
    if t.startswith('-') or t in ('.', '..', '{}', '+') or re.match(r'^[+-]?\d+[kMGcw]?$', t):
        return False
    if prev in ('-type', '-maxdepth', '-mindepth', '-size', '-mtime', '-mmin', '-n', '-d', '-k', '-t', '-c', '-f', '-a'):
        return False
    return bool(PLAIN.match(t)) and ('.' in t or '/' in t)


KEYWORDS = {'for', 'while', 'until', 'if', 'case', 'done', 'fi', 'esac', '}', 'in', 'select', 'function'}


def variants(ref):
    toks = lex(ref)
    out = []

    def add(t):
        c = join(t) if isinstance(t, list) else t
        if c and c != ref:
            out.append(c)

    ranges = list(commands(toks))
    for s, e in ranges:
        w = cmdword(toks, s, e)
        if w >= e or toks[w] in KEYWORDS:
            continue
        cw = toks[w]
        args = list(range(w + 1, e))
        script_cmd = cw in ('awk', 'sed', 'perl', 'jq', 'printf', 'echo', 'print', 'xargs')
        # 1. quote bare path operands (single, double, first only); quote grep's bare pattern
        if cw != 'git' and not script_cmd:
            paths = [i for i in args if quote_ok(toks[i], toks[i - 1]) and toks[i - 1] not in ('<', '>', '>>')]
            if paths:
                for q in ("'", '"'):
                    t = toks[:]
                    for i in paths:
                        t[i] = rep(toks[i], q + toks[i] + q)
                    add(t)
                if len(paths) > 1:
                    t = toks[:]
                    t[paths[-1]] = rep(toks[paths[-1]], "'" + toks[paths[-1]] + "'")
                    add(t)
        if cw == 'grep':
            ops = [i for i in args if not toks[i].startswith('-')]
            if ops and PLAIN_NOSLASH.match(toks[ops[0]]) and toks[ops[0] - 1] not in ('-e', '-f', '-m', '-A', '-B', '-C'):
                t = toks[:]
                t[ops[0]] = rep(toks[ops[0]], "'" + toks[ops[0]] + "'")
                add(t)
        if cw == 'git':
            gp = [i for i in args[1:] if quote_ok(toks[i], toks[i - 1])]
            if gp:
                t = toks[:]
                for i in gp:
                    t[i] = rep(toks[i], "'" + toks[i] + "'")
                add(t)
        # 2. strip quotes from quoted plain words; swap single and double quotes
        t1, t2 = toks[:], toks[:]
        ch1 = ch2 = False
        for i in args:
            tk = toks[i]
            m = re.match(r"^(-[A-Za-z-]*=?)?'([^']*)'$", tk)
            if m:
                body, pre = m.group(2), m.group(1) or ''
                if body and PLAIN.match(body) and '*' not in body:
                    t1[i] = rep(tk, pre + body)
                    ch1 = True
                if not re.search(r'[$`\\"!]', body):
                    t2[i] = rep(tk, pre + '"' + body + '"')
                    ch2 = True
            m = re.match(r'^(-[A-Za-z-]*=?)?"([^"]*)"$', tk)
            if m:
                body, pre = m.group(2), m.group(1) or ''
                if body and PLAIN.match(body):
                    t1[i] = rep(tk, pre + body)
                    ch1 = True
                if "'" not in body and '$' not in body:
                    t2[i] = rep(tk, pre + "'" + body + "'")
                    ch2 = True
        if ch1:
            add(t1)
        if ch2:
            add(t2)
        # 3. ./ on bare relative file operands, and dropping ./
        if cw != 'git':
            t = toks[:]
            ch = False
            for i in args:
                tk = toks[i]
                if FILE_TOKEN.match(tk) and not tk.startswith('./') and \
                        toks[i - 1] not in ('-name', '-iname', '-path', '-o', '-x', '-n', '-k', '-t', '-d', '-f', '-s', '-a'):
                    t[i] = rep(tk, './' + tk)
                    ch = True
            if ch:
                add(t)
            t = toks[:]
            ch = False
            for i in args:
                if toks[i].startswith('./') and len(toks[i]) > 2 and toks[i - 1] not in ('-path', '-name'):
                    t[i] = rep(toks[i], toks[i][2:])
                    ch = True
            if ch:
                add(t)
        # 4-6. flag clusters: split, reverse, merge; attach and detach option arguments
        argset = SHORT_ARGS.get(cw) if cw in SHORT_ARGS else None
        if argset is not None:
            for i in args:
                tk = toks[i]
                m = re.match(r'^-([A-Za-z]{2,6})$', tk)
                if m:
                    letters = m.group(1)
                    if [c for c in letters[:-1] if c in argset]:
                        continue
                    t = toks[:i] + [rep(tk, '-' + letters[0])] + ['-' + c for c in letters[1:]] + toks[i + 1:]
                    add(t)
                    head, last = letters[:-1], letters[-1]
                    rev = head[::-1] + last if last in argset else letters[::-1]
                    if rev != letters:
                        t = toks[:]
                        t[i] = rep(tk, '-' + rev)
                        add(t)
            for i in args[:-1]:
                a, b2 = toks[i], toks[i + 1]
                if re.match(r'^-[A-Za-z]$', a) and re.match(r'^-[A-Za-z]+$', b2) and a[1] not in argset:
                    add(toks[:i] + [rep(a, '-' + a[1] + b2[1:])] + toks[i + 2:])
            for i in args:
                tk = toks[i]
                m = re.match(r'^-([A-Za-z])$', tk)
                if m and m.group(1) in argset and i + 1 < e and not toks[i + 1].startswith('-') and len(toks[i + 1]) < 12:
                    add(toks[:i] + [rep(tk, tk + toks[i + 1])] + toks[i + 2:])
                m = re.match(r'^-([A-Za-z])(\S+)$', tk)
                if m and m.group(1) in argset and not re.match(r'^[A-Za-z]+$', m.group(2)):
                    add(toks[:i] + [rep(tk, '-' + m.group(1)), m.group(2)] + toks[i + 1:])
        # head and tail counts; git log counts
        if cw in ('head', 'tail') or (cw == 'git' and w + 1 < e and toks[w + 1] in ('log', 'shortlog')):
            for i in args:
                if toks[i] == '-n' and i + 1 < e and re.match(r'^\d+$', toks[i + 1]):
                    add(toks[:i] + [rep(toks[i], '-' + toks[i + 1])] + toks[i + 2:])
                m = re.match(r'^-(\d+)$', toks[i])
                if m:
                    add(toks[:i] + [rep(toks[i], '-n'), m.group(1)] + toks[i + 1:])
                m = re.match(r'^-n(\d+)$', toks[i])
                if m:
                    add(toks[:i] + [rep(toks[i], '-' + m.group(1))] + toks[i + 1:])
        # stdin forms: cmd ... FILE  ->  cat FILE | cmd ...  and  cmd ... < FILE
        is_first = s == 0 or toks[s - 1] in ('&&', ';', '||')
        if cw in FILTERS and is_first and e - 1 > w and not (cw == 'sed' and any(x.startswith('-i') for x in toks[w:e])):
            last = toks[e - 1]
            bare = last.strip("'\"")
            if FILE_TOKEN.match(bare) and toks[e - 2] not in ('<', '>', '>>', '-o', '-f', '-i'):
                ops = [i for i in range(w + 1, e - 1) if not toks[i].startswith('-')]
                need = 1 if cw in ('grep', 'awk', 'sed', 'jq', 'perl', 'tr') else 0
                if len(ops) >= need:
                    add(toks[:s] + [rep(toks[s], 'cat'), last, '|', Tok(toks[s], ' ')] + toks[s + 1:e - 1] + toks[e:])
                    add(toks[:e - 1] + ['<', last] + toks[e:])
        # find: -exec \; and +, | xargs, -type f on and off, trailing slash on the start folder
        if cw == 'find':
            for i in args:
                if toks[i] in ('\\;', "';'", '";"') and toks[i - 1] == '{}':
                    add(toks[:i] + [rep(toks[i], '+')] + toks[i + 1:])
                if toks[i] == '+' and toks[i - 1] == '{}':
                    add(toks[:i] + [rep(toks[i], '\\;')] + toks[i + 1:])
            if e - 1 > w and toks[e - 1] in ('+', '\\;') and toks[e - 2] == '{}':
                js = [i for i in range(w, e) if toks[i] in ('-exec', '-execdir')]
                if js and toks[js[-1]] == '-exec':
                    j = js[-1]
                    inner = toks[j + 1:e - 2]
                    if inner and '{}' not in inner:
                        add(toks[:j] + ['|', 'xargs'] + inner + toks[e:])
            if '-type' not in toks[w:e] and w + 1 < e:
                pos = w + 2 if not toks[w + 1].startswith('-') else w + 1
                add(toks[:pos] + ['-type', 'f'] + toks[pos:])
            for i in args:
                if toks[i] == '-type' and i + 1 < e and toks[i + 1] == 'f':
                    add(toks[:i] + toks[i + 2:])
            if w + 1 < e and re.match(r'^[A-Za-z][\w-]*$', toks[w + 1]):
                add(toks[:w + 1] + [rep(toks[w + 1], toks[w + 1] + '/')] + toks[w + 2:])
        if cw in ('du', 'ls') and e - 1 > w and re.match(r'^[A-Za-z][\w-]*$', toks[e - 1]):
            add(toks[:e - 1] + [rep(toks[e - 1], toks[e - 1] + '/')] + toks[e:])
        # grep -c P F  <->  grep P F | wc -l
        if cw == 'grep':
            for i in args:
                m = re.match(r'^-([A-Za-z]*)c([A-Za-z]*)$', toks[i])
                if m:
                    rest = m.group(1) + m.group(2)
                    mid = toks[:i] + ([rep(toks[i], '-' + rest)] if rest else []) + toks[i + 1:e]
                    add(mid + ['|', 'wc', '-l'] + toks[e:])
            if [str(x) for x in toks[e:e + 3]] == ['|', 'wc', '-l'] and e + 3 == len(toks):
                add(toks[:w + 1] + ['-c'] + toks[w + 1:e])
        if cw == 'ls':
            if '-1' in toks[w:e]:
                add([x for k, x in enumerate(toks) if not (w < k < e and x == '-1')])
            else:
                add(toks[:w + 1] + ['-1'] + toks[w + 1:])
        if cw == 'rm':
            for i in args:
                if toks[i] == '-r':
                    add(toks[:i] + [rep(toks[i], '-rf')] + toks[i + 1:])
        if cw == 'cp':
            for i in args:
                if toks[i] in ('-r', '-R'):
                    add(toks[:i] + [rep(toks[i], '-R' if toks[i] == '-r' else '-r')] + toks[i + 1:])
        if cw == 'mkdir' and '-p' not in toks[w:e]:
            add(toks[:w + 1] + ['-p'] + toks[w + 1:])
        for i in args:
            m = re.match(r'^(--[a-z][\w-]*)=(.+)$', toks[i])
            if m:
                add(toks[:i] + [rep(toks[i], m.group(1)), m.group(2)] + toks[i + 1:])
        for i in args:
            if toks[i].startswith('~/'):
                add(toks[:i] + [rep(toks[i], '"$HOME' + toks[i][1:] + '"')] + toks[i + 1:])
                break
    if '&&' in toks:
        add([rep(t, ';') if t == '&&' else t for t in toks])
        add([Tok(';', '') if t == '&&' else t for t in toks])
    if ' | ' in ref:
        add(ref.replace(' | ', '|'))
    if re.search(r"awk\s+(-F\s*\S+\s+)?'\{[^ ]", ref):
        add(re.sub(r"'\{([^}]*)\}'", lambda m: "'{ " + m.group(1).strip() + " }'", ref))
    return out


def main():
    cases = [json.loads(line) for line in open(sys.argv[1])]
    result = {}
    total = 0
    for c in cases:
        known = set(c.get('references') or []) | set(c.get('alsoCorrect') or []) | set(c.get('nearMiss') or [])
        seen, vs = set(), []
        for ref in c.get('references') or [c['reference']]:
            for v in variants(ref):
                if v not in known and v not in seen:
                    seen.add(v)
                    vs.append(v)
        result[c['id']] = vs
        total += len(vs)
    json.dump(result, open(sys.argv[2], 'w'), indent=1)
    print('cases', len(cases), 'variants', total)


if __name__ == '__main__':
    main()
