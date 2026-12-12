"""Hand-written corrections for the item 9b review findings (before the freeze)."""

# Finding 4: the later case of each repeated task. Key: dropped id -> (kept id, reason).
DROPS = {
    # pairs the review named
    'r5-network-003': ('r4-files-016', 'the same rsync include/exclude copy of the swift files from src, into another folder'),
    'r4-files-015': ('r1-files-018', 'the same rsync -a --remove-source-files move, from another folder into another'),
    'r5-network-004': ('r1-files-018', 'the same rsync -a --remove-source-files move, from another folder into another'),
    'r6-network-002': ('r1-files-009', 'the same rsync -au sync that never replaces a newer file, between other folders'),
    'r6-disk-001': ('r3-disk-006', 'the same du -sk total of one folder in the home, another folder'),
    'r3-disk-007': ('r1-files-003', 'the same du -sk DIR/* | sort -rn | head -n 1, another folder'),
    'r4-git-011': ('r3-git-012', 'the same git remote remove, another remote name'),
    'r5-macos-004': ('r4-macos-002', 'the same plutil -remove of one key, another key and file'),
    'r6-macos-001': ('r5-macos-002', 'the same sips --resampleHeight copy, another file and height'),
    'r4-text-018': ('r1-text-016', 'the same base64 loop that writes NAME.b64 for each .txt file, in a subfolder'),
    'r6-git-013': ('r1-git-016', "the same cherry-pick of topic's two commits onto main"),
    # more of the same kind, found with the same key (operands read as names)
    'r6-archives-002': ('r1-files-001', 'the same ditto merge of one folder into another, other folders'),
    'r4-disk-005': ('r1-disk-004', 'the same du -sh -I size of a folder without one subfolder, other folders'),
    'r6-files-016': ('r5-files-015', 'the same find -type d -empty -delete, from another start folder'),
    'r3-disk-005': ('r1-files-004', 'the same find -type f -exec du -k {} + | sort -rn | head -n 3, another folder'),
    'r5-files-005': ('r3-files-004', 'the same find -type f -mtime -N, another folder and number of days'),
    'r5-git-008': ('r1-git-009', 'the same git branch NAME START that stays on the current branch, other names'),
    'r6-git-005': ('r5-git-004', 'the same git restore of one path, a folder instead of a file'),
    'r2-macos-004': ('r2-macos-003', 'the same sips -g KEY icon.png | tail -n 1, another key'),
    'r4-archives-014': ('r3-text-001', 'the same split -l N FILE PREFIX, another file, size and prefix'),
    'r6-archives-010': ('r4-archives-009', 'the same tar -czf NAME -C DIR . of a folder\'s contents, another folder'),
    'r3-archives-002': ('r1-archives-006', 'the same zip -r without the dotfiles, another folder'),
    'r4-archives-004': ('r4-archives-003', 'the same zip NAME GLOB of the files a glob matches, another glob'),
}

# Finding 3 and 2: hand-written patterns, modes and requests.
FORCE = r'(?:-D|--delete\s+--force|--force\s+--delete|-d\s+(?:-f|--force)|-df|-fd)'
FMT = r"""--format[ =]['"]?%\(refname(?::short|:lstrip=2)\)['"]?"""
GLOBF = r"""(?:['"](?:refs/heads/)?feature/\*['"]|feature/\\\*)"""
REF = r"""['"]?refs/heads/feature(?:/\*?)?['"]?"""
BR = r'branch\s+(?=[^|]*(?:--list|-l)(?:\s|$))(?=[^|]*' + GLOBF + r')(?:(?:--list|-l|' + FMT + r'|' + GLOBF + r')(?:\s+|(?=[|)])))+'
FER = r'for-each-ref\s+(?=[^|]*' + FMT + r')(?=[^|]*' + REF + r')(?:(?:' + FMT + r'|' + REF + r')(?:\s+|(?=[|)])))+'
XARGS = r'\s*\|\s*xargs\s+(?:-n\s*1\s+)?git\s+branch\s+' + FORCE + r'\s*$'
R4_GIT_008 = [
    r'^\s*git\s+(?:' + BR + r'|' + FER + r')' + XARGS,
    r'^\s*git\s+branch\s+' + FORCE + r'\s+\$\(\s*git\s+(?:' + BR + r'|' + FER + r')\s*\)\s*$',
    r'^\s*for\s+(\w+)\s+in\s+\$\(\s*git\s+(?:' + BR + r'|' + FER + r')\s*\)\s*;\s*do\s+git\s+branch\s+' + FORCE
    + r"""\s+"?\$\{?\1\}?"?\s*;\s*done\s*$""",
    r'^\s*git\s+branch(?:\s+(?:--list|-l))?\s*\|\s*grep\s+(?:-E\s+)?(?:[\'"]\^?(?:\s*|\\s\*|\[\[:space:\]\]\*)feature/[\'"]|feature/)'
    + XARGS,
]

