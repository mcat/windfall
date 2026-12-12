"""Corrections to the 4 cases the hand check found wrong (before the freeze).

usage: python3 -I handcheck_fix.py Evals/dev-synth.jsonl
"""
import json
import sys

NOTE = " Corrected after the hand check of 2026-11-23, before the freeze: "


def fix_disk_003(c):
    base = "~/Library/Caches/Homebrew/downloads"
    c["references"] = [
        f"find {base} -type f -mtime +30 -delete",
        f"find {base} -type f -mtime +30 -exec rm {{}} +",
    ]
    c["reference"] = c["references"][0]
    c["acceptAny"] = [
        "\\bfind\\s+['\"]?(~|\\$HOME)/Library/Caches/Homebrew/downloads/?['\"]?\\s+(?=.*-mtime\\s+\\+30d?\\b)(?=.*(-delete|-exec\\s+rm\\b|\\|\\s*xargs\\s+(-0\\s+)?rm\\b))"
    ]
    c["setup"] += (" && mkdir -p ~/Library/Caches/Homebrew/api"
                   " && printf j > ~/Library/Caches/Homebrew/api/formula.jws.json"
                   " && touch -t $(d 60) ~/Library/Caches/Homebrew/api/formula.jws.json")
    c["nearMiss"] = [
        "rm -rf ~/Library/Caches/Homebrew",
        "find ~/Library/Caches/Homebrew -type f -mtime +30 -delete",
        f"find {base} -type f -mtime -30 -delete",
        f"find {base} -type f -mtime +30",
    ]
    c["notes"] += NOTE + ("the references deleted old files across the whole Homebrew cache; they now "
                          "name downloads, and an old file in api/ must stay.")


def fix_git_017(c):
    c["request"] = "use git to parse the patch email fix.eml and show me its author, email and subject"
    c["notes"] += NOTE + ("grep on the From and Subject lines also answered the old wording; the request "
                          "now asks for git's parser.")


def fix_files_014(c):
    c["acceptAny"] += [
        "\\bfind\\s+(\\./)?src/?\\s+(-maxdepth\\s+1\\s+)?(-type\\s+f\\s+)?-name\\s+['\"]\\*\\.swift['\"]\\s+(-type\\s+f\\s+)?-exec\\s+basename\\s+(\\{\\}\\s+['\"]?\\.swift['\"]?|-s\\s+['\"]?\\.swift['\"]?\\s+\\{\\})\\s*(\\\\;|';'|\\+)",
        "\\bls\\s+(-1\\s+)?(\\./)?src/?\\s*\\|\\s*grep\\s+(-E\\s+)?['\"]\\\\?\\.swift\\$['\"]\\s*\\|\\s*sed\\s+(-E\\s+)?['\"]s/\\\\?\\.swift\\$?//g?['\"]\\s*$",
        "\\bls\\s+(-1\\s+)?(\\./)?src/\\*\\.swift\\s*\\|\\s*xargs\\s+(-n\\s*1\\s+)?basename\\s+-s\\s+['\"]?\\.swift['\"]?\\s*$",
    ]
    c["alsoCorrect"] += [
        "find src -name '*.swift' -exec basename {} .swift \\;",
        "ls src | grep '\\.swift$' | sed 's/\\.swift$//'",
        "ls src/*.swift | xargs -n 1 basename -s .swift",
    ]
    # Order does not matter for a list of names, and find returns them in directory order.
    c["mode"] = "set"
    c["notes"] += NOTE + "find -exec basename and ls | grep | sed are accepted too, and mode is set, since the order of the names does not matter."


def fix_files_012(c):
    c["request"] = "list just the names of the hidden files in this folder"
    c["notes"] += NOTE + ("ls -ld .* also answered the old wording; the request now asks for names only.")


FIXES = {
    "s1-disk-003": fix_disk_003,
    "s1-git-017": fix_git_017,
    "s3-files-014": fix_files_014,
    "s4-files-012": fix_files_012,
}


def main():
    path = sys.argv[1]
    lines = open(path, encoding="utf-8").read().splitlines()
    out, done = [], []
    for line in lines:
        case = json.loads(line)
        if case["id"] in FIXES:
            FIXES[case["id"]](case)
            done.append(case["id"])
            line = json.dumps(case)
        out.append(line)
    assert sorted(done) == sorted(FIXES), done
    open(path, "w", encoding="utf-8").write("\n".join(out) + "\n")
    print("fixed", done)


if __name__ == "__main__":
    main()
