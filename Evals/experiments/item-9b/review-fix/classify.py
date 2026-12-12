import re
def sp(s): return re.sub(r'\s*([|;<>&])\s*', r'\1', re.sub(r'\s+', ' ', s.strip()))
def nq(s): return s.replace("'", '').replace('"', '')
def nd(s): return re.sub(r'(?<![\w.])\./', '', s)
def nhead(s): return re.sub(r'\b(head|tail)\s+(?:-n\s*)?-?(\d+)', r'\1 -n \2', s)
def nflags(s):
    def f(m):
        return '-' + ''.join(sorted(m.group(1)))
    s = re.sub(r'(?<=\s)-([A-Za-z]{2,4})(?=\s|$)', f, s)
    s = re.sub(r'(?<=\s)-([A-Za-z])\s+-([A-Za-z])(?=\s|$)', lambda m: '-' + ''.join(sorted(m.group(1) + m.group(2))), s)
    return s
def classify(v, refs):
    for r in refs:
        if sp(v) == sp(r): return 'spacing'
        if nq(v) == nq(r): return 'quotes'
        if nd(v) == nd(r): return 'dotslash'
        if nq(nd(v)) == nq(nd(r)): return 'quotes'
        if nhead(v) == nhead(r) or nhead(nflags(v)) == nhead(nflags(r)): return 'counts'
        if nflags(v) == nflags(r): return 'flags'
    for r in refs:
        if '2>/dev/null' in v and '2>/dev/null' not in r: return 'stderr'
        if re.search(r'sort\s+-[nh]\s*\|\s*tail|--sort=-\w+.*\|\s*tail', v) and not re.search(r'\|\s*tail', r): return 'sort-tail'
        if re.search(r'sed\s+-n\s+1p|sed\s+.?1d', v) and not re.search(r'sed\s+-n\s+1p|sed\s+.?1d', r): return 'tool'
        if re.match(r'\s*cat\s', v) and not re.match(r'\s*cat\s', r): return 'cat-pipe'
        if ' < ' in v and '<' not in r: return 'redirect-in'
        if ('-type f' in v) != ('-type f' in r) and v.replace(' -type f', '') == r.replace(' -type f', ''): return 'type-f'
        if 'xargs' in v and 'xargs' not in r: return 'xargs'
        if ('{} +' in v) != ('{} +' in r): return 'exec-end'
        if v.replace('&&', ';') == r.replace('&&', ';') or sp(v.replace('&&', ';')) == sp(r.replace('&&', ';')): return 'and-semicolon'
        if '$HOME' in v and '$HOME' not in r: return 'home-var'
        if ('ls -1' in v) != ('ls -1' in r) or re.sub(r' -1\b', '', v) == re.sub(r' -1\b', '', r): return 'ls-1'
        if '--' in v and re.sub(r'(--[\w-]+)[ =]', r'\1=', v) == re.sub(r'(--[\w-]+)[ =]', r'\1=', r): return 'long-opt'
        if v.rstrip('/') != v or re.sub(r'(\w)/(\s)', r'\1\2', v) == r: return 'trailing-slash'
        if '-rf' in v and '-rf' not in r: return 'rm-rf'
        if 'mkdir -p' in v and 'mkdir -p' not in r: return 'mkdir-p'
        if re.sub(r'cp -[rR]', 'cp -R', v) == re.sub(r'cp -[rR]', 'cp -R', r): return 'cp-r'
        if "'{ " in v: return 'awk-space'
    return 'other'
