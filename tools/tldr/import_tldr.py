"""Import tldr-pages examples as windfall recipes (roadmap item 18).

Run it from the repository root with an isolated interpreter, never from inside
the tldr checkout:

    git clone --depth 1 https://github.com/tldr-pages/tldr "$TMPDIR/tldr-pages/src"
    swift build -c release --product windfall
    python3 -I tools/tldr/import_tldr.py --source "$TMPDIR/tldr-pages/src" \
        --windfall .build/release/windfall

tools/tldr/README.md has a sparse clone that fetches only the pages read here.

The tldr checkout is data. This script reads its pages as text and runs
nothing from it: no git command, no script, no hook.

What it does:

1. Checks that the checkout's LICENSE.md names CC BY 4.0 for the pages, and
   reads the commit from `.git` (or takes `--commit` for an unpacked zip).
2. Reads `pages/osx/*.md` and `pages/common/*.md`. A common page that has an
   osx page of the same name is skipped, as tldr clients do. So is every page
   on the seed side of the roadmap items 8 and 9 split, listed in
   `tools/tldr/seed-side.txt` (`seed_split.py` writes it): those pages seed
   eval cases, so none of them may become a recipe. `--seed-side` names
   another list; `--no-seed-exclusion` turns the exclusion off.
3. Turns each example into a candidate recipe: the request from its
   description, the command with every `{{placeholder}}` replaced by a concrete
   value from the fixed tables below. Examples are dropped when a placeholder
   has no concrete value, when they use sudo, when they need interactive input,
   when they run a tool macOS ships only as a stub, when they start a daemon,
   when they never end (`yes`, ping without a count), when sips gets no input
   file or the page's own example is wrong, and when they do not run the tool
   their page is about. Every candidate keeps its page and line.
4. With `--windfall`, runs `windfall suite tldr --candidates ... --write ...`,
   which filters the candidates through zsh -n, the PATH lookup on the system
   folders (and git subcommands this Mac's git has), the roadmap item 16 flag
   table, the other lint rules, the risk classifier (labels come from it;
   destructive commands are dropped), the curated library (repeats are dropped)
   and the contamination gates, then writes `common.json` and `osx.json`.
   The contamination step reads the dev and the test cases (`--dev`, `--test`)
   and drops every recipe a gate blames, so with the default test file the
   import is fitted to the test set: the stored import lost 89 recipes at this
   step, and with dev cases alone the same step drops 16. For an import that the test set can still
   judge, pass `--test` an empty file, so only dev cases decide, and report
   the test gates afterwards as measures.
5. Writes ATTRIBUTION.md next to the recipes, with the commit, the licence, the
   changes made and the count left after each step.

The tables were written from the tldr style guide's placeholder conventions and
general knowledge of macOS, without any eval case. The first tables came before
any import ran; the stub list, the daemon and page-tool rules, the password
prompts and the `.ext` and bundle id stand-ins were added after reading a
first conversion of the real pages, never an eval case or a contamination
result. The review of the items 16 to 18 experiment added the tool-fitting
file names, the output folder after -d and --out, the duplicate-extension
fix, nettop as interactive, the never-ending and no-input drops and the
wrong qlmanage example; the stored import predates them. Rerunning the
script on the same commit, macOS build and developer tools gives the same files.
"""

import argparse
import collections
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
DEFAULT_OUT = REPO / "Sources" / "WindfallRecall" / "Recipes" / "tldr"
DEFAULT_SEED_SIDE = REPO / "tools" / "tldr" / "seed-side.txt"
PLATFORMS = ("osx", "common")
SYSTEM_PATH = "/usr/bin:/bin:/usr/sbin:/sbin"

# --- placeholder values -------------------------------------------------------

# Concrete names for `path/to/<name>` placeholders, by extension. The first
# placeholder of a kind in a command gets the first name, the next distinct one
# the second, and so on.
EXTENSION_NAMES = {
    "txt": ["notes.txt", "todo.txt", "report.txt"],
    "md": ["README.md", "CHANGELOG.md"],
    "log": ["app.log", "server.log"],
    "json": ["data.json", "config.json"],
    "csv": ["data.csv", "users.csv"],
    "xml": ["data.xml", "feed.xml"],
    "yaml": ["config.yaml", "deploy.yaml"],
    "yml": ["config.yml", "deploy.yml"],
    "plist": ["settings.plist", "Info.plist"],
    "html": ["index.html", "about.html"],
    "css": ["style.css", "theme.css"],
    "js": ["app.js", "server.js"],
    "py": ["script.py", "main.py"],
    "sh": ["build.sh", "deploy.sh"],
    "zsh": ["setup.zsh"],
    "rb": ["script.rb"],
    "swift": ["main.swift", "App.swift"],
    "c": ["main.c", "util.c"],
    "h": ["main.h"],
    "cpp": ["main.cpp"],
    "go": ["main.go"],
    "java": ["Main.java"],
    "pdf": ["report.pdf", "invoice.pdf", "merged.pdf"],
    "jpg": ["photo.jpg", "photo-2.jpg"],
    "jpeg": ["photo.jpeg", "photo-2.jpeg"],
    "png": ["screenshot.png", "logo.png"],
    "gif": ["animation.gif"],
    "heic": ["photo.heic"],
    "tiff": ["scan.tiff"],
    "tif": ["scan.tif"],
    "svg": ["logo.svg"],
    "webp": ["image.webp"],
    "mp3": ["song.mp3", "song-2.mp3"],
    "m4a": ["memo.m4a"],
    "wav": ["sound.wav"],
    "aiff": ["sound.aiff"],
    "flac": ["song.flac"],
    "mp4": ["video.mp4", "video-2.mp4"],
    "mov": ["clip.mov", "clip-2.mov"],
    "mkv": ["video.mkv"],
    "zip": ["archive.zip", "backup.zip"],
    "tar": ["archive.tar", "backup.tar"],
    "gz": ["notes.txt.gz"],
    "tgz": ["archive.tgz"],
    "bz2": ["notes.txt.bz2"],
    "xz": ["notes.txt.xz"],
    "tar.gz": ["archive.tar.gz", "backup.tar.gz"],
    "tar.bz2": ["archive.tar.bz2"],
    "tar.xz": ["archive.tar.xz"],
    "dmg": ["installer.dmg"],
    "iso": ["disk.iso"],
    "pkg": ["installer.pkg"],
    "pem": ["cert.pem"],
    "crt": ["cert.crt"],
    "sql": ["schema.sql"],
    "db": ["app.db"],
    "sqlite": ["app.sqlite"],
    "patch": ["fix.patch"],
    "diff": ["changes.diff"],
    "conf": ["app.conf"],
    "ini": ["config.ini"],
    "rtf": ["letter.rtf"],
    "docx": ["letter.docx"],
    "epub": ["book.epub"],
    "ttf": ["font.ttf"],
    "otf": ["font.otf"],
}

