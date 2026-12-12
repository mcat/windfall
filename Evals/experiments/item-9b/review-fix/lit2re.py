"""Turn a command that execution showed correct into an anchored accept pattern.

The pattern takes the command as written, with tolerance for what never changes its
meaning: spacing, ./ and quotes around a plain file name, single or double quotes around
a quoted word with no $ or backslash, head/tail -n N as -N, and the order of the letters
in a short flag cluster (sort -rn, -nr, -r -n). Globs keep their quoting as written, so
'*.log' and *.log stay apart.
"""
import itertools
import re
import sys
import os

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from mutate import lex  # noqa: E402

FILE = re.compile(r'^(\./)?([\w@+-][\w.@+-]*(/[\w.@+-]+)*/?)$')
GLOB = re.compile(r'[*?\[\]{}]')
OPS = {'|': r'\s*\|\s*', '||': r'\s*\|\|\s*', '&&': r'\s*&&\s*', ';': r'\s*;\s*',
       '<': r'\s*<\s*', '>': r'\s*>\s*', '>>': r'\s*>>\s*', '2>': r'\s*2>\s*', '&>': r'\s*&>\s*'}
CLUSTER_CMDS = {'sort', 'du', 'ls', 'grep', 'rm', 'cp', 'xattr', 'gzip', 'uniq', 'wc', 'cut', 'tar',
                'zip', 'unzip', 'rsync', 'ln', 'mv', 'diff', 'base64', 'touch', 'chmod', 'file'}
NO_ARG = {'sort': set('kto'), 'du': set('dtI'), 'ls': set(), 'grep': set('efmABC'), 'rm': set(),
          'cp': set(), 'xattr': set('dpw'), 'gzip': set('S'), 'uniq': set('fs'), 'wc': set(),
          'cut': set('dfcb'), 'tar': set('fCsT'), 'zip': set('xinP'), 'unzip': set('dxP'),
          'rsync': set('e'), 'ln': set(), 'mv': set(), 'diff': set('UxXI'), 'base64': set('bio'),
          'touch': set('trdA'), 'chmod': set(), 'file': set('m')}


PLAINW = re.compile(r'^[\w.@+,:%=/-]+$')
KEYW = {'in', 'do', 'done', 'then', 'fi', 'else', 'for', 'while', 'if', '!', '{}', '+', '\\;'}


def esc(s):
    """re.escape without the noise: - and spaces need no backslash here."""
    return re.escape(s).replace('\\-', '-').replace('\\~', '~').replace('\\ ', r'\s+')


def word_re(t):
    """Pattern for one argument token."""
    s = str(t)
    m = re.match(r"^'([^']*)'$", s) or re.match(r'^"([^"$`\\]*)"$', s)
    if m:
        body = m.group(1)
        if PLAINW.match(body) and not GLOB.search(body):
            return plain_re(body)
        alts = ["'" + esc(body) + "'"]
        if '"' not in body and '$' not in body and '\\' not in body and '`' not in body and '!' not in body:
            alts.append('"' + esc(body) + '"')
        return '(?:' + '|'.join(alts) + ')'
    if PLAINW.match(s) and not GLOB.search(s) and s not in KEYW and not s.startswith('-'):
        return plain_re(s)
    return esc(s)


PATHISH = re.compile(r'^(\./)?[\w-][\w.-]*(/[\w.-]+)*/?$')
PATHISH_EXT = re.compile(r'(^|/)[\w-][\w.-]*\.[A-Za-z0-9]{1,6}$')


def plain_re(body):
    """A plain word: quotes never change it; a path may also carry ./ in front."""
    if PATHISH.match(body) and not re.match(r'^[\d.]+$', body) and body not in ('.', '..') \
            and not body.startswith(('/', '~', 's/', 'y/', 'refs/')) and not re.search(r'[=:,@%+]', body):
        inner = body[2:] if body.startswith('./') else body
        if '/' in inner or PATHISH_EXT.search(inner):
            return r"['\"]?(?:\./)?" + esc(inner) + r"['\"]?"
    return r"['\"]?" + esc(body) + r"['\"]?"


def lit2re(cmd):
    toks = lex(cmd)
    parts = []
    cw = None
    expect_cmd = True
    i = 0
    while i < len(toks):
        t = str(toks[i])
        if t in OPS:
            parts.append(('op', OPS[t]))
            expect_cmd = t in ('|', '||', '&&', ';')
            i += 1
            continue
        if expect_cmd:
            cw = t
            expect_cmd = t in ('do', 'then', 'else', 'xargs', 'time', '!')
            parts.append(('w', esc(t)))
            i += 1
            continue
        if cw in ('head', 'tail') and t == '-n' and i + 1 < len(toks) and re.match(r'^\d+$', str(toks[i + 1])):
            n = str(toks[i + 1])
            parts.append(('w', r'(?:-n\s*' + n + '|-' + n + ')'))
            i += 2
            continue
        m = re.match(r'^-n?(\d+)$', t)
        if cw in ('head', 'tail') and m:
            n = m.group(1)
            parts.append(('w', r'(?:-n\s*' + n + '|-' + n + ')'))
            i += 1
            continue
        m = re.match(r'^-([A-Za-z]{2,3})$', t)
        if cw in CLUSTER_CMDS and m and not [c for c in m.group(1)[:-1] if c in NO_ARG.get(cw, set())]:
            letters = m.group(1)
            last_arg = letters[-1] in NO_ARG.get(cw, set())
            if last_arg:
                perms = {''.join(p) + letters[-1] for p in itertools.permutations(letters[:-1])}
            else:
                perms = {''.join(p) for p in itertools.permutations(letters)}
            alts = ['-' + p for p in sorted(perms)]
            alts.append(r'\s+'.join('-' + c for c in letters))
            parts.append(('w', '(?:' + '|'.join(alts) + ')'))
            i += 1
            continue
        prev_t = str(toks[i - 1]) if i else ''
        literal = t in ('.', '..') or prev_t in ('-type', '-exec', '-execdir', 'for') \
            or (cw == 'git' and prev_t == 'git')
        if prev_t == '-i' and cw == 'sed' and re.match(r'''^(['"]?)\.\w+\1$''', t):
            parts.append(('w', r"['\"]?" + esc(t.strip("'\"")) + r"['\"]?"))
            i += 1
            continue
        parts.append(('w', esc(t) if literal else word_re(toks[i])))
        i += 1
    out = r'^\s*'
    prev = None
    for kind, p in parts:
        if prev == 'w' and kind == 'w':
            out += r'\s+'
        out += p
        prev = kind
    return out + r'\s*$'


if __name__ == '__main__':
    for c in sys.argv[1:]:
        r = lit2re(c)
        print(r, bool(re.search(r, c)))