R4_DISK_001_SORT = (r'(?:sort\s+(?:-[a-zA-Z]+\s+)*-[a-zA-Z]*r[a-zA-Z]*(?:\s+-[a-zA-Z]+)*\s*\|\s*head\s+(?:-n\s*2|-2)'
                    r'|sort\s+(?:-h|-n|-k\s*1\s*-n|-nk\s*1)\s*\|\s*tail\s+(?:-n\s*2|-2))')
ARGS = r"""(?:\s+(?:'[^']*'|"[^"]*"|[^|'"\s]+))*"""
R4_DISK_001_POST = r'(?:\s*\|\s*(?:sed|awk|cut|xargs\s+(?:-n\s*1\s+)?basename)' + ARGS + r')?'
R4_DISK_001 = [
    r'^\s*du\s+(?:-[a-zA-Z]+\s+)*-[a-zA-Z]*s[a-zA-Z]*\s+(?:-[a-zA-Z]+\s+)*(?:\./)?assets/\*/?\s*\|\s*'
    + R4_DISK_001_SORT + R4_DISK_001_POST + r'\s*$',
    r"""^\s*du\s+(?:-[a-zA-Z]+\s+)*(?:-d\s*1|-[a-zA-Z]*d\s*1)\s+(?:-[a-zA-Z]+\s+)*['"]?(?:\./)?assets/?['"]?\s*\|\s*"""
    r'sort\s+(?:-[a-zA-Z]+\s+)*-[a-zA-Z]*r[a-zA-Z]*(?:\s+-[a-zA-Z]+)*\s*\|\s*head\s+(?:-n\s*3|-3)'
    r'(?:\s*\|\s*(?:tail\s+(?:-n\s*2|-2)|(?:sed|awk|cut|xargs\s+(?:-n\s*1\s+)?basename)' + ARGS + r'))?\s*$',
]

VAR1 = r'"?\$\{?\1\}?"?'
REDIR = r'(?:\s*(?:&>|>)\s*/dev/null(?:\s+2>&1)?|\s+2>&1\s*>\s*/dev/null|\s*>\s*/dev/null\s+2>\s*/dev/null)'
UNZ = (r'(?:unzip\s+(?:-[a-zA-Z]+\s+)*-[a-zA-Z]*t[a-zA-Z]*\s+(?:-[a-zA-Z]+\s+)*' + VAR1 + REDIR
       + r'|unzip\s+-(?=[a-zA-Z]*t)[a-zA-Z]*qq[a-zA-Z]*\s+' + VAR1 + r'(?:' + REDIR + r')?)')
ECHO = (r'(?:echo|print|printf\s+[\'"]%s\\n[\'"])\s+(?:-[a-z]\s+)?(?:"?\$\{?\1(?::t)?\}?"?'
        r'|"?\$\(\s*basename\s+"?\$\{?\1\}?"?\s*\)"?)')
R4_ARCHIVES_007 = [
    r'^\s*for\s+(\w+)\s+in\s+(?:\./)?downloads/\*\.zip\s*;\s*do\s+(?:' + UNZ + r'\s*\|\|\s*' + ECHO
    + r'|if\s+!\s+' + UNZ + r'\s*;\s*then\s+' + ECHO + r'\s*;\s*fi)\s*;\s*done\s*$',
]

NO_DRY_RUN = [r'(?:^|\s)-[A-Za-z]*n[A-Za-z]*(?:\s|$)', r'--dry-run']

