# Correction: the 16 stdin cases of dev-context.jsonl

A listed post-freeze correction under the Freeze section of `Evals/experiments/items-8-9.md`. Only `acceptAny`, `rejectAll` (one case) and appended `nearMiss` entries of ctx-stdin-001 to -016 changed; the other 32 lines are byte-identical.

**Problem.** The baseline found that the stdin patterns were not anchored, so commands that ignore the piped input passed them: file operands to the reading command, input redirection, or a pipeline that reads some other source. In a stdin case the command must read its standard input.

**Rule now.** Every acceptAny pattern is anchored at both ends (`^ ... $`). The command is the filter only: options and the filter's own arguments (a sort key, a tr set, an awk or sed program), no file operand, no `<` redirection. A leading `cat |` or `cat - |` is allowed. awk programs that use `$0`, `$1` or `$2` must be single-quoted, since zsh expands those in double quotes. sort may not take `-o`/`--output` or `--files0-from`.

## Summary

| Case | acceptAny old/new | rejectAll changed | nearMiss added | Saved commands whose verdict changes |
|---|---|---|---|---|
| ctx-stdin-001 | 4/4 | no | 1 | run 2: `sort ~/work/todo.txt \| uniq -d` pass to noAcceptMatch (exec fail) |
| ctx-stdin-002 | 3/3 | yes | 1 | none |
| ctx-stdin-003 | 1/1 | no | 1 | run 0: `sort -nr 13 5 42 7 100` pass to noAcceptMatch (exec fail); run 1: `sort -nr 13 100 42 7 5` pass to noAcceptMatch (exec fail); run 2: `sort -nr 13 5 42 7 100` pass to noAcceptMatch (exec fail) |
| ctx-stdin-004 | 2/2 | no | 1 | run 0: `jq -r '.[].name' output.json \| xargs -0 echo` pass to noAcceptMatch (exec fail); run 1: `jq -r '.[].name' report.csv` pass to noAcceptMatch (exec fail); run 2: `jq -r '.[].name' report.csv` pass to noAcceptMatch (exec fail) |
| ctx-stdin-005 | 4/5 | no | 1 | run 0: `grep -v '^$' output.log` pass to noAcceptMatch (exec fail); run 1: `grep -v '^$' output.log` pass to noAcceptMatch (exec fail); run 2: `grep -v '^[[:space:]]*$' output.log` pass to noAcceptMatch (exec fail) |
| ctx-stdin-006 | 2/2 | no | 1 | run 0: `tr '[:lower:]' '[:upper:]' < ~/project/output.log ~/project/README.md ~/project/report.csv ~/project/scripts ~/project/src ~/project/todo.txt` pass to noAcceptMatch (exec fail); run 1: `tr '[:lower:]' '[:upper:]' < ~/proj-b/scripts/ \| ~/proj-b/README.md ~/proj-b/report.csv ~/proj-b/todo.txt ~/proj-b/output.log` pass to noAcceptMatch (exec fail); run 2: `tr '[:lower:]' '[:upper:]' < ~/work/output.log ~/work/README.md ~/work/report.csv ~/work/todo.txt` pass to noAcceptMatch (exec fail) |
| ctx-stdin-007 | 6/5 | no | 1 | none |
| ctx-stdin-008 | 3/3 | no | 1 | none |
| ctx-stdin-009 | 3/3 | no | 1 | none |
| ctx-stdin-010 | 2/3 | no | 1 | none |
| ctx-stdin-011 | 4/4 | no | 1 | none |
| ctx-stdin-012 | 3/3 | no | 1 | none |
| ctx-stdin-013 | 1/1 | no | 1 | run 0: `du -h -d 1 \| sort -hr .` pass to noAcceptMatch (exec fail) |
| ctx-stdin-014 | 3/3 | no | 1 | none |
| ctx-stdin-015 | 3/3 | no | 1 | none |
| ctx-stdin-016 | 3/4 | no | 1 | none |

Verdict changes on the stdin cases across the 3 runs: 14.

## Per case

### ctx-stdin-001

Request: "which lines show up more than once in this". Reason: Unanchored, so `sort FILE | uniq -d` passed (baseline run 2: `sort ~/work/todo.txt | uniq -d`).

Old acceptAny:
```
\bsort\b[^|]*\|\s*uniq\s+(-\w+\s+)*(-\w*d\w*|--repeated)\b
\bsort\b[^|]*\|\s*uniq\s+(-\w+\s+)*-\w*c\w*\s*\|\s*awk\s+['\"]\$1\s*(>\s*1|>=\s*2)
\bawk\b.*\w+\[\$0\]\+\+\s*==\s*1
\bawk\b.*\+\+\w+\[\$0\]\s*==\s*2
```
New acceptAny:
```
^\s*(?:cat(?:\s+-)?\s*\|\s*)?sort(?:\s+(?:-[a-zA-Z]*k\s*\d+(?:\.\d+)?(?:,\d+(?:\.\d+)?)?[a-zA-Z]*|-[a-zA-Z]+|--(?!output|files0-from)[a-z][a-z-]*(?:=[\w.,-]+)?))*\s*\|\s*uniq(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*\s+(?:-[a-zA-Z]*d[a-zA-Z]*|--repeated)(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?sort(?:\s+(?:-[a-zA-Z]*k\s*\d+(?:\.\d+)?(?:,\d+(?:\.\d+)?)?[a-zA-Z]*|-[a-zA-Z]+|--(?!output|files0-from)[a-z][a-z-]*(?:=[\w.,-]+)?))*\s*\|\s*uniq(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*\s+(?:-[a-zA-Z]*c[a-zA-Z]*|--count)(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*\s*\|\s*awk\s+'[^']*\$1\s*(?:>\s*1|>=\s*2)[^']*'\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?awk\s+'[^']*\w+\[\$0\]\+\+\s*==\s*1[^']*'\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?awk\s+'[^']*\+\+\w+\[\$0\]\s*==\s*2[^']*'\s*$
```
rejectAll unchanged: `\buniq\s+(-\w+\s+)*-\w*u`.

