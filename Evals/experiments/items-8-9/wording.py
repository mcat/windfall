"""Mechanical wording classifier for the item 9 mix rule.

Classes, in priority order:
  marked          a quoted path, a vague word, or a misspelled word
  conversational  a pronoun or please, a question, or 11 or more words
  terse           everything else
A word counts as misspelled when it is letters only, 3 or more long, and is
not in /usr/share/dict/words (after removing common suffixes), not in any
curated recipe request or visible dev request, not in the case's own command
text (references, alsoCorrect, setup, patterns), and not in TECH below.
Contractions written without the apostrophe (dont, whats) count as typos.
"""
import json, os, re, sys, glob

# The repository root: this file lives in Evals/experiments/items-8-9.
REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", ".."))
VAGUE_WORDS = {"stuff", "thing", "things", "something", "whatever", "etc", "kinda", "sorta",
               "junk", "bunch", "whatnot", "somehow", "sth", "smth"}
VAGUE_PHRASES = ["and so on", "or so", "or whatever", "or something", "and the like"]
PRONOUNS = {"i", "i'm", "i'd", "i've", "i'll", "me", "my", "mine", "myself", "we", "we're", "our",
            "us", "you", "your", "please", "pls", "plz", "thanks", "thx"}
QWORDS = {"what", "what's", "which", "how", "where", "when", "who", "whose", "why", "is", "are",
          "does", "do", "did", "can", "could", "would", "will", "should", "has", "have"}
NOAPOS = {"dont", "doesnt", "didnt", "isnt", "arent", "wasnt", "whats", "thats", "its'", "im", "ive",
          "youre", "theyre", "hasnt", "havent", "wouldnt", "couldnt", "shouldnt", "wont'", "theres"}
# Correctly spelled computing words the dictionary lacks. Fixed list, not tuned per case.
TECH = set("""
symlink symlinks subfolder subfolders subdir subdirs subdirectory subdirectories timestamp timestamps
filename filenames checksum checksums hostname hostnames username usernames metadata repo repos config
configs utf ascii json csv xml html url urls tarball tarballs dotfile dotfiles newline newlines whitespace
stdout stderr stdin regex regexes lowercase uppercase executable executables readme mtime mtimes epoch
untracked unstaged unstage gzipped gzip zipped unzip unzipped plist plists png jpg jpeg pdf pdfs mov wav
mp3 aiff kib mib gib kb mb gb tsv yaml toml dir dirs pwd env cwd sha md5 hex hexdump decrypt encrypt
encrypted decompress decompressed uncompress uncompressed unicode unix linux macos mac git github
commit commits committed rebase stash stashes stashed diff diffs diffed changelog submodule submodules
upstream downstream worktree gitignore xattr xattrs dedupe dedup deduplicate tab tabs tld ipv ip ips
localhost ssh dns uri uris jwt api http https www bak tmp temp src cli zsh bash shell rc cron crontab
username's sudo chmod chown mkdir rmdir grep sed awk perl python ruby jq csvs logfile logfiles codesign
codesigned arm64 arm64e lipo sips textutil afconvert afinfo rtf docx xsl xslt xpath xmllint sqlite
sqlite3 db utf8 utf16 latin unpack unpacked repack bzip bzipped bz2 xz gz tgz txt md log logs
byte bytes cert certs crc endian numeric octal shortcut shortcuts subdomain subdomains traceroute
uuencode uuencoded canonicalize maven pngs hoc anymore incl
""".split())

def load_dict():
    words = set()
    for name in ("/usr/share/dict/words", "/usr/share/dict/web2a"):
        with open(name, encoding="latin-1") as f:
            for line in f:
                for w in line.strip().lower().split():
                    words.add(w)
    return words

def vocab_from(texts):
    out = set()
    for t in texts:
        out.update(re.findall(r"[a-z]+", t.lower()))
    return out

def stems(w):
    yield w
    for suf, rep in (("'s", ""), ("n't", ""), ("'re", ""), ("'ve", ""), ("'d", ""), ("'ll", ""), ("'m", ""),
                     ("ies", "y"), ("ied", "y"), ("ier", "y"), ("iest", "y"), ("es", ""), ("s", ""), ("ed", ""), ("ed", "e"), ("d", ""),
                     ("ing", ""), ("ing", "e"), ("ly", ""), ("er", ""), ("er", "e"), ("est", ""), ("ers", ""),
                     ("able", ""), ("able", "e")):
        if w.endswith(suf) and len(w) - len(suf) >= 2:
            base = w[: len(w) - len(suf)] + rep
            yield base
            if len(base) > 2 and base[-1] == base[-2]:
                yield base[:-1]

def command_text(c):
    parts = [c.get("reference") or ""] + list(c.get("references") or []) + list(c.get("alsoCorrect") or [])
    parts += [c.get("setup") or ""] + list(c.get("acceptAny") or [])
    vb = c.get("variantB")
    if isinstance(vb, dict):
        parts.append(vb.get("setup") or "")
    return " ".join(parts)

# A quoted span counts when it is a path: it holds . / or ~, or it is one of these
# single-word file or folder names, read by hand from the requests ('media' folder,
# symlink 'latest'). Quoted search text or messages ('disk full') do not count.
QUOTED_NAMES = {"src", "media", "scripts", "known_hosts", "SHA256SUMS", "latest"}
QUOTED = re.compile(r"(?:^|(?<=[\s(,:]))(['\"`])(?=\S)[^'\"`]+?(?<=\S)\1(?=$|[\s),.?:;!])")

def classify(c, dictionary, shared):
    req = c["request"]
    low = req.lower()
    why = []
    if any(re.search(r"[./~]", m.group(0)[1:-1]) or m.group(0)[1:-1] in QUOTED_NAMES for m in QUOTED.finditer(req)):
        why.append("quoted")
    toks = re.findall(r"[a-z0-9][a-z0-9']*", low)
    if any(t in VAGUE_WORDS for t in toks) or any(p in low for p in VAGUE_PHRASES):
        why.append("vague")
    own = vocab_from([command_text(c)])
    typos = []
    for raw in re.findall(r"[A-Za-z']+", req):
        raw = raw.strip("'")
        if re.search(r"[a-z][A-Z]", raw):
            continue  # a placeholder such as chapterN
        t = raw.lower()
        if t in NOAPOS:
            typos.append(t); continue
        if t in PRONOUNS:
            continue
        if len(t) < 3 or re.fullmatch(r"[a-z]+n't", t):
            continue
        known = dictionary | own | shared | TECH
        if any(s in known for s in stems(t)):
            continue
        typos.append(t)
    if typos:
        why.append("typo:" + ",".join(typos))
    if why:
        return "marked", why
    words = req.split()
    if any(t in PRONOUNS for t in toks) or "?" in req or (toks and toks[0] in QWORDS) or len(words) >= 11:
        return "conversational", []
    return "terse", []

def main():
    path = sys.argv[1]
    cases = [json.loads(l) for l in open(path) if l.strip()]
    dictionary = load_dict()
    texts = []
    for f in glob.glob(REPO + "/Sources/WindfallRecall/Recipes/*.json"):
        texts += [r["request"] for r in json.load(open(f))]
    texts += [json.loads(l)["request"] for l in open(sys.argv[2]) if l.strip()]
    shared = vocab_from(texts)
    out = {}
    for c in cases:
        cls, why = classify(c, dictionary, shared)
        out[c["id"]] = {"class": cls, "why": why, "request": c["request"]}
    json.dump(out, sys.stdout, indent=1)

if __name__ == "__main__":
    main()