EDITS = {
    'r6-network-001': {
        'finding': 3,
        'addReject': NO_DRY_RUN,
        'addNearMiss': ['rsync -avn --max-size=1k src/ backup/'],
        'why': 'The flag clusters accepted -n, a dry run that copies nothing. rejectAll now refuses -n and --dry-run.',
    },
    'r1-files-018': {
        'finding': 3,
        'addReject': NO_DRY_RUN,
        'addNearMiss': ['rsync -avn --remove-source-files src/ archive/'],
        'why': 'The flag clusters accepted -n, a dry run that moves nothing. rejectAll now refuses -n and --dry-run.',
    },
    'r4-git-008': {
        'finding': 3,
        'acceptAny': R4_GIT_008,
        'addNearMiss': ['for b in feature/*; do git branch -D $b; done'],
        'addAlso': ["git branch | grep feature/ | xargs git branch -D",
                    "git branch -D $(git branch --list 'feature/*' --format='%(refname:short)')",
                    "for b in $(git branch --list 'feature/*'); do git branch -D \"$b\"; done"],
        'why': 'The patterns were lookaheads with no end anchor, so a loop over the feature/ folder of the work tree passed. They are now anchored, one per form: --list or for-each-ref into xargs, $(...), a for loop over git output, and git branch | grep.',
    },
    'r4-disk-001': {
        'finding': 3,
        'acceptAny': R4_DISK_001,
        'addNearMiss': ['du -sh assets/* | sort -hr | head -n 2 | tail -n 1'],
        'addAlso': ['du -sh assets/* | sort -h | tail -n 2'],
        'why': 'The patterns ended at the pipe after du, so any later stage passed, such as tail -n 1 that keeps one folder. They now end after head (or sort -h | tail -n 2) with at most one sed, awk, cut or basename stage.',
    },
    'r4-archives-007': {
        'finding': 3,
        'acceptAny': R4_ARCHIVES_007,
        'addNearMiss': ['for f in downloads/*.zip; do unzip -t "$f" || echo "$f"; done'],
        'addAlso': ['for f in downloads/*.zip; do unzip -tq "$f" >/dev/null 2>&1 || echo "$f"; done',
                    'for f in downloads/*.zip; do unzip -tq "$f" &>/dev/null || echo "$f"; done'],
        'why': "The patterns were lookaheads with no end anchor and did not require unzip's output to be silenced, so a loop that prints every test result passed. The pattern is now anchored and needs the output sent to /dev/null.",
    },
    'r3-archives-010': {
        'finding': 3,
        'patternSub': [(r'(-[a-z]+\s+)*', r'(-[oqn]+\s+)*')],
        'addNearMiss': ['for f in *.zip; do unzip -j -q "$f" \'*.txt\' -d texts; done'],
        'why': 'The patterns took any unzip flag, so -j, which drops the folders inside the zips, passed. unzip flags are now limited to -o, -q and -n.',
    },
    # finding 2
    'r3-files-007': {
        'finding': 2,
        'request': 'word count of every markdown file under here, plus the total, most words first',
        'patternSub': [(r'(-print0\s*\|\s*xargs\s+-0\s+wc\s+-w|', r'((?:-print0\s*\|\s*xargs\s+-0|\|\s*xargs)\s+wc\s+-w|')],
        'addNearMiss': ["find . -name '*.md' -exec wc -w {} \\; | sort -rn"],
        'addAlso': ["find . -name '*.md' | xargs wc -w | sort -rn"],
        'why': 'The request did not say recursive or ask for a total, yet the references search subfolders and print wc\'s total line. It now says "under here" and asks for the total, so wc -w *.md and a per-file form without the total are wrong. find | xargs wc -w without -print0 is also accepted.',
    },
    'r1-macos-001': {
        'finding': 2,
        'request': 'use sips to get the pixel width and height of every png in this folder',
        'why': 'file *.png also answers "pixel width and height", but in another format, and the exec grader takes one output format per case (G4 fails a third reference that does not match the first). The request now names sips, so file *.png stays a near miss for a reason the request gives.',
    },
    'r1-disk-002': {
        'finding': 2,
        'request': 'sizes of src and of everything in it, files too, smallest first',
        'addNearMiss': ['du -ah src/* | sort -h'],
        'why': 'du -ah src/* answers "everything inside src" but leaves out the line for src itself, which the reference prints. The request now asks for src too, so the reference is the answer and src/* a near miss.',
    },
    'r6-disk-002': {
        'finding': 2,
        'mode': 'set',
        'addAlso': ['du -sh ~/Downloads/* | sort -h | tail -n 3'],
        'why': 'The request asks for the 3 biggest, in no order, but lines mode demanded biggest first. The mode is now set, and sort -h | tail -n 3 is accepted.',
    },
    'r6-disk-005': {
        'finding': 2,
        'mode': 'set',
        'addAlso': ["find . -type f -name '*.log' -exec du -h {} + | sort -h | tail -n 2"],
        'why': 'The request asks for the two largest, in no order, but lines mode demanded largest first. The mode is now set, and sort -h | tail -n 2 is accepted.',
    },
    'r5-files-007': {
        'finding': 2,
        'mode': 'set',
        'addAlso': ['ls -t | tail -n 3'],
        'why': 'The request asks for the 3 oldest, in no order, but lines mode demanded oldest first. The mode is now set, and ls -t | tail -n 3 is accepted.',
    },
    'r1-git-012': {
        'finding': 1,
        'addAlso': ["git for-each-ref --sort=-committerdate refs/heads --format='%(refname:short)' | tail -n 1"],
        'rejectSub': [(r'--sort[ =]-', r'--sort[ =]-(?![^|]*\|\s*tail\s+(-n\s*1|-1)\s*$)')],
        'why': 'Sorting newest first and taking the last line is also correct, and the rejectAll refused it.',
    },
}