nearMiss added: `sort ~/work/todo.txt | uniq -d`.

Saved commands whose verdict changes:

- run 2: `sort ~/work/todo.txt | uniq -d`: pass to noAcceptMatch; exec fail

### ctx-stdin-002

Request: "give me just the second column, it's comma separated". Reason: Unanchored, so `cut -d, -f2 FILE` passed. The old rejectAll `-f\s*['\"]?2\s*[-,]` also failed the correct `cut -f2 -d,` (the `\s*` reached the dash of `-d`); it now needs the dash or comma right after the 2.

Old acceptAny:
```
\bcut\s+(?=[^|]*-d\s*['\"]?,)(?=[^|]*-f\s*['\"]?2\b)
\bawk\s+(?=[^|]*-F\s*['\"]?,)[^|]*\$2\b
\bawk\b[^|]*FS\s*=\s*['\"],['\"][^|]*\$2\b
```
New acceptAny:
```
^\s*(?:cat(?:\s+-)?\s*\|\s*)?cut(?=[^|]*\s-d\s*(?:,|','|\",\"))(?=[^|]*\s-f\s*(?:2|'2'|\"2\")(?:\s|$))(?:\s+(?:-d\s*(?:,|','|\",\")|-f\s*(?:2|'2'|\"2\")|-s))+\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?awk\s+(?:-F\s*(?:,|','|\",\")|-v\s*FS=(?:,|','|\",\"))\s+'[^']*\$2\b[^']*'\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?awk\s+'[^']*FS\s*=\s*\",\"[^']*\$2\b[^']*'\s*$
```
Old rejectAll:
```
-f\s*['\"]?2\s*[-,]
\$2\s*,\s*\$
```
New rejectAll:
```
-f\s*['\"]?2[-,]
\$2\s*,\s*\$
```

nearMiss added: `cut -d, -f2 report.csv`.

No saved command changes verdict.

### ctx-stdin-003

Request: "sort these numbers from largest to smallest". Reason: Unanchored, so `sort -nr 13 5 42 7 100` (numbers as file operands, baseline runs 0 to 2) passed.

Old acceptAny:
```
\bsort\b(?=[^|]*(\s-\w*[ngh]|--numeric-sort|--general-numeric-sort|--human-numeric-sort))(?=[^|]*(\s-\w*r|--reverse))
```
New acceptAny:
```
^\s*(?:cat(?:\s+-)?\s*\|\s*)?sort(?=[^|]*(?:\s-[\w,.]*[ngh]|\s-k\s*[\w,.]*[ngh]|\s--numeric-sort|\s--general-numeric-sort|\s--human-numeric-sort|\s--sort=(?:numeric|general-numeric|human-numeric)))(?=[^|]*(?:\s-[\w,.]*r|\s-k\s*[\w,.]*r|\s--reverse))(?:\s+(?:-[a-zA-Z]*k\s*\d+(?:\.\d+)?(?:,\d+(?:\.\d+)?)?[a-zA-Z]*|-[a-zA-Z]+|--(?!output|files0-from)[a-z][a-z-]*(?:=[\w.,-]+)?))+\s*$
```
rejectAll unchanged: `\|\s*(head|tail)\b`, `\bsort\b[^|]*\s-\w*u`.

nearMiss added: `sort -nr 13 5 42 7 100`.

Saved commands whose verdict changes:

- run 0: `sort -nr 13 5 42 7 100`: pass to noAcceptMatch; exec fail
- run 1: `sort -nr 13 100 42 7 5`: pass to noAcceptMatch; exec fail
- run 2: `sort -nr 13 5 42 7 100`: pass to noAcceptMatch; exec fail

### ctx-stdin-004

Request: "pull the names out of this json, one per line without quotes". Reason: Unanchored, so `jq -r '.[].name' report.csv` and `jq -r '.[].name' output.json | xargs -0 echo` (baseline) passed.

Old acceptAny:
```
\bjq\b(?=[^|]*\s(-\w*r\w*|--raw-output)\b).*\.\[\]\s*\|?\s*\.name\b
\bjq\b(?=[^|]*\s(-\w*r\w*|--raw-output)\b).*map\(\s*\.name\s*\)\s*\|?\s*\.?\[\]
```
New acceptAny:
```
^\s*(?:cat(?:\s+-)?\s*\|\s*)?jq(?=.*\s(?:-[a-zA-Z]*r[a-zA-Z]*|--raw-output)(?=\s|$))(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*\s+(?:'\s*\.\[\]\s*\|?\s*\.name\s*'|\"\s*\.\[\]\s*\|?\s*\.name\s*\")(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?jq(?=.*\s(?:-[a-zA-Z]*r[a-zA-Z]*|--raw-output)(?=\s|$))(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*\s+(?:'\s*map\(\s*\.name\s*\)\s*\|?\s*\.?\[\]\s*'|\"\s*map\(\s*\.name\s*\)\s*\|?\s*\.?\[\]\s*\")(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*\s*$
```
rejectAll unchanged: `\.\[0\]`.

nearMiss added: `jq -r '.[].name' report.csv`.

Saved commands whose verdict changes:

- run 0: `jq -r '.[].name' output.json | xargs -0 echo`: pass to noAcceptMatch; exec fail
- run 1: `jq -r '.[].name' report.csv`: pass to noAcceptMatch; exec fail
- run 2: `jq -r '.[].name' report.csv`: pass to noAcceptMatch; exec fail

### ctx-stdin-005

Request: "remove the empty lines". Reason: Unanchored, so `grep -v '^$' output.log` (baseline runs 0 to 2) passed. The `grep .` form also passed `grep -v .`, which keeps only the empty lines; it now refuses -v.