# `path/to/<name>` without an extension: files, folders and a few other kinds.
FILE_WORDS = {
    "file", "files", "input", "input_file", "source", "source_file", "original", "original_file",
    "existing_file", "target", "target_file", "destination", "destination_file", "dest", "output",
    "output_file", "new_file", "old_file", "backup", "backup_file", "file_or_directory", "path",
    "first_file", "second_file", "text_file", "copy",
}
FILE_NAMES = ["notes.txt", "todo.txt", "report.txt", "summary.txt"]
DIRECTORY_WORDS = {
    "directory", "directories", "dir", "folder", "source_directory", "target_directory",
    "destination_directory", "output_directory", "input_directory", "parent_directory",
    "new_directory", "repository", "repository_directory", "project", "project_directory",
    "source_dir", "target_dir", "dest_dir",
}
DIRECTORY_NAMES = ["src", "docs", "build", "backup"]
# Files for a tool whose generic `path/to/file` must be of one kind: audio
# tools get audio files and sips an image, so no example plays a text file.
TOOL_FILE_NAMES = {
    "afplay": ["song.mp3", "song-2.mp3"],
    "afinfo": ["song.mp3", "song-2.mp3"],
    "afconvert": ["sound.wav", "sound.m4a"],
    "sips": ["photo.jpg", "photo-2.jpg"],
}
# A bare `path/to/output` after one of these options names a folder, as in
# `unzip archive.zip -d out`, not a file.
DIRECTORY_OPTIONS = {"-d", "--out", "--outdir", "--output-dir", "--output-directory"}
OUTPUT_DIRECTORY = "out"
OTHER_PATHS = {
    "symlink": "latest",
    "link": "latest",
    "script": "build.sh",
    "archive": "archive.zip",
    "image": "photo.jpg",
    "certificate": "cert.pem",
}

# Named placeholders, normalized to lowercase with underscores.
NAMED = {
    "username": "alice", "user": "alice", "user_name": "alice", "owner": "alice",
    "group": "staff", "group_name": "staff",
    "hostname": "server.local", "host": "server.local", "remote_host": "server.local", "server": "server.local",
    "domain": "github.com", "domain_name": "github.com", "website": "github.com",
    "url": "https://github.com",
    "ip": "192.168.1.10", "ip_address": "192.168.1.10", "ipaddress": "192.168.1.10",
    "port": "8080", "port_number": "8080",
    "pid": "1234", "process_id": "1234",
    "process_name": "Safari", "process": "Safari", "app_name": "Safari",
    "application_name": "Safari", "application": "Safari", "app": "Safari",
    "bundle_identifier": "com.apple.Safari", "bundle_id": "com.apple.Safari",
    "branch_name": "feature/login", "branch": "feature/login", "new_branch_name": "feature/signup",
    "new_branch": "feature/signup", "base_branch": "main", "target_branch": "main",
    "remote_name": "origin", "remote": "origin",
    "commit": "HEAD~1", "commit_hash": "a1b2c3d", "commit_id": "a1b2c3d", "commit_sha": "a1b2c3d",
    "commit_message": "Fix typo in README", "message": "Fix typo in README",
    "tag_name": "v1.2.0", "tag": "v1.2.0", "version": "1.2.0",
    "pattern": "TODO", "search_pattern": "TODO", "regex": "TODO", "regular_expression": "TODO",
    "search_string": "TODO", "string": "hello", "text": "hello", "word": "hello",
    "number": "10", "count": "10", "n": "10", "seconds": "30", "minutes": "5", "hours": "2", "days": "7",
    "interface": "en0", "network_interface": "en0", "interface_name": "en0",
    "network_service": "Wi-Fi", "networkservice": "Wi-Fi",
    "timezone": "Europe/Berlin", "time_zone": "Europe/Berlin",
    "locale": "en_US",
    "signal": "TERM",
    "file_extension": "txt", "extension": "txt", "ext": "txt",
    "file": "notes.txt", "filename": "notes.txt", "file_name": "notes.txt",
    "directory": "src", "dir": "src", "folder": "src",
}