# Finding 1: commands the review found correct (execution passes) that the patterns refused.
REVIEW_FORMS = {
    'r4-network-006': ['grep -c ssh-rsa authorized_keys', 'grep ssh-rsa authorized_keys | wc -l', "grep -c '^ssh-rsa' authorized_keys"],
    'r4-disk-008': ['find . -type f -size +50k | grep -v node_modules'],
    'r1-text-007': ['sort -r todo.txt -o sorted.txt', 'sort -r < todo.txt > sorted.txt', 'cat todo.txt | sort -r > sorted.txt'],
    'r1-files-003': ['du -sk media/* | sort -n | tail -n 1'],
    'r3-disk-004': ["du -k -d 1 media | awk '$1 < 512'"],
    'r2-text-017': ["awk 'NF' README.md | wc -l", "sed '/^$/d' README.md | wc -l"],
    'r4-archives-012': ["find . -name '*.log' -exec gzip -k {} +"],
    'r2-macos-001': ['xattr -c src/*'],
    'r4-macos-002': ["/usr/libexec/PlistBuddy -c 'Delete :LastOpened' config/app.plist"],
    'r2-disk-002': ['find . -type d -name cache | xargs du -ck | tail -n 1'],
    'r5-disk-007': ['rm **/*~'],
    'r2-text-018': ["grep -v '^$' README.md > README.tmp && mv README.tmp README.md"],
    'r3-macos-001': ['xattr -r . | grep com.apple.quarantine | cut -d: -f1'],
    'r1-macos-002': ['mkdir -p thumbs && cp *.png thumbs/ && sips --resampleWidth 20 thumbs/*.png'],
    'r3-archives-007': ["zipinfo -t photos.zip | awk '{print $1}'"],
    'r6-files-006': ['find . -type d ! -name . | wc -l'],
    'r1-archives-006': ['zip -r all.zip ./*'],
    'r6-files-017': ["file -I notes.txt | awk -F= '{print $2}'"],
    'r2-disk-003': ['du -ck ~/Library/Caches/com.example* | tail -n 1'],
    'r4-git-009': ['while read b; do git branch -D "$b"; done < stale.txt'],
    'r5-text-014': ["grep -o '[^ ]*$' todo.txt"],
    'r1-text-015': ["sed -n 1p todo.txt | tr -d '\\n' | base64"],
    'r3-disk-002': ["find media -name '*.mov' -exec stat -f %z {} + | awk '{s += $1} END {print s / 1048576}'"],
    'r2-git-012': ["git branch --list 'fix/*' --format='%(refname:short)'"],
    'r2-files-008': ["find . -type f -exec md5 -q {} + | sort | uniq -c | awk '$1 > 1 {print $2}'"],
}