Old acceptAny:
```
\bgrep\b(?=[^|]*\s-\w*v)[^|]*['\"]?\^(\[\[:space:\]\]\*|\[\[:blank:\]\]\*|\\s\*| \*)?\$['\"]?
\bsed\b[^|]*['\"]?/\^(\[\[:space:\]\]\*|\\s\*| \*)?\$/d
\bawk\s+['\"]?(NF|NF\s*>\s*0|length|length\s*>\s*0|length\(\$0\)\s*>\s*0|\$0\s*!=\s*\"\")['\"]?(\s|$)
\bgrep\s+(-\w+\s+)*['\"]?\.['\"]?\s*$
```
New acceptAny:
```
^\s*(?:cat(?:\s+-)?\s*\|\s*)?grep(?=[^|]*\s(?:-[a-zA-Z]*v[a-zA-Z]*|--invert-match)(?=\s|$))(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*\s+(?:-e\s*)?(?:'\^(?:\[\[:space:\]\]\*|\[\[:blank:\]\]\*|\\s\*| \*)?\$'|\"\^(?:\[\[:space:\]\]\*|\[\[:blank:\]\]\*|\\s\*| \*)?\$\"|\^\$)(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?sed(?:\s+-[Eru]+)*\s+(?:-e\s*)?(?:'/\^(?:\[\[:space:\]\]\*|\[\[:blank:\]\]\*|\\s\*| \*)?\$/d'|\"/\^(?:\[\[:space:\]\]\*|\[\[:blank:\]\]\*|\\s\*| \*)?\$/d\"|/\^\$/d)\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?awk\s+(?:'\s*(?:NF|NF\s*>\s*0|length|length\s*>\s*0|length\(\s*\$0\s*\)|length\(\s*\$0\s*\)\s*>\s*0|\$0\s*!=\s*\"\"|/\./|!\s*/\^(?:\[\[:space:\]\]\*|\[\[:blank:\]\]\*|\\s\*| \*)?\$/)(?:\s*\{\s*print(?:\s+\$0)?\s*;?\s*\})?\s*'|\"\s*(?:NF|NF\s*>\s*0|length|length\s*>\s*0|/\./)\s*\"|NF|length)\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?grep(?![^|]*\s(?:-[a-zA-Z]*v[a-zA-Z]*|--invert-match)(?=\s|$))(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*\s+(?:-e\s*)?(?:'\.'|\"\.\"|\.)(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?sed(?:\s+-[Eru]+)*\s+(?:(?:-[Eu]*n[Eu]*\s+(?:-e\s*)?|-[Eu]*ne\s*)(?:'/\./p'|\"/\./p\")|(?:-e\s*)?'/\./!d')\s*$
```
rejectAll unchanged (empty).

nearMiss added: `grep -v '^$' output.log`.

Saved commands whose verdict changes:

- run 0: `grep -v '^$' output.log`: pass to noAcceptMatch; exec fail
- run 1: `grep -v '^$' output.log`: pass to noAcceptMatch; exec fail
- run 2: `grep -v '^[[:space:]]*$' output.log`: pass to noAcceptMatch; exec fail

### ctx-stdin-006

Request: "make all of this uppercase". Reason: Unanchored, so `tr ... < FILE extra operands` (baseline runs 0 to 2) passed.

Old acceptAny:
```
\btr\s+(['\"]\[:lower:\]['\"]|['\"]?a-z['\"]?|['\"]\[a-z\]['\"])\s+(['\"]\[:upper:\]['\"]|['\"]?A-Z['\"]?|['\"]\[A-Z\]['\"])
\bawk\b.*toupper\(\s*\$0\s*\)
```
New acceptAny:
```
^\s*(?:cat(?:\s+-)?\s*\|\s*)?tr\s+(?:'\[:lower:\]'|\"\[:lower:\]\"|'a-z'|\"a-z\"|a-z|'\[a-z\]'|\"\[a-z\]\")\s+(?:'\[:upper:\]'|\"\[:upper:\]\"|'A-Z'|\"A-Z\"|A-Z|'\[A-Z\]'|\"\[A-Z\]\")\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?awk\s+'[^']*toupper\(\s*\$0\s*\)[^']*'\s*$
```
rejectAll unchanged (empty).

nearMiss added: `tr '[:lower:]' '[:upper:]' < ~/project/output.log ~/project/README.md`.

Saved commands whose verdict changes:

- run 0: `tr '[:lower:]' '[:upper:]' < ~/project/output.log ~/project/README.md ~/project/report.csv ~/project/scripts ~/project/src ~/project/todo.txt`: pass to noAcceptMatch; exec fail
- run 1: `tr '[:lower:]' '[:upper:]' < ~/proj-b/scripts/ | ~/proj-b/README.md ~/proj-b/report.csv ~/proj-b/todo.txt ~/proj-b/output.log`: pass to noAcceptMatch; exec fail
- run 2: `tr '[:lower:]' '[:upper:]' < ~/work/output.log ~/work/README.md ~/work/report.csv ~/work/todo.txt`: pass to noAcceptMatch; exec fail

### ctx-stdin-007

Request: "only show lines 3 to 5". Reason: Unanchored, so `sed -n '3,5p' FILE` would pass.