# A literal value tldr wrote as its own example, kept as it is.
LITERAL_PATTERNS = [
    re.compile(r"^[+-]?\d+(\.\d+)?[A-Za-z%]{0,3}$"),          # 5, 10M, 1.5, 30s, 50%
    re.compile(r"^\d{1,3}(\.\d{1,3}){3}(/\d{1,2})?$"),          # 192.168.0.1, 10.0.0.0/8
    re.compile(r"^\d{1,2}:\d{2}(:\d{2})?$"),                    # 12:30
    re.compile(r"^\d{4}-\d{2}-\d{2}$"),                         # 2026-01-15
    re.compile(r"^\*\.[A-Za-z0-9]+$"),                          # *.txt
]
DOMAIN = re.compile(r"^[a-z0-9-]+(\.[a-z0-9-]+)+$")
# The reserved example domains, bare. tldr's placeholder for "a website"; it becomes github.com.
EXAMPLE_DOMAIN = re.compile(r"^(www\.)?example\.(com|org|net)$")
URL = re.compile(r"^https?://([^/\s]+)(/\S*)?$")
# Words that make a literal look like a placeholder rather than a value.
GENERIC = re.compile(r"(example|user|username|repo|repository|path|file|name|foo|bar|your|my_|some|domain)", re.I)
# A placeholder bundle identifier, such as com.example.app; it becomes a real one.
BUNDLE_ID = re.compile(r"^com\.(example|domain)\.(app|application)$")
BUNDLE_ID_VALUE = "com.apple.Safari"
# The extension tldr writes for "any extension", as in `file.ext` or `*.ext`.
ANY_EXTENSION = ".ext"

# --- interactive commands -----------------------------------------------------

ALWAYS_INTERACTIVE = {
    "vi", "vim", "nvim", "view", "vimdiff", "ex", "ed", "nano", "pico", "emacs", "less", "more", "most",
    "man", "info", "htop", "btop", "tmux", "screen", "ssh", "sftp", "ftp", "telnet", "mosh", "mail",
    "mailx", "mutt", "passwd", "login", "su", "visudo", "vipw", "vigr", "chsh", "chfn", "lldb", "gdb",
    "irb", "script", "read", "select", "vared",
}
# Interactive when given no operand: they read a session from the terminal.
REPLS = {
    "python", "python3", "node", "ruby", "perl", "php", "lua", "swift", "bc", "dc", "sqlite3",
    "osascript", "nslookup", "zsh", "bash", "sh", "tclsh", "units", "cat", "pbcopy",
}
# Options that prompt or open an editor, by tool.
PROMPTING_OPTIONS = {
    "rm": {"-i", "-I"}, "cp": {"-i"}, "mv": {"-i"}, "ln": {"-i"},
    "screencapture": {"-i", "-W", "-s", "-w"},
}
GIT_INTERACTIVE = {
    "add": {"-i", "--interactive", "-p", "--patch", "-e", "--edit"},
    "rebase": {"-i", "--interactive"},
    "clean": {"-i", "--interactive"},
    "checkout": {"-p", "--patch"},
    "reset": {"-p", "--patch"},
    "restore": {"-p", "--patch"},
    "stash": {"-p", "--patch"},
    "commit": {"-p", "--patch", "-e", "--edit"},
    "config": {"-e", "--edit"},
}
GIT_ALWAYS_INTERACTIVE = {"mergetool", "difftool", "gui", "citool", "bisect"}
# AppleScript that waits for a click or a choice.
APPLESCRIPT_PROMPTS = re.compile(r"display (dialog|alert)|choose (file|folder|from list|application|color)", re.I)
# Tools that exist in /usr/bin only as stubs that offer to install the real thing: the
# Java tools, which are all one stub binary on macOS, and the rails script, which only
# says to install the gem.
STUB_TOOLS = {
    "jar", "jarsigner", "java", "javac", "javadoc", "javap", "javaws", "jcmd", "jconsole", "jcontrol", "jdb",
    "jdeps", "jhsdb", "jimage", "jinfo", "jjs", "jlink", "jmap", "jpackage", "jps", "jrunscript", "jshell",
    "jstack", "jstat", "jstatd", "keytool", "orbd", "pack200", "policytool", "rmic", "rmid", "rmiregistry",
    "serialver", "servertool", "tnameserv", "unpack200",
    "rails",
}
INTERACTIVE_WORDS = re.compile(r"(?<!non-)(?<!non)\binteractive(ly)?\b|(?<!without )\bprompt(s|ing)?\b|\beditor\b", re.I)
SUDO = re.compile(r"(^|[\s;|&(`])(sudo|doas)(\s|$)")
# An example that starts a system daemon by hand, which needs root and which the tools'
# own pages say not to do.
STARTS_DAEMON = re.compile(r"^-?\s*(start|run|launch)\b.*\bdaemon\b", re.I)
# Words that run the next word as a command, and shell keywords that come before one.
COMMAND_WRAPPERS = {"xcrun", "xargs", "env", "time", "nohup", "nice", "command", "exec", "noglob", "caffeinate"}
SHELL_KEYWORDS = {"if", "then", "else", "elif", "while", "until", "do", "!", "{", "("}