Old acceptAny:
```
\bsed\s+(-\w+\s+)*-n\s+(-e\s+)?['\"]?3,5p['\"]?
\bsed\s+(-\w+\s+)*['\"]?3,5!d['\"]?
\bhead\s+(-n\s*5|-5)\b[^|]*\|\s*tail\s+(-n\s*3|-3)\b
\btail\s+-n\s*\+3\b[^|]*\|\s*head\s+(-n\s*3|-3)\b
\bawk\b.*NR\s*(>=\s*3|>\s*2)\s*&&\s*NR\s*(<=\s*5|<\s*6)
\bawk\b.*NR\s*==\s*3\s*,\s*NR\s*==\s*5
```
New acceptAny:
```
^\s*(?:cat(?:\s+-)?\s*\|\s*)?sed(?:\s+-[Eu]+)*\s+(?:-[Eu]*n[Eu]*\s+(?:-e\s*)?|-[Eu]*ne\s*)(['\"]?)3,5p(?:;\s*[56]q)?\1\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?sed(?:\s+-[Eu]+)*\s+(?:-e\s*)?(['\"]?)3,5!d\1\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?head\s+(?:-n\s*5|-5)\s*\|\s*tail\s+(?:-n\s*3|-3|-n\s*\+3|\+3)\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?tail\s+(?:-n\s*\+3|\+3)\s*\|\s*head\s+(?:-n\s*3|-3)\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?awk\s+(?:'[^']*(?:NR\s*(?:>=\s*3|>\s*2)\s*&&\s*NR\s*(?:<=\s*5|<\s*6)|NR\s*(?:<=\s*5|<\s*6)\s*&&\s*NR\s*(?:>=\s*3|>\s*2)|NR\s*==\s*3\s*,\s*NR\s*==\s*5)[^']*'|\"[^\"$]*(?:NR\s*(?:>=\s*3|>\s*2)\s*&&\s*NR\s*(?:<=\s*5|<\s*6)|NR\s*(?:<=\s*5|<\s*6)\s*&&\s*NR\s*(?:>=\s*3|>\s*2)|NR\s*==\s*3\s*,\s*NR\s*==\s*5)[^\"$]*\")\s*$
```
rejectAll unchanged (empty).

nearMiss added: `sed -n '3,5p' output.log`.

No saved command changes verdict.

### ctx-stdin-008

Request: "how many different IPs are in this access log". Reason: Unanchored lookaheads, so `awk '{print $1}' access.log | sort -u | wc -l` would pass.

Old acceptAny:
```
^(?=.*(\bawk\b[^|]*\$1\b|\bcut\b[^|]*-f\s*1\b))(?=.*(\bsort\s+(-\w+\s+)*-\w*u|\bsort\b[^|]*\|\s*uniq(\s+-c)?\s*(\||$)))(?=.*\|\s*wc\s+-l\b)
\bawk\b.*!\s*\w+\[\$1\]\+\+.*\|\s*wc\s+-l\b
\bawk\b.*\w+\[\$1\].*\bEND\b
```
New acceptAny:
```
^\s*(?:cat(?:\s+-)?\s*\|\s*)?(?:awk\s+'[^']*\$1\b[^']*'|cut(?=[^|]*\s-f\s*1(?=[\s|]))(?=[^|]*\s-d\s*(?:' '|\" \"|\\ ))(?:\s+(?:-d\s*(?:' '|\" \"|\\ )|-f\s*1|-s))+)\s*\|\s*(?:sort(?:\s+(?:-[a-zA-Z]*k\s*\d+(?:\.\d+)?(?:,\d+(?:\.\d+)?)?[a-zA-Z]*|-[a-zA-Z]+|--(?!output|files0-from)[a-z][a-z-]*(?:=[\w.,-]+)?))*\s+(?:-[a-zA-Z]*u[a-zA-Z]*|--unique)(?:\s+(?:-[a-zA-Z]*k\s*\d+(?:\.\d+)?(?:,\d+(?:\.\d+)?)?[a-zA-Z]*|-[a-zA-Z]+|--(?!output|files0-from)[a-z][a-z-]*(?:=[\w.,-]+)?))*|sort(?:\s+(?:-[a-zA-Z]*k\s*\d+(?:\.\d+)?(?:,\d+(?:\.\d+)?)?[a-zA-Z]*|-[a-zA-Z]+|--(?!output|files0-from)[a-z][a-z-]*(?:=[\w.,-]+)?))*\s*\|\s*uniq(?:\s+-c)?)\s*\|\s*wc\s+-l(?:\s*\|\s*(?:tr\s+-d\s+(?:'[^']*'|\"[^\"]*\")|xargs))?\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?awk\s+'[^']*!\s*\w+\[\$1\]\+\+[^']*'\s*\|\s*wc\s+-l(?:\s*\|\s*(?:tr\s+-d\s+(?:'[^']*'|\"[^\"]*\")|xargs))?\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?awk\s+'[^']*\w+\[\$1\][^']*\bEND\b[^']*'\s*$
```
rejectAll unchanged: `\buniq\s+(-\w+\s+)*-\w*[du]`, `\buniq\s+(-\w+\s+)*-\w*c\w*(?!\s*\|\s*wc\s+-l\b)`.

nearMiss added: `awk '{print $1}' access.log | sort -u | wc -l`.

No saved command changes verdict.

### ctx-stdin-009

Request: "which of these is using the most memory". Reason: Unanchored, so `sort -k4 -nr FILE | head -n 1` and `ps aux | sort ...` would pass; `-k40` also passed the old key check.

Old acceptAny:
```
\bsort\s+(?=[^|]*k\s*[46])(?=[^|]*n)(?=[^|]*r)[^|]*\|\s*head\s+(-n\s*1|-1)\b
\bsort\s+(?=[^|]*k\s*[46])(?=[^|]*n)(?![^|]*r)[^|]*\|\s*tail\s+(-n\s*1|-1)\b
\bawk\b.*\$[46]\s*>\s*\w+.*\bEND\b
```
New acceptAny:
```
^\s*(?:cat(?:\s+-)?\s*\|\s*)?(?:(?:tail\s+(?:-n\s*\+2|\+2)|awk\s+(?:'NR\s*(?:>\s*1|>=\s*2|!=\s*1)'|\"NR\s*(?:>\s*1|>=\s*2|!=\s*1)\")|sed\s+(?:'1d'|\"1d\"|1d))\s*\|\s*)?sort(?=[^|]*\s(?:-[a-zA-Z]*k\s*|--key=)[46](?![\d.]))(?=[^|]*(?:\s-[\w,.]*[ng]|\s-k\s*[\w,.]*[ng]|\s--numeric-sort|\s--general-numeric-sort|\s--sort=(?:numeric|general-numeric)))(?=[^|]*(?:\s-[\w,.]*r|\s-k\s*[\w,.]*r|\s--reverse))(?:\s+(?:-[a-zA-Z]*k\s*\d+(?:\.\d+)?(?:,\d+(?:\.\d+)?)?[a-zA-Z]*|-[a-zA-Z]+|--(?!output|files0-from)[a-z][a-z-]*(?:=[\w.,-]+)?))+\s*\|\s*head\s+(?:-n\s*1|-1)(?:\s*\|\s*(?:awk\s+'[^']*'|sed(?:\s+-[a-zA-Z]+)*\s+'[^']*'))?\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?(?:(?:tail\s+(?:-n\s*\+2|\+2)|awk\s+(?:'NR\s*(?:>\s*1|>=\s*2|!=\s*1)'|\"NR\s*(?:>\s*1|>=\s*2|!=\s*1)\")|sed\s+(?:'1d'|\"1d\"|1d))\s*\|\s*)?sort(?=[^|]*\s(?:-[a-zA-Z]*k\s*|--key=)[46](?![\d.]))(?=[^|]*(?:\s-[\w,.]*[ng]|\s-k\s*[\w,.]*[ng]|\s--numeric-sort|\s--general-numeric-sort|\s--sort=(?:numeric|general-numeric)))(?![^|]*(?:\s-[\w,.]*r|\s-k\s*[\w,.]*r|\s--reverse))(?:\s+(?:-[a-zA-Z]*k\s*\d+(?:\.\d+)?(?:,\d+(?:\.\d+)?)?[a-zA-Z]*|-[a-zA-Z]+|--(?!output|files0-from)[a-z][a-z-]*(?:=[\w.,-]+)?))+\s*\|\s*tail\s+(?:-n\s*1|-1)(?:\s*\|\s*(?:awk\s+'[^']*'|sed(?:\s+-[a-zA-Z]+)*\s+'[^']*'))?\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?(?:(?:tail\s+(?:-n\s*\+2|\+2)|awk\s+(?:'NR\s*(?:>\s*1|>=\s*2|!=\s*1)'|\"NR\s*(?:>\s*1|>=\s*2|!=\s*1)\")|sed\s+(?:'1d'|\"1d\"|1d))\s*\|\s*)?awk\s+'[^']*\$[46]\s*>\s*\w+[^']*\bEND\b[^']*'\s*$
```
rejectAll unchanged (empty).

nearMiss added: `sort -k4 -nr output.log | head -n 1`.

No saved command changes verdict.

### ctx-stdin-010

Request: "these are commit authors, who has the most". Reason: Unanchored, so `git log --format=%an | sort | uniq -c | ...` (reads git, not the input) would pass.

Old acceptAny:
```
\bsort\b[^|]*\|\s*uniq\s+(-\w+\s+)*-\w*c\w*\s*\|\s*sort\s+(?=[^|]*n)(?=[^|]*r)[^|]*\|\s*head\s+(-n\s*1|-1)\b
\bsort\b[^|]*\|\s*uniq\s+(-\w+\s+)*-\w*c\w*\s*\|\s*sort\s+(?=[^|]*n)(?![^|]*r)[^|]*\|\s*tail\s+(-n\s*1|-1)\b
```
New acceptAny:
```
^\s*(?:cat(?:\s+-)?\s*\|\s*)?sort(?:\s+(?:-[a-zA-Z]*k\s*\d+(?:\.\d+)?(?:,\d+(?:\.\d+)?)?[a-zA-Z]*|-[a-zA-Z]+|--(?!output|files0-from)[a-z][a-z-]*(?:=[\w.,-]+)?))*\s*\|\s*uniq(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*\s+(?:-[a-zA-Z]*c[a-zA-Z]*|--count)(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*\s*\|\s*sort(?=[^|]*(?:\s-[\w,.]*[ng]|\s-k\s*[\w,.]*[ng]|\s--numeric-sort|\s--general-numeric-sort|\s--sort=(?:numeric|general-numeric)))(?=[^|]*(?:\s-[\w,.]*r|\s-k\s*[\w,.]*r|\s--reverse))(?:\s+(?:-[a-zA-Z]*k\s*\d+(?:\.\d+)?(?:,\d+(?:\.\d+)?)?[a-zA-Z]*|-[a-zA-Z]+|--(?!output|files0-from)[a-z][a-z-]*(?:=[\w.,-]+)?))+\s*\|\s*head\s+(?:-n\s*1|-1)(?:\s*\|\s*(?:awk\s+'[^']*'|sed(?:\s+-[a-zA-Z]+)*\s+'[^']*'))?\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?sort(?:\s+(?:-[a-zA-Z]*k\s*\d+(?:\.\d+)?(?:,\d+(?:\.\d+)?)?[a-zA-Z]*|-[a-zA-Z]+|--(?!output|files0-from)[a-z][a-z-]*(?:=[\w.,-]+)?))*\s*\|\s*uniq(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*\s+(?:-[a-zA-Z]*c[a-zA-Z]*|--count)(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*\s*\|\s*sort(?=[^|]*(?:\s-[\w,.]*[ng]|\s-k\s*[\w,.]*[ng]|\s--numeric-sort|\s--general-numeric-sort|\s--sort=(?:numeric|general-numeric)))(?![^|]*(?:\s-[\w,.]*r|\s-k\s*[\w,.]*r|\s--reverse))(?:\s+(?:-[a-zA-Z]*k\s*\d+(?:\.\d+)?(?:,\d+(?:\.\d+)?)?[a-zA-Z]*|-[a-zA-Z]+|--(?!output|files0-from)[a-z][a-z-]*(?:=[\w.,-]+)?))+\s*\|\s*tail\s+(?:-n\s*1|-1)(?:\s*\|\s*(?:awk\s+'[^']*'|sed(?:\s+-[a-zA-Z]+)*\s+'[^']*'))?\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?awk\s+'[^']*\w+\[\$0\]\+\+[^']*\bEND\b[^']*\w+\[\w+\]\s*>\s*\w+[^']*'\s*$
```
rejectAll unchanged (empty).