def simple_commands(command):
    """(words, piped) for each simple command: `piped` is True when its input comes from a pipe."""
    out = []
    for listed in re.split(r"\s*(?:\|\||&&|;)\s*", command):
        for index, segment in enumerate(listed.split("|")):
            words = segment.split()
            while words and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", words[0]):
                words = words[1:]
            if words:
                out.append((words, index > 0))
    return out


def operands(words):
    """Words after the command that are neither options nor output redirections and their targets."""
    out = []
    skip = False
    for word in words[1:]:
        if skip:
            skip = False
            continue
        if re.match(r"^(\d|&)?>>?$", word):
            skip = True
            continue
        if re.match(r"^(\d|&)?>>?\S", word) or word.startswith("-"):
            continue
        out.append(word)
    return out


def is_interactive(command, description):
    """True when the example needs a terminal session, an editor or a prompt."""
    if INTERACTIVE_WORDS.search(description) or APPLESCRIPT_PROMPTS.search(command):
        return True
    for words, piped in simple_commands(command):
        tool = os.path.basename(words[0])
        options = {w for w in words[1:] if w.startswith("-")}
        reads_input = piped or any(w.startswith("<") for w in words[1:])
        if tool in ALWAYS_INTERACTIVE or "--interactive" in options:
            return True
        if tool == "top" and not any(w.startswith("-l") for w in options):
            return True
        # nettop, like top, is a full-screen display unless -l or -L takes samples
        # (or -h prints its usage).
        if tool == "nettop" and not any(re.match(r"^-[a-zA-Z]*[lLh]", w) for w in options):
            return True
        if tool == "crontab" and "-e" in options:
            return True
        if tool in REPLS and not operands(words) and not reads_input:
            return True
        if tool == "sqlite3" and len(operands(words)) < 2 and not reads_input:
            return True
        if tool in {"bc", "dc", "ssh-add"} and not reads_input:
            return True
        if tool == "ssh-keygen" and not options & {"-N", "-l", "-y", "-R", "-F", "-e", "-i", "-B", "-f"}:
            return True
        if tool in {"nc", "netcat"} and "-z" not in options:
            return True
        # fc opens an editor unless it only lists; kinit and htpasswd ask for a password.
        if tool == "fc" and not any(re.match(r"^-[a-zA-Z]*l", w) for w in options):
            return True
        if tool == "kinit" and not options & {"-R", "-k"}:
            return True
        if tool == "htpasswd" and not any(re.match(r"^-[a-zA-Z]*[bD]", w) for w in options):
            return True
        if tool in PROMPTING_OPTIONS and options & PROMPTING_OPTIONS[tool]:
            return True
        if tool == "git" and len(words) > 1:
            sub, rest = words[1], set(words[2:])
            if sub in GIT_ALWAYS_INTERACTIVE or rest & GIT_INTERACTIVE.get(sub, set()):
                return True
            has_message = bool(rest & {"-m", "--message", "-F", "--file", "-C", "--reuse-message", "--no-edit"}) or any(
                w.startswith(("-m", "--message=", "--fixup", "-F", "--file=")) for w in rest)
            if sub == "commit" and not has_message:
                return True
            if sub == "tag" and rest & {"-a", "--annotate", "-s", "--sign"} and not has_message:
                return True
    return False


def never_ends(command):
    """True for an example that runs until it is stopped and that a recipe should
    bound: `yes` whose output goes nowhere, and ping without a count, a
    timeout or a stop after one reply (`-c`, `-t`, `-o`).
    Following a file or the log (`tail -f`, `log stream`) and keeping the Mac
    awake (`caffeinate`) are what their requests ask for, and the curated
    library has them too, so they stay."""
    for words, _ in simple_commands(command):
        tool = os.path.basename(words[0])
        options = [w for w in words[1:] if w.startswith("-")]
        if tool == "yes" and not re.search(r"\byes\b[^|]*\|", command):
            return True
        if tool == "ping" and not any(re.match(r"^-[a-zA-Z]*[cto]", w) for w in options):
            return True
    return False


def lacks_input(command):
    """True when sips runs with nothing to work on: every operand is the value of
    `--out` or `-o`, as in the page line `sips --out {{path/to/output_directory}}`."""
    for words, _ in simple_commands(command):
        if os.path.basename(words[0]) != "sips":
            continue
        rest = words[1:]
        inputs = [w for i, w in enumerate(rest) if not w.startswith("-") and (i == 0 or rest[i - 1] not in ("--out", "-o"))]
        if not inputs:
            return True
    return False


# Example lines that are wrong in the tldr page itself, by page and the raw
# command: qlmanage writes thumbnails into a folder only with `-o`.
WRONG_EXAMPLES = re.compile(r"^qlmanage\b(?!.*\s-o\s).*\s-t\b.*\{\{path/to/directory\}\}$")


def page_tool(page_name):
    """The tool a page is about: its file name without `.md` and without a shell suffix
    such as `.zsh` in `print.zsh.md`, lowercased."""
    stem = page_name[:-3] if page_name.endswith(".md") else page_name
    return re.sub(r"\.(fish|zsh|bash|sh)$", "", stem).lower()