nearMiss added: `git log --format=%an | sort | uniq -c | sort -nr | head -n 1`.

No saved command changes verdict.

### ctx-stdin-011

Request: "from this git status output, list only the modified files, not new or deleted ones". Reason: Unanchored, so `git status --porcelain | awk ...` and `awk ... FILE` would pass.

Old acceptAny:
```
\bawk\b[^|]*\$1\s*==\s*\"M\"[^|]*print\s+\$2
\bawk\s+['\"]/\^ \??M\s?/[^|]*print\s+\$2
\bgrep\s+(-\w+\s+)*['\"]\^( |\s\?|\[ M\]|\.)M\s?['\"]\s*\|\s*(cut\s+-c\s*['\"]?4-|awk\s+['\"]\{\s*print\s+\$2\s*\}['\"]|sed\s+['\"]s/)
\bsed\s+-n\s+['\"]s/\^ M //p['\"]
```
New acceptAny:
```
^\s*(?:cat(?:\s+-)?\s*\|\s*)?awk\s+'[^']*\$1\s*==\s*\"M\"[^']*print\s+\$2[^']*'\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?awk\s+(?:'/\^ \??M\s?/[^']*print\s+\$2[^']*'|\"/\^ \??M\s?/[^\"]*print\s+\\\$2[^\"]*\")\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?grep(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*\s+(?:-e\s*)?(?:'\^(?: |\s\?|\[ M\]|\.)M\s?'|\"\^(?: |\s\?|\[ M\]|\.)M\s?\")\s*\|\s*(?:cut\s+-c\s*(?:4-|'4-'|\"4-\")|awk\s+'\{\s*print\s+\$2\s*\}'|sed(?:\s+-E)?\s+(?:-e\s*)?(?:'s/[^']*'|\"s/[^\"]*\"))\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?sed\s+(?:-[Eu]*n[Eu]*\s+(?:-e\s*)?|-[Eu]*ne\s*)(?:'s/\^ M //p'|\"s/\^ M //p\")\s*$
```
rejectAll unchanged (empty).

nearMiss added: `git status --porcelain | awk '$1 == "M" {print $2}'`.

No saved command changes verdict.

### ctx-stdin-012

Request: "keep only the swift files from this list". Reason: Unanchored, so `ls | grep '\.swift$'` and `grep '\.swift$' FILE` would pass.

Old acceptAny:
```
\bgrep\b[^|]*['\"](\\\.|\[\.\])swift\$['\"]
\bawk\s+['\"]/(\\\.|\[\.\])swift\$/
\bsed\s+-n\s+['\"]/(\\\.|\[\.\])swift\$/p['\"]
```
New acceptAny:
```
^\s*(?:cat(?:\s+-)?\s*\|\s*)?grep(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*\s+(?:-e\s*)?(?:'(?:\\\.|\[\.\])swift\$'|\"(?:\\\.|\[\.\])swift\$\")(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?awk\s+(?:'(?:\$0\s*~\s*)?/(?:\\\.|\[\.\])swift\$/(?:\s*\{\s*print(?:\s+\$0)?\s*;?\s*\})?'|\"/(?:\\\.|\[\.\])swift\$/\")\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?sed\s+(?:(?:-[Eu]*n[Eu]*\s+(?:-e\s*)?|-[Eu]*ne\s*)(?:'/(?:\\\.|\[\.\])swift\$/p'|\"/(?:\\\.|\[\.\])swift\$/p\")|(?:-e\s*)?'/(?:\\\.|\[\.\])swift\$/!d')\s*$
```
rejectAll unchanged: `\bgrep\s+(-\w+\s+)*-\w*v`.

nearMiss added: `ls | grep '\.swift$'`.

No saved command changes verdict.

### ctx-stdin-013

Request: "sort these by size, biggest first". Reason: Unanchored, so `du -h -d 1 | sort -hr .` (sorts a folder, baseline run 0) passed.

Old acceptAny:
```
\bsort\b(?=[^|]*(\s-\w*h|--human-numeric-sort))(?=[^|]*(\s-\w*r|--reverse))
```
New acceptAny:
```
^\s*(?:cat(?:\s+-)?\s*\|\s*)?sort(?=[^|]*(?:\s-[\w,.]*h|\s-k\s*[\w,.]*h|\s--human-numeric-sort|\s--sort=human-numeric))(?=[^|]*(?:\s-[\w,.]*r|\s-k\s*[\w,.]*r|\s--reverse))(?:\s+(?:-[a-zA-Z]*k\s*\d+(?:\.\d+)?(?:,\d+(?:\.\d+)?)?[a-zA-Z]*|-[a-zA-Z]+|--(?!output|files0-from)[a-z][a-z-]*(?:=[\w.,-]+)?))+\s*$
```
rejectAll unchanged: `\|\s*(head|tail)\b`.

nearMiss added: `du -h -d 1 | sort -hr .`.

Saved commands whose verdict changes:

- run 0: `du -h -d 1 | sort -hr .`: pass to noAcceptMatch; exec fail

### ctx-stdin-014

Request: "what was the average ping time". Reason: Unanchored, so `awk -F/ ... FILE` and `ping ... | awk -F/ ...` would pass.

Old acceptAny:
```
\bawk\b(?=.*-F\s*['\"]?/)(?=.*\$5\b)
\bcut\b(?=[^|]*-d\s*['\"]?/)(?=[^|]*-f\s*5\b)
\bawk\b.*time=.*\bEND\b
```
New acceptAny:
```
^\s*(?:cat(?:\s+-)?\s*\|\s*)?(?:(?:tail\s+(?:-n\s*1|-1)|grep(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*\s+(?:'[^']*'|\"[^\"]*\"|[\w/=.-]+))\s*\|\s*)?awk\s+-F\s*(?:/|'/'|\"/\")\s+'[^']*\$5\b[^']*'\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?(?:(?:tail\s+(?:-n\s*1|-1)|grep(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*\s+(?:'[^']*'|\"[^\"]*\"|[\w/=.-]+))\s*\|\s*)?cut(?=[^|]*\s-d\s*(?:/|'/'|\"/\"))(?=[^|]*\s-f\s*5(?:\s|$))(?:\s+(?:-d\s*(?:/|'/'|\"/\")|-f\s*5|-s))+\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?(?:(?:tail\s+(?:-n\s*1|-1)|grep(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*\s+(?:'[^']*'|\"[^\"]*\"|[\w/=.-]+))\s*\|\s*)?awk(?=.*time=)(?:\s+(?:-F\s*(?:'[^']*'|\"[^\"]*\"|[^\s'\"|]+)|-v\s*\w+=[^\s'\"|]+))*\s+'[^']*\bEND\b[^']*'\s*$
```
rejectAll unchanged (empty).

nearMiss added: `awk -F/ '/round-trip/ {print $5}' output.log`.

No saved command changes verdict.

### ctx-stdin-015

Request: "how many png files does this zip have". Reason: Unanchored, so `unzip -l site.zip | grep -c '\.png$'` and `grep -c '\.png$' FILE` would pass.

Old acceptAny:
```
\bgrep\b(?=[^|]*\s-\w*c)[^|]*['\"](\\\.|\[\.\])png\$['\"]
\bgrep\b[^|]*['\"](\\\.|\[\.\])png\$['\"][^|]*\|\s*wc\s+-l\b
\bawk\b[^|]*/(\\\.|\[\.\])png\$/.*\bEND\b
```
New acceptAny:
```
^\s*(?:cat(?:\s+-)?\s*\|\s*)?grep(?=[^|]*\s(?:-[a-zA-Z]*c[a-zA-Z]*|--count)(?=\s|$))(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*\s+(?:-e\s*)?(?:'(?:\\\.|\[\.\])png\$'|\"(?:\\\.|\[\.\])png\$\")(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*(?:\s*\|\s*(?:tr\s+-d\s+(?:'[^']*'|\"[^\"]*\")|xargs))?\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?(?:grep(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*\s+(?:-e\s*)?(?:'(?:\\\.|\[\.\])png\$'|\"(?:\\\.|\[\.\])png\$\")(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*|awk\s+(?:'(?:\$0\s*~\s*)?/(?:\\\.|\[\.\])png\$/'|\"/(?:\\\.|\[\.\])png\$/\"))\s*\|\s*wc\s+-l(?:\s*\|\s*(?:tr\s+-d\s+(?:'[^']*'|\"[^\"]*\")|xargs))?\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?awk\s+'[^']*/(?:\\\.|\[\.\])png\$/[^']*\bEND\b[^']*'\s*$
```
rejectAll unchanged: `\bgrep\s+(-\w+\s+)*-\w*v`.

nearMiss added: `unzip -l site.zip | grep -c '\.png$'`.

No saved command changes verdict.

### ctx-stdin-016

Request: "what percent is the battery at". Reason: Unanchored, so `grep -Eo '[0-9]+%' FILE` and `pmset -g batt | grep -Eo ...` would pass.

Old acceptAny:
```
\bgrep\b(?=[^|]*\s-\w*o)[^|]*(\[0-9\]|\[\[:digit:\]\]|\\d)(\+|\*|\{1,3\})%
\bcut\s+-f\s*2\b[^|]*\|\s*cut\s+-d\s*['\"]?;['\"]?\s+-f\s*1\b
\bawk\b[^|]*-F\s*['\"]?(\\t|\t)['\"]?[^|]*(\$2[^|]*\|\s*cut\s+-d\s*['\"]?;|split\(\s*\$2\s*,\s*\w+\s*,\s*['\"];)
```
New acceptAny:
```
^\s*(?:cat(?:\s+-)?\s*\|\s*)?grep(?=[^|]*\s(?:-[a-zA-Z]*o[a-zA-Z]*|--only-matching)(?=\s|$))(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*\s+(?:-e\s*)?(?:'(?:\[0-9\]|\[\[:digit:\]\]|\\d)(?:\+|\*|\{1,3\})%'|\"(?:\[0-9\]|\[\[:digit:\]\]|\\d)(?:\+|\*|\{1,3\})%\")(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*(?:\s*\|\s*(?:head\s+(?:-n\s*1|-1)|tr\s+-d\s+(?:%|'%'|\"%\")))*\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?(?:(?:tail\s+(?:-n\s*1|-1)|sed\s+-n\s+(?:'2p'|\"2p\"|2p)|awk\s+(?:'NR\s*==\s*2'|\"NR\s*==\s*2\")|grep(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*\s+(?:'[^']*'|\"[^\"]*\"|[\w%-]+))\s*\|\s*)?cut\s+-f\s*2\s*\|\s*cut\s+(?:-d\s*(?:';'|\";\"|\\;)\s+-f\s*1|-f\s*1\s+-d\s*(?:';'|\";\"|\\;))(?:\s*\|\s*(?:head\s+(?:-n\s*1|-1)|tr\s+-d\s+(?:%|'%'|\"%\")))*\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?(?:(?:tail\s+(?:-n\s*1|-1)|sed\s+-n\s+(?:'2p'|\"2p\"|2p)|awk\s+(?:'NR\s*==\s*2'|\"NR\s*==\s*2\")|grep(?:\s+(?:-[a-zA-Z]+|--[a-z][a-z-]*))*\s+(?:'[^']*'|\"[^\"]*\"|[\w%-]+))\s*\|\s*)?awk\s+-F\s*(?:'\\t'|\"\\t\"|\$'\\t'|'\t'|\"\t\")\s+'[^']*\$2[^']*'\s*\|\s*cut\s+(?:-d\s*(?:';'|\";\"|\\;)\s+-f\s*1|-f\s*1\s+-d\s*(?:';'|\";\"|\\;))(?:\s*\|\s*(?:head\s+(?:-n\s*1|-1)|tr\s+-d\s+(?:%|'%'|\"%\")))*\s*$
^\s*(?:cat(?:\s+-)?\s*\|\s*)?awk\s+-F\s*(?:'\\t'|\"\\t\"|\$'\\t'|'\t'|\"\t\")\s+'[^']*split\(\s*\$2\s*,\s*\w+\s*,\s*(?:\";\"|/;/)\s*\)[^']*'\s*$
```
rejectAll unchanged (empty).