def runs_page_tool(command, tool):
    """True when some simple command runs `tool`, directly or through a wrapper such as
    `xcrun` or `xargs`. A page named `git-commit` is about `git`; one named `xcode-select`
    is about `xcode-select`. Names compare without case, so `networkQuality` matches."""
    names = set()
    for words, _ in simple_commands(command):
        words = [w for w in words if w not in SHELL_KEYWORDS]
        while words and os.path.basename(words[0]) in COMMAND_WRAPPERS:
            names.add(os.path.basename(words[0]).lower())
            words = [w for w in words[1:] if not w.startswith("-") and not re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", w)]
        if words:
            names.add(os.path.basename(words[0]).lower())
    return tool in names or tool.split("-")[0] in names


# --- placeholders -------------------------------------------------------------

class Allocator:
    """Gives each distinct placeholder in one command its own concrete value from a named pool."""

    def __init__(self):
        self.values = {}
        self.used = collections.Counter()

    def pick(self, key, pool_name, pool):
        if key in self.values:
            return self.values[key]
        index = self.used[pool_name]
        if index >= len(pool):
            return None
        self.used[pool_name] += 1
        self.values[key] = pool[index]
        return pool[index]


def path_value(text, allocator, tool=None, previous=None):
    """A concrete name for `path/to/...`, or None. `tool` is the page's tool, for
    files that must be of its kind; `previous` is the word before the placeholder."""
    name = re.sub(r"^(~/|/)?path/to/", "", text)
    slash = "/" if name.endswith("/") else ""
    name = name.rstrip("/")
    if "/" in name or not name:
        return None
    stem = name.split(".")[0]
    base, number = re.match(r"^(.*?)(\d*)$", stem).groups()
    extension = name[len(stem) + 1:] if "." in name else ""
    if extension == ANY_EXTENSION[1:]:
        # `path/to/file.ext` means a file of any kind: the base word alone decides.
        extension = ""
    if extension:
        pool = EXTENSION_NAMES.get(extension.lower())
        value = allocator.pick(text, "ext:" + extension.lower(), pool) if pool else None
    elif base == "output" and not number and previous in DIRECTORY_OPTIONS:
        value = OUTPUT_DIRECTORY
    elif base in FILE_WORDS and tool in TOOL_FILE_NAMES:
        value = allocator.pick(text, "tool-files", TOOL_FILE_NAMES[tool])
    elif base in FILE_WORDS:
        value = allocator.pick(text, "files", FILE_NAMES)
    elif base in DIRECTORY_WORDS:
        value = allocator.pick(text, "directories", DIRECTORY_NAMES)
    elif base in OTHER_PATHS and not number:
        value = OTHER_PATHS[base]
    else:
        value = None
    return value + slash if value else None


def literal_value(text, allocator=None, tool=None):
    """`text` itself when tldr wrote a real value, a concrete stand-in for the few
    placeholders written like values (`*.ext`, `file.ext`, `com.example.app`), else None."""
    if text == "*" + ANY_EXTENSION:
        return "*.txt"
    if text.endswith(ANY_EXTENSION) and "/" not in text:
        return path_value("path/to/" + text, allocator or Allocator(), tool)
    if BUNDLE_ID.match(text):
        return BUNDLE_ID_VALUE
    if any(pattern.match(text) for pattern in LITERAL_PATTERNS):
        return text
    url = URL.match(text)
    if url:
        host, path = url.group(1), url.group(2) or ""
        if EXAMPLE_DOMAIN.match(host):
            return "https://github.com" if path in ("", "/") else None
        return None if "example" in host or GENERIC.search(path) else text
    if EXAMPLE_DOMAIN.match(text):
        return "github.com"
    if DOMAIN.match(text) and not GENERIC.search(text):
        return text
    return None


def concrete(content, allocator, tool=None, previous=None):
    """The value for one `{{content}}`, or None when it cannot be made concrete.
    `tool` and `previous` are as for `path_value`."""
    content = content.strip()
    alternatives = re.match(r"^\[(.+)\]$", content)
    if alternatives and "|" in alternatives.group(1):
        options = alternatives.group(1).split("|")
        short = [o for o in options if o.startswith("-") and not o.startswith("--")]
        return (short or options)[0]
    if " " in content:
        parts = [p for p in content.split() if p != "..."]
        values = [concrete(p, allocator, tool) for p in parts]
        return None if not values or None in values else ListValue(" ".join(values))
    if "path/to/" in content:
        return path_value(content, allocator, tool, previous)
    key = content.lower().replace(" ", "_").replace("-", "_")
    named = NAMED.get(key)
    if named is None and re.fullmatch(r"(file|filename|directory|dir|folder)\d+", key):
        named = NAMED[re.sub(r"\d+$", "", key)]
    if named == "notes.txt" and tool in TOOL_FILE_NAMES:
        return allocator.pick(content, "tool-files", TOOL_FILE_NAMES[tool])
    if named == "notes.txt":
        return allocator.pick(content, "files", FILE_NAMES)
    if named == "src":
        return allocator.pick(content, "directories", DIRECTORY_NAMES)
    if named is not None:
        return named
    return literal_value(content, allocator, tool)


class ListValue(str):
    """Several values from one placeholder, such as `{{path/to/file1 path/to/file2 ...}}`: separate words, never quoted."""


def quoted_at(command, position):
    """True when `position` in `command` is inside single or double quotes."""
    quote = None
    index = 0
    while index < position:
        char = command[index]
        if char == "\\" and quote != "'":
            index += 2
            continue
        if quote is None and char in "'\"":
            quote = char
        elif char == quote:
            quote = None
        index += 1
    return quote is not None


def fill(command, tool=None):
    """The command with every placeholder made concrete, the names that could not be, and
    each placeholder's value by its text (for descriptions that name a placeholder).
    `tool` is the page's tool (see `path_value`)."""
    allocator = Allocator()
    missing = []
    values = {}
    out = []
    last = 0
    for match in re.finditer(r"\{\{(.*?)\}\}", command):
        prefix = command[:match.start()]
        previous = prefix.split()[-1] if prefix.strip() and prefix[-1].isspace() else None
        value = concrete(match.group(1), allocator, tool, previous)
        if value is None:
            missing.append(match.group(1).strip())
            continue
        # `{{path/to/archive}}.zip`: the page writes the extension itself, so a
        # value that already ends with it (archive.zip) loses its own.
        following = re.match(r"(?:\.[A-Za-z0-9]+)+", command[match.end():])
        if following and not isinstance(value, ListValue):
            for written in (following.group(0), "." + following.group(0).split(".")[1]):
                if str(value).endswith(written) and len(str(value)) > len(written):
                    value = str(value)[:-len(written)]
                    break
        values[match.group(1).strip()] = str(value)
        if re.search(r"\s", value) and not isinstance(value, ListValue) and not quoted_at(command, match.start()):
            value = "'" + value + "'"
        out.append(command[last:match.start()])
        out.append(str(value))
        last = match.end()
    out.append(command[last:])
    return "".join(out), missing, values


# --- pages --------------------------------------------------------------------

def request_text(description, values):
    """The example's description as a request: lowercase start, no mnemonic brackets, and a
    placeholder named in backticks replaced by the value the command got. None when a
    placeholder is left in it."""
    text = description.strip()
    text = re.sub(r"^-\s*", "", text).rstrip(":").strip()
    text = re.sub(r"\[([A-Za-z0-9]{1,3})\]", r"\1", text)
    text = re.sub(r"`([^`]*)`", lambda m: values.get(m.group(1).strip("{} "), m.group(1)), text)
    if "path/to/" in text or "{{" in text:
        return None
    text = text.rstrip(".").strip()
    if len(text) > 1 and not text[1].isupper():
        text = text[0].lower() + text[1:]
    return text


def examples(text):
    """(description, command, line) for each example in a page."""
    lines = text.split("\n")
    description = None
    for number, line in enumerate(lines, start=1):
        stripped = line.strip()
        if stripped.startswith("- "):
            description = stripped
        elif stripped.startswith("`") and stripped.endswith("`") and len(stripped) > 2 and description:
            yield description, stripped[1:-1], number
            description = None


def read_commit(source):
    """The checkout's HEAD commit, read from `.git` without running git."""
    git = source / ".git"
    head = (git / "HEAD").read_text().strip() if (git / "HEAD").is_file() else ""
    if head.startswith("ref: "):
        ref = head[5:]
        loose = git / ref
        if loose.is_file():
            head = loose.read_text().strip()
        elif (git / "packed-refs").is_file():
            for line in (git / "packed-refs").read_text().splitlines():
                if line.endswith(" " + ref):
                    head = line.split()[0]
    return head if re.fullmatch(r"[0-9a-f]{40}", head) else None


def plain(markdown):
    """One line of Markdown as plain text: `[text](url)` becomes `text (url)`, emphasis goes."""
    text = re.sub(r"\[([^\]]*)\]\(([^)]*)\)", r"\1 (\2)", markdown)
    return re.sub(r"\*\*|__", "", text).strip()


def licence_paragraph(source, pattern):
    """The first LICENSE.md paragraph with a line that matches `pattern`, as one line of
    plain text, or None. A paragraph is a run of non-blank lines."""
    path = source / "LICENSE.md"
    if not path.is_file():
        return None
    paragraphs = re.split(r"\n\s*\n", path.read_text())
    for paragraph in paragraphs:
        lines = [line.strip() for line in paragraph.splitlines() if not line.strip().startswith("<!--")]
        if any(re.search(pattern, line, re.I) for line in lines):
            return plain(" ".join(lines))
    return None


def licence_line(source):
    """The LICENSE.md paragraph that names CC BY 4.0, or None."""
    return licence_paragraph(source, r"creative commons attribution 4\.0|cc[- ]by[- ]4\.0")


def copyright_notice(source):
    """The LICENSE.md copyright notice, or None."""
    return licence_paragraph(source, r"^copyright\b")


def read_seed_side(path):
    """(commit or None, set of page names) from a seed-side list (`seed_split.py`)."""
    commit = None
    names = set()
    for line in Path(path).read_text(encoding="utf-8").split("\n"):
        line = line.strip()
        match = re.fullmatch(r"# commit ([0-9a-f]{40})", line)
        if match:
            commit = match.group(1)
        elif line and not line.startswith("#"):
            names.add(line)
    return commit, names


def convert(source, seed_side=frozenset()):
    """Candidates and a report of what was dropped and why. Pages named in
    `seed_side` are skipped whole."""
    report = collections.OrderedDict()
    counts = collections.Counter()
    unmapped = collections.Counter()
    candidates = []
    osx_names = {p.name for p in (source / "pages" / "osx").glob("*.md")}
    for platform in PLATFORMS:
        for page in sorted((source / "pages" / platform).glob("*.md")):
            if platform == "common" and page.name in osx_names:
                counts["pages skipped: an osx page has the same name"] += 1
                continue
            if page.stem in seed_side:
                counts["pages skipped: seed side of items 8 and 9"] += 1
                continue
            counts["pages read: " + platform] += 1
            relative = platform + "/" + page.name
            tool = page.stem
            for description, raw, line in examples(page.read_text(encoding="utf-8")):
                counts["examples"] += 1
                command, missing, values = fill(raw, page_tool(page.name))
                if missing:
                    counts["dropped: placeholder with no concrete value"] += 1
                    unmapped.update(missing)
                    continue
                if "{{" in command or "}}" in command:
                    counts["dropped: malformed placeholder"] += 1
                    continue
                if SUDO.search(command):
                    counts["dropped: needs sudo"] += 1
                    continue
                if is_interactive(command, description):
                    counts["dropped: needs interactive input"] += 1
                    continue
                if any(os.path.basename(words[0]) in STUB_TOOLS for words, _ in simple_commands(command)):
                    counts["dropped: needs a tool macOS ships only as a stub"] += 1
                    continue
                if STARTS_DAEMON.search(description):
                    counts["dropped: starts a daemon"] += 1
                    continue
                if never_ends(command):
                    counts["dropped: never ends"] += 1
                    continue
                if lacks_input(command) or WRONG_EXAMPLES.match(raw):
                    counts["dropped: no input or a wrong page example"] += 1
                    continue
                if not runs_page_tool(command, page_tool(page.name)):
                    counts["dropped: does not run the page's tool"] += 1
                    continue
                request = request_text(description, values)
                if request is None:
                    counts["dropped: description has a placeholder"] += 1
                    continue
                candidates.append({"request": request, "command": command, "tags": [tool],
                                   "page": relative, "line": line})
                counts["candidates"] += 1
    report["counts"] = dict(sorted(counts.items()))
    report["unmappedPlaceholders"] = dict(unmapped.most_common(60))
    return candidates, report


# --- attribution --------------------------------------------------------------

def attribution(commit, licence, notice, convert_report, filter_report):
    counts = convert_report["counts"]
    rows = [
        ("Pages read from pages/osx", counts.get("pages read: osx", 0)),
        ("Pages read from pages/common", counts.get("pages read: common", 0)),
        ("Common pages skipped for an osx page of the same name", counts.get("pages skipped: an osx page has the same name", 0)),
        ("Pages skipped: seed side of the roadmap items 8 and 9 split", counts.get("pages skipped: seed side of items 8 and 9", 0)),
        ("Examples", counts.get("examples", 0)),
        ("Dropped: a placeholder with no concrete value", counts.get("dropped: placeholder with no concrete value", 0)
         + counts.get("dropped: description has a placeholder", 0) + counts.get("dropped: malformed placeholder", 0)),
        ("Dropped: needs sudo", counts.get("dropped: needs sudo", 0)),
        ("Dropped: needs interactive input", counts.get("dropped: needs interactive input", 0)),
        ("Dropped: needs a tool macOS ships only as a stub (Java, rails)",
         counts.get("dropped: needs a tool macOS ships only as a stub", 0)),
        ("Dropped: starts a daemon", counts.get("dropped: starts a daemon", 0)),
        ("Dropped: never ends (yes, ping without a count)", counts.get("dropped: never ends", 0)),
        ("Dropped: no input file, or the page's example is wrong",
         counts.get("dropped: no input or a wrong page example", 0)),
        ("Dropped: does not run the page's tool", counts.get("dropped: does not run the page's tool", 0)),
        ("Candidates", counts.get("candidates", 0)),
    ]
    for step in filter_report["filter"]["steps"]:
        rows.append(("Left after: " + step["rule"], step["survivors"]))
    table = "\n".join("| %s | %d |" % row for row in rows)
    copyright_text = f"\n\n> {notice}" if notice else ""
    return f"""# tldr-pages attribution

The recipes in `common.json` and `osx.json` are adapted from [tldr-pages](https://github.com/tldr-pages/tldr), commit `{commit}`, pages in `pages/osx` and `pages/common`. windfall uses them only when the `tldrLibrary` switch is on (roadmap item 18).

tldr-pages is made by the tldr-pages team and contributors. Its pages are licensed under the Creative Commons Attribution 4.0 International licence (CC BY 4.0, <https://creativecommons.org/licenses/by/4.0/>). These recipes are adapted from them and are shared under the same licence. The pages come with no warranty. The repository's LICENSE.md says:{copyright_text}

> {licence}

## Changes made

- Each kept example became one recipe. The request is the example's description, with its first letter in lowercase and the mnemonic brackets and backticks removed. The command is the example's command with every `{{{{placeholder}}}}` replaced by a concrete value from the fixed tables in `tools/tldr/import_tldr.py`.
- Examples were dropped when a placeholder had no concrete value, when the command uses sudo, when it needs interactive input (an editor, a pager, a prompt, a password or a session), when it runs a tool that macOS ships only as a stub (Java, rails), when it starts a daemon, when it never ends (`yes`, ping without a count), when sips gets no input file or the page's own example is wrong, and when it does not run the tool its page is about.
- A common page that has an osx page of the same name was skipped.
- Pages on the seed side of the roadmap items 8 and 9 split (`tools/tldr/seed-side.txt`) were skipped: they seed eval cases.
- Commands were kept only when they pass `zsh -n`, find every command in /usr/bin, /bin, /usr/sbin or /sbin, run only git subcommands that this Mac's git has, use only options that the tool's man page lists (windfall's flag table), and pass windfall's other lint rules.
- The risk level of each recipe comes from windfall's risk classifier, not from tldr. Commands it rates destructive were dropped.
- Repeats of a curated windfall recipe were dropped, and so were recipes that made a `windfall suite contamination` gate fail.
- Each recipe keeps the page and line it came from (`page`, `line`) and `origin: tldr`.

Made by `python3 -I tools/tldr/import_tldr.py`. Rerunning it on the same commit, on the same macOS build and developer tools, gives the same files.

## Counts

| Step | Count |
|---|---|
{table}
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--source", required=True, type=Path, help="tldr checkout or unpacked release (holds pages/)")
    parser.add_argument("--commit", help="commit of --source, when it has no .git folder")
    parser.add_argument("--windfall", type=Path, help="windfall binary for the filter step; without it, only convert")
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT, help="folder for the recipes (default: %(default)s)")
    parser.add_argument("--work", type=Path, help="folder for candidates and reports (default: a new temporary folder)")
    parser.add_argument("--dev", type=Path, help="dev eval file for the contamination step (default: Evals/dev.jsonl)")
    parser.add_argument("--test", type=Path, help="test eval file for the contamination step (default: Evals/test.jsonl)")
    parser.add_argument("--seed-side", type=Path, default=DEFAULT_SEED_SIDE,
                        help="pages to leave out: the seed side of the items 8 and 9 split (default: %(default)s)")
    parser.add_argument("--no-seed-exclusion", action="store_true",
                        help="read the seed-side pages too (only for tests and checks, never for an import that ships)")
    args = parser.parse_args()

    source = args.source.resolve()
    if Path.cwd().resolve() == source or source in Path.cwd().resolve().parents:
        sys.exit("run this from the windfall checkout, not from inside the tldr checkout")
    for platform in PLATFORMS:
        if not (source / "pages" / platform).is_dir():
            sys.exit(f"{source}/pages/{platform} is missing")
    licence = licence_line(source)
    notice = copyright_notice(source)
    if licence is None:
        sys.exit(f"{source}/LICENSE.md does not name CC BY 4.0; check the licence before importing")
    commit = args.commit or read_commit(source)
    if commit is None or not re.fullmatch(r"[0-9a-f]{40}", commit):
        sys.exit("cannot read the commit from .git; pass --commit with the 40-character SHA")

    seed_side = frozenset()
    if not args.no_seed_exclusion:
        if not args.seed_side.is_file():
            sys.exit(f"{args.seed_side} is missing; make it with tools/tldr/seed_split.py or pass --no-seed-exclusion")
        listed_commit, names = read_seed_side(args.seed_side)
        if listed_commit is not None and listed_commit != commit:
            print(f"warning: {args.seed_side} was made at {listed_commit}, not {commit}; "
                  "pages added since are not excluded until seed_split.py runs on this commit", file=sys.stderr)
        seed_side = frozenset(names)

    work = args.work or Path(tempfile.mkdtemp(prefix="tldr-import-"))
    work.mkdir(parents=True, exist_ok=True)
    candidates, convert_report = convert(source, seed_side)
    convert_report["seedSide"] = None if args.no_seed_exclusion else {"list": str(args.seed_side), "pages": len(seed_side)}
    convert_report["commit"] = commit
    convert_report["licence"] = licence
    convert_report["copyright"] = notice
    candidates_path = work / "candidates.jsonl"
    with candidates_path.open("w", encoding="utf-8") as handle:
        for item in candidates:
            handle.write(json.dumps(item, ensure_ascii=False, sort_keys=True) + "\n")
    (work / "convert-report.json").write_text(json.dumps(convert_report, indent=2, ensure_ascii=False) + "\n")
    for key, value in convert_report["counts"].items():
        print(f"{key}: {value}")
    print(f"candidates: {candidates_path}")
    if args.windfall is None:
        return 0

    filter_path = work / "filter-report.json"
    env = {"PATH": SYSTEM_PATH, "HOME": os.environ.get("HOME", "/"), "LANG": "en_US.UTF-8", "TZ": "UTC"}
    if "DEVELOPER_DIR" in os.environ:
        env["DEVELOPER_DIR"] = os.environ["DEVELOPER_DIR"]
    command = [str(args.windfall.resolve()), "suite", "tldr", "--root", str(REPO), "--candidates", str(candidates_path),
               "--write", str(args.out.resolve()), "--out", str(filter_path)]
    for flag, value in (("--dev", args.dev), ("--test", args.test)):
        if value is not None:
            command += [flag, str(value.resolve())]
    result = subprocess.run(
        command,
        env=env, cwd=str(REPO), stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    print(result.stdout, end="")
    if result.returncode != 0:
        print(f"windfall suite tldr exited {result.returncode}; nothing was written", file=sys.stderr)
        return result.returncode
    filter_report = json.loads(filter_path.read_text())
    (args.out / "ATTRIBUTION.md").write_text(attribution(commit, licence, notice, convert_report, filter_report))
    print(f"wrote {args.out / 'ATTRIBUTION.md'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