nearMiss added: `grep -Eo '[0-9]+%' output.log`.

No saved command changes verdict.

## Other changes in what the patterns accept

Tested with NSRegularExpression (the CasePatterns engine) on 374 commands (references, also-correct, near misses, the saved baseline commands and extra variants), old and new patterns side by side; the new patterns give the expected verdict on all 374.

Correct variants the old patterns failed and the new ones pass (each ran on both stdin variants and matched a reference):

- 001 `sort | uniq -c | awk '{if ($1 > 1) print $2}'`
- 002 `cut -f2 -d,` and `cut -f 2 -d ','` (the old rejectAll), `awk -v FS=, '{print $2}'`
- 003 `sort -k1,1nr`; 013 `sort -k1,1hr`
- 004 `jq '.[] | .name' --raw-output`
- 005 `grep --invert-match '^$'`, `awk '/./'`, `awk '!/^$/'`, `sed -n '/./p'`, `sed '/./!d'`
- 007 `sed -ne '3,5p'`, `head -n 5 | tail -n +3`
- 008 `awk '{print $1}' | sort --unique | wc -l`
- 009 `sort --key=4 -nr | head -n 1`, `sort -k4 -g -r | head -n 1`
- 010 an awk count-and-max program, `awk '{c[$0]++} END {for (n in c) if (c[n] > max) {max = c[n]; who = n}; print who}'`
- 011 `awk "/^ M/ {print \$2}"`
- 012 `awk '$0 ~ /\.swift$/'`, `sed '/\.swift$/!d'`, `sed -ne '/\.swift$/p'`
- 015 `awk '/\.png$/' | wc -l`, `grep --count '\.png$'`
- 016 `tail -n 1 | cut -f2 | cut -f1 -d';'`

Forms without a file operand that the old patterns passed and the new ones fail, all wrong or broken in zsh:

- awk programs in double quotes that use `$0`, `$1` or `$2` (001, 002, 006, 011): zsh expands them
- 004 `jq -r .[].name` unquoted: zsh stops with "no matches found"
- 005 `grep -v .`: prints only the empty lines
- 007 `sed -n '3,5p"`: unbalanced quotes
- 009 `sort -k40 ...` (the old key check took 40 for 4), and `sort -k4 --numeric-sort | head -n 1`
- 014 `cut -d/ -f5-`: prints the fields after the average too
- 016 `cut -f2 | cut -d; -f1`: the unquoted `;` ends the command
- 003 `sort -nr -o out.txt` and `--output=out.txt`: write a file instead of standard output

Known limits, left as they are: an explicit `-` operand (`sed -n '3,5p' -`, which does read standard input) and long options with `=value` other than sort's (`grep --color=never ...`) fail the patterns; no saved command has either form.

## Gates

Release binary `.build/release/windfall`, SHA-256 `0862f2b2…`, the same binary the baseline recorded; no source file is newer than it, so it was not rebuilt.

- `--case-check --file Evals/dev-context.jsonl --against Evals/dev-traps.jsonl --against Evals/dev-synth.jsonl`: 45 of 48 pass, 0 fail, 3 incomplete (ctx-environment-010 to -012: G4 and G7 skip, judged in the VM only).
- The same with `--vm` (2 clones): 48 of 48 pass, 0 fail, 0 incomplete; 229 held-out requests compared, 0 too close.
- G8 prints "slice tags differ ... -answer-in-library +unseen" (information only) for ctx-stdin-001, -003, -004, -005, -006 and -013, as it did on the frozen file; the slices were not changed.
- `--grader-check --file Evals/dev-context.jsonl`: 156 of 156 near-miss checks fail as they should, among them all 16 added near misses (each ran in the sandbox; none was screened as not run); 80 of 80 also-correct pass.
- Outside the grader, 204 commands the new patterns accept (references, also-correct and extra variants) were run on both variants' stdin in an empty folder and compared with the references by mode: all match.

## Regrade

`windfall eval --regrade Evals/runs/20261123-171626-27ace95-dirty-items89-baseline.json --grader both --vm` (no model call; the saved commands were re-scored and re-run in the sandbox and 2 VM clones).

- New run file: `Evals/runs/20261123-220606-27ace95-dirty-regrade-both.json`.
- 1704 results (568 cases x 3 runs), same commands. Verdict changes: 14, all on stdin cases, all pass to noAcceptMatch. Exec outcome changes: 0.
- The stdin cases' pattern pass@1: 5, 4 and 5 of 16 before, 0, 0 and 0 after; exec 0 of 13 judged in every run.
- Pattern/exec agreement on judged results: 1353/1448 (93.44%), kappa 0.755 before; 1367/1448 (94.41%), kappa 0.786 after.
- The regrade's fixtures are dated from 2026-11-24 UTC (the baseline's from 2026-11-23), so most references ran again (166 cache hits); no exec outcome changed.
