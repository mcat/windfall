"""End-to-end checks of the zsh flow: the wf function and the Ctrl-G widget.

Starts an interactive zsh in a pseudo-terminal with a temporary HOME, ZDOTDIR,
HISTFILE, WINDFALL_HOME and TMPDIR, sources `windfall init zsh` from the
binary under test, and answers every model call from a fake model
(WINDFALL_FAKE_MODEL, debug builds only). Nothing outside the temporary
folder is read or written, and every command it runs is harmless.

Run with:
    swift build --product windfall
    python3 -I Tests/e2e/flow_e2e.py --bin .build/debug/windfall

Exit status 0 when every check passes, 1 otherwise.
"""

import argparse
import base64
import fcntl
import json
import os
import pty
import re
import select
import shutil
import signal
import stat
import struct
import sys
import tempfile
import termios
import time

# python3 -I does not put this folder on the path; the screen module lives here.
# No __pycache__ in the source tree.
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from vt_screen import Screen  # noqa: E402

ANSI = re.compile(rb"\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|\x1b[=>()][0-9A-Za-z]?|\r")
CTRL_G = "\x07"
CTRL_U = "\x15"
ENTER = "\r"


def fake_answers(work):
    """The fake model's answers. Each `match` is a unique word in one request."""
    sub = os.path.join(work, "sub dir")
    return [
        # If the shell ever ran an explanation, this one would leave a file behind.
        {"match": "echo EXPLAIN_THIS", "text": "touch EXPLANATION_RAN"},
        {"match": "forget the last commit", "command": "echo FORGET_REQUEST", "explanation": "A request, not wf forget."},
        {"match": "go to the sub folder", "command": f"cd '{sub}'", "explanation": "Moves into the sub folder."},
        {"match": "greet with my alias", "command": "hi_alias", "explanation": "Runs your alias."},
        {"match": "set the marker variable", "command": "export WF_MARK=42", "explanation": "Sets WF_MARK."},
        {"match": "print the p marker", "command": "echo P_MARKER", "explanation": "Prints a marker."},
        {"match": "print the n marker", "command": "echo N_MARKER_RAN", "explanation": "Prints a marker."},
        {"match": "print the e marker", "command": "echo E_ONE", "explanation": "Prints a marker."},
        {"match": "count the notes", "command": "echo G_COUNT", "explanation": "Counts notes."},
        {"match": "rename the notes", "command": "mv notes.txt notes-old.txt", "explanation": "Renames notes.txt."},
        {"match": "lsx_missing", "command": "echo FIXED_IT", "explanation": "Runs the right command."},
        {"match": "wipe the scratch", "command": "rm -rf nonexistent-wipe-target && echo WIPED_SCRATCH", "explanation": "Removes the scratch dir."},
        {"match": "echo EXPLAIN_ME", "text": "FAKE_EXPLANATION prints a word."},
    ]


class Shell:
    """An interactive zsh on a pseudo-terminal, read with a timeout."""

    def __init__(self, env, cwd, rows=40, cols=120):
        self.rows, self.cols = rows, cols
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            os.chdir(cwd)
            os.execve("/bin/zsh", ["zsh", "-d", "-i"], env)
        fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
        self.raw = b""
        self.mark = 0

    def send(self, text, pause=0.05):
        os.write(self.fd, text.encode())
        time.sleep(pause)

    def read_for(self, seconds):
        end = time.time() + seconds
        while time.time() < end:
            ready, _, _ = select.select([self.fd], [], [], 0.05)
            if ready:
                try:
                    chunk = os.read(self.fd, 65536)
                except OSError:
                    return
                if not chunk:
                    return
                self.raw += chunk

    def text(self, since=0):
        return ANSI.sub(b"", self.raw[since:]).decode("utf-8", "replace")

    def wait_for(self, pattern, timeout=15.0, since=None):
        """Waits until `pattern` (a regex) appears after `since` (default: the last mark)."""
        start = self.mark if since is None else since
        regex = re.compile(pattern)
        end = time.time() + timeout
        while time.time() < end:
            if regex.search(self.text(start)):
                return True
            self.read_for(0.1)
        return bool(regex.search(self.text(start)))

    def step(self):
        """Starts a new region of output for the next checks."""
        self.read_for(0.2)
        self.mark = len(self.raw)

    def sync(self, n):
        """Runs a no-op that prints a number only zsh could have computed, and waits for it."""
        self.step()
        self.send(f"echo SYNC_$(( {n} + 1000 )){ENTER}")
        return self.wait_for(rf"SYNC_{n + 1000}")

    def screen(self):
        """What the terminal shows now, as plain text lines."""
        self.read_for(0.3)
        screen = Screen(self.rows, self.cols)
        screen.feed(self.raw)
        return screen.dump()

    def close(self):
        try:
            os.kill(self.pid, signal.SIGHUP)
        except ProcessLookupError:
            pass
        try:
            os.waitpid(self.pid, 0)
        except ChildProcessError:
            pass
        os.close(self.fd)


class Checks:
    def __init__(self):
        self.failures = []
        self.count = 0

    def expect(self, condition, name, shell=None):
        self.count += 1
        if condition:
            print(f"ok   {name}")
        else:
            print(f"FAIL {name}")
            self.failures.append(name)
            if shell is not None:
                tail = shell.text(shell.mark)[-1500:]
                print("     output since the step:\n" + "\n".join("     | " + line for line in tail.splitlines()))


def make_env(root, binary, fake, extra=None):
    home = os.path.join(root, "home")
    env = {
        "HOME": home,
        "ZDOTDIR": os.path.join(root, "zdot"),
        "HISTFILE": os.path.join(root, "zdot", "history"),
        "WINDFALL_HOME": os.path.join(root, "windfall-home"),
        "TMPDIR": os.path.join(root, "tmp") + "/",
        "WINDFALL_BIN": binary,
        "WINDFALL_FAKE_MODEL": fake,
        "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
        "TERM": "xterm-256color",
        "LANG": "en_US.UTF-8",
        "NO_COLOR": "1",
        "USER": os.environ.get("USER", "test"),
        "LOGNAME": os.environ.get("USER", "test"),
        "SHELL": "/bin/zsh",
    }
    if extra:
        env.update(extra)
    for key in ("HOME", "ZDOTDIR", "WINDFALL_HOME", "TMPDIR"):
        os.makedirs(env[key], exist_ok=True)
    return env


def write_zshrc(env, extra=""):
    zshrc = os.path.join(env["ZDOTDIR"], ".zshrc")
    with open(zshrc, "w") as handle:
        handle.write(
            "HISTSIZE=200\nSAVEHIST=200\nsetopt inc_append_history\n"
            "PS1='PROMPT> '\nRPS1=''\n" + extra +
            'eval "$("$WINDFALL_BIN" init zsh)"\n'
        )


CTRL_C = "\x03"
CTRL_R = "\x12"
ESC = "\x1b"


def review_answers():
    """Fake answers for the review checks. Questions come before commands they mention."""
    return [
        {"match": "why didn't it work", "text": "QUOTED_ANSWER: it was not found."},
        {"match": "nonexistent_paste", "text": "PASTE_ANSWER."},
        {"match": "brief_target", "text": "It failed: `touch BACKTICK_RAN` > report.txt\nNext: touch NEXT_RAN"},
        {"match": "missing_for_learn", "text": "The file is missing.\nNext: echo LEARN_NEXT"},
        {"match": "lsx_errcheck", "text": "ERRCHECK_ANSWER: the command does not exist."},
        {"match": "tail -f", "text": "TAIL_ANSWER: it follows the file."},
        {"match": "sleep 30", "text": "SLEEP_EXPLAINED: it waits 30 s."},
        {"match": "ls -1", "text": "LS_ANSWER."},
        {"match": "find files > 100mb", "command": "echo FOUND_BIG", "explanation": "Finds big files."},
        {"match": "find big log files", "command": "echo SLOW_ONE", "explanation": "Slow."},
        {"match": "rename the todo", "command": "mv todo.txt todo-old.txt", "explanation": "Renames todo.txt."},
        {"match": "cat my notes.txt", "command": "cat 'my notes.txt'", "explanation": "Quotes the name."},
        {"match": "count the vi notes", "command": "echo VI_COUNT", "explanation": "Counts."},
        {"match": "set a typed variable", "command": "typeset WF_TS=kept; trap 'print TRAP_AT_EXIT' EXIT", "explanation": "Sets it."},
        {"match": "print the chain marker", "command": "echo CHAIN_RAN", "explanation": "Prints a marker."},
        {"match": "print the p marker", "command": "echo P_MARKER", "explanation": "Prints a marker."},
        {"match": "show my secret note", "command": "cat secret-note.txt", "explanation": "Shows it."},
        {"match": "show the date", "command": "date", "explanation": "Shows the date."},
    ]


def run_then_step(shell, line, pattern):
    """Runs `line`, waits for `pattern` and the next prompt, and starts a new step.
    Nothing else runs in between, so `line` stays the shell's last command."""
    shell.step()
    shell.send(line + ENTER)
    shell.wait_for(pattern)
    shell.wait_for(r"PROMPT> \s*$")
    shell.step()


def review_checks(binary, checks):
    """The flow review's findings, each as it was reported, in a plain zsh."""
    root = tempfile.mkdtemp(prefix="windfall-e2e-review-")
    try:
        work = os.path.join(root, "work")
        os.makedirs(work)
        for name, text in (("todo.txt", "todo\n"), ("my notes.txt", "mine\n"), ("notes.txt", "notes\n"),
                           ("report.txt", "KEEP\n"), ("secret-note.txt", "PRIVATE_NOTE_CONTENT\n")):
            with open(os.path.join(work, name), "w") as handle:
                handle.write(text)
        fake = os.path.join(root, "fake-model.json")
        with open(fake, "w") as handle:
            json.dump(review_answers(), handle)
        slow = os.path.join(root, "slow-windfall")
        with open(slow, "w") as handle:
            handle.write("#!/bin/sh\nsleep 2\nexec '%s' \"$@\"\n" % binary)
        os.chmod(slow, 0o755)
        env = make_env(root, binary, fake)
        write_zshrc(env, extra="setopt hist_ignore_space\n")
        tmp = env["TMPDIR"]
        learned = os.path.join(env["WINDFALL_HOME"], "history.jsonl")

        def history():
            return open(env["HISTFILE"]).read() if os.path.exists(env["HISTFILE"]) else ""

        def personal():
            return open(learned).read() if os.path.exists(learned) else ""

        shell = Shell(env, work)
        try:
            shell.wait_for(r"PROMPT> ", since=0)
            shell.sync(100)

            # Ctrl-G still ends a history search, and asks nothing.
            shell.send("echo HELLO_FROM_HISTORY" + ENTER)
            shell.sync(101)
            shell.send(CTRL_R + "HELLO", pause=0.2)
            shell.send(CTRL_G, pause=0.5)
            checks.expect("thinking" not in shell.text(shell.mark) and shell.screen().rstrip().endswith("PROMPT>"),
                          "Ctrl-G leaves a history search with an empty prompt, as without windfall", shell)

            # In vi mode, Ctrl-G works after Esc too.
            shell.sync(102)
            shell.send("bindkey -v" + ENTER)
            shell.sync(103)
            shell.send("count the vi notes" + ESC, pause=0.2)
            shell.send(CTRL_G, pause=0.1)
            checks.expect(shell.wait_for(r"echo VI_COUNT"), "Ctrl-G works in vi command mode", shell)
            shell.send(ENTER)
            shell.wait_for(r"\nVI_COUNT")
            shell.sync(104)
            shell.send("bindkey -e" + ENTER)

            # Ctrl-C while Ctrl-G waits keeps the typed request and leaves no temp file.
            shell.sync(105)
            shell.send("export WINDFALL_BIN='%s'" % slow + ENTER)
            shell.sync(106)
            shell.send("find big log files" + CTRL_G, pause=0)
            shell.read_for(0.8)
            shell.send(CTRL_C, pause=0)
            checks.expect(shell.wait_for(r"PROMPT> find big log files\s*\n?\s*windfall: stopped"),
                          "Ctrl-C during Ctrl-G keeps what was typed", shell)
            checks.expect(not [f for f in os.listdir(tmp) if f.startswith("windfall.")], "and leaves no temp file", shell)
            shell.send("\x15export WINDFALL_BIN='%s'" % binary + ENTER)

            # Exit 1 from grep and test, and a stopped job, are no failures.
            shell.sync(107)
            shell.send("grep nomatch notes.txt" + ENTER)
            shell.sync(108)
            shell.send("[[ -e missing ]]" + ENTER)
            shell.sync(109)
            checks.expect("wf: exit" not in shell.text(shell.mark), "no failure hint for grep or test exit 1", shell)
            shell.step()
            shell.send("sleep 30" + ENTER, pause=0.5)
            shell.send("\x1a", pause=0.5)
            shell.wait_for(r"suspended")
            shell.read_for(0.5)
            checks.expect("wf: exit" not in shell.text(shell.mark), "no failure hint after Ctrl-Z", shell)
            shell.step()
            shell.send(CTRL_G, pause=0.1)
            checks.expect(shell.wait_for(r"SLEEP_EXPLAINED") and "fixing" not in shell.text(shell.mark),
                          "Ctrl-G after Ctrl-Z explains the stopped job instead of fixing it", shell)
            shell.send("kill -9 %1" + ENTER)

            # Apostrophes and > in a typed wf line are part of the request.
            shell.sync(110)
            run_then_step(shell, "lsx_quoted", r"command not found")
            shell.send("wf ? why didn't it work" + ENTER)
            checks.expect(shell.wait_for(r"QUOTED_ANSWER") and "quote>" not in shell.text(shell.mark),
                          "an apostrophe in a wf line opens no quote> prompt", shell)
            checks.expect("wf '? why didn'\\''t it work'" in history(), "the line goes into history quoted", shell)
            shell.sync(112)
            shell.send("wf find files > 100mb" + ENTER)
            checks.expect(shell.wait_for(r"\$ echo FOUND_BIG"), "a > in a wf line is part of the request", shell)
            shell.send("n")
            shell.sync(113)
            checks.expect(not os.path.exists(os.path.join(work, "100mb")), "and creates no file", shell)
            shell.send("wf -v find files > 100mb" + ENTER)
            checks.expect(shell.wait_for(r"\$ echo FOUND_BIG"), "a > after wf -v is still part of the request", shell)
            shell.send("n")
            shell.sync(1130)
            checks.expect(not os.path.exists(os.path.join(work, "100mb")), "and wf -v creates no file either", shell)

            # Editing a caution command approves it once.
            shell.sync(114)
            shell.send("wf rename the todo" + ENTER)
            shell.wait_for(r"\[enter\] run")
            shell.send("e")
            shell.wait_for(r"\$ mv todo.txt todo-old.txt", since=len(shell.raw) - 200)
            shell.read_for(0.3)
            edited_at = len(shell.raw)
            shell.send("\x15mv todo.txt todo-bak.txt" + ENTER)
            shell.sync(115)
            checks.expect(os.path.exists(os.path.join(work, "todo-bak.txt")), "an edit as risky as the proposal runs on Enter", shell)
            checks.expect("[enter] run" not in shell.text(edited_at), "with no second panel", shell)
            checks.expect(shell.screen().count("mv todo.txt todo-bak.txt") == 1, "and shows the command once", shell)

            # A fix that only adds quotes is a fix.
            shell.sync(116)
            run_then_step(shell, "cat my notes.txt", r"No such file")
            shell.send(CTRL_G, pause=0.1)
            checks.expect(shell.wait_for(r"fix for exit 1: added quotes"), "a fix that adds quotes is offered", shell)
            checks.expect("cat 'my notes.txt'" in shell.screen(), "and put in the prompt", shell)
            shell.send("\x15")

            # A pasted second line is part of the question, never run.
            shell.sync(118)
            run_then_step(shell, "ls /nonexistent_paste", r"No such file")
            shell.send("\x1b[200~? why did it fail\ntouch PWNED_BY_PASTE\x1b[201~", pause=0.3)
            shell.send(CTRL_G, pause=0.1)
            shell.wait_for(r"PASTE_ANSWER")
            shell.read_for(0.5)
            checks.expect(not os.path.exists(os.path.join(work, "PWNED_BY_PASTE")), "Ctrl-G runs no pasted second line", shell)

            # A brief answer is shown, never run.
            shell.sync(120)
            run_then_step(shell, "cat brief_target.txt", r"No such file")
            shown = 0
            for line in ("wf --brief ?", "wf explain --brief", "wf ? --brief why did it fail"):
                shown += run_then_step(shell, line, r"BACKTICK_RAN") is None
            shell.sync(122)
            checks.expect(not os.path.exists(os.path.join(work, "BACKTICK_RAN"))
                          and open(os.path.join(work, "report.txt")).read() == "KEEP\n",
                          "wf --brief shows the answer and runs none of it", shell)

            # wf explain this error explains the output, not the words.
            shell.sync(123)
            run_then_step(shell, "lsx_errcheck", r"command not found")
            shell.send("wf explain this error" + ENTER)
            checks.expect(shell.wait_for(r"ERRCHECK_ANSWER") and "read-only list" not in shell.text(shell.mark),
                          "wf explain this error explains the failure", shell)

            # A command a question suggested is not saved under the question.
            shell.sync(125)
            run_then_step(shell, "cat missing_for_learn.txt", r"No such file")
            shell.send("wf ? why did it fail" + ENTER)
            shell.wait_for(r"rerun cat missing_for_learn.txt")
            shell.send("n")
            shell.wait_for(r"\[enter\] run")
            shell.send(ENTER)
            ran_next = shell.wait_for(r"\nLEARN_NEXT")
            shell.sync(127)
            time.sleep(0.5)
            checks.expect(ran_next and "why did it fail" not in personal() and "LEARN_NEXT" not in personal(),
                          "a question's suggested command runs and is not saved to personal history", shell)

            # The rerun question: Ctrl-C cancels, keys typed before it do not answer it, tail -f is never offered.
            shell.sync(128)
            run_then_step(shell, "ls -1", r"notes.txt")
            shell.send("wf ?" + ENTER)
            asked = shell.wait_for(r"rerun ls -1 to read its output\? \[y/N/q\]")
            shell.send(CTRL_C, pause=0.5)
            shell.send('echo "S=$?"' + ENTER)
            checks.expect(asked and shell.wait_for(r"S=130") and "LS_ANSWER" not in shell.text(shell.mark),
                          "Ctrl-C at the rerun question cancels, without asking the model", shell)
            shell.sync(130)
            run_then_step(shell, "ls -1", r"notes.txt")
            shell.send("wf ?" + ENTER + "y", pause=0.1)
            shell.wait_for(r"rerun ls -1 to read its output\? \[y/N/q\]")
            shell.read_for(0.5)
            checks.expect("reran it" not in shell.text(shell.mark), "a y typed ahead does not answer the rerun question", shell)
            shell.send("n")
            shell.wait_for(r"LS_ANSWER")
            shell.sync(132)
            shell.send("tail -f notes.txt" + ENTER)
            # Ctrl-C before zsh reads the line would flush it unread.
            shell.wait_for(r"\nnotes\n")
            shell.send(CTRL_C, pause=0.3)
            shell.wait_for(r"PROMPT> \s*$")
            shell.step()
            shell.send("wf ?" + ENTER)
            checks.expect(shell.wait_for(r"TAIL_ANSWER") and "rerun" not in shell.text(shell.mark),
                          "tail -f is never offered for a rerun", shell)

            # A wf line that starts with a space stays private.
            shell.sync(134)
            shell.send(" wf show my secret note" + ENTER)
            shell.wait_for(r"\[enter\] run")
            shell.send(ENTER)
            shell.wait_for(r"PRIVATE_NOTE_CONTENT")
            shell.sync(135)
            time.sleep(0.5)
            checks.expect("secret-note" not in history() and "secret" not in personal(),
                          "a wf line with a leading space stays out of history and personal history", shell)

            # err_return does not break the e and p keys.
            shell.sync(136)
            shell.send("setopt err_return" + ENTER)
            shell.sync(137)
            shell.send("wf print the p marker" + ENTER)
            shell.wait_for(r"\[enter\] run")
            shell.send("p")
            checks.expect(shell.wait_for(r"PROMPT> echo P_MARKER"), "with err_return set, p still puts the command in the prompt", shell)
            shell.send("\x15unsetopt err_return" + ENTER)

            # The command runs as if typed: typeset makes a global, a trap is the shell's.
            shell.sync(138)
            shell.send("wf set a typed variable" + ENTER)
            shell.wait_for(r"\[enter\] run")
            shell.send(ENTER)
            shell.sync(139)
            shell.send('echo "TS=[$WF_TS]"; trap' + ENTER)
            checks.expect(shell.wait_for(r"TS=\[kept\]") and shell.wait_for(r"TRAP_AT_EXIT")
                          and "\nTRAP_AT_EXIT" not in shell.text(shell.mark).replace("print TRAP_AT_EXIT", ""),
                          "typeset and trap from wf behave as typed", shell)
            shell.send("trap - EXIT" + ENTER)

            # Everything after wf on a typed line is the request; in a function,
            # wf runs the command in place, before what follows.
            shell.sync(140)
            shell.send("chain() { wf print the chain marker; echo AFTER_CHAIN }" + ENTER)
            shell.sync(143)
            shell.send("chain" + ENTER)
            shell.wait_for(r"\[enter\] run")
            shell.send(ENTER)
            checks.expect(shell.wait_for(r"(?s)\$ echo CHAIN_RAN\n.*CHAIN_RAN\nAFTER_CHAIN"), "wf in a function runs the command in order", shell)

            # A bare wf prints a short help.
            shell.sync(141)
            shell.send("wf" + ENTER)
            shell.wait_for(r"windfall --help for everything")
            shell.sync(142)
            checks.expect(shell.text(0).count("Tip: windfall shell") == 1, "the windfall shell tip shows once", shell)
        finally:
            shell.close()

        # A narrow terminal: the menu fits, nothing is left of the panel, the hint fits.
        narrow = Shell(env, work, rows=30, cols=40)
        try:
            narrow.wait_for(r"PROMPT> ", since=0)
            narrow.sync(150)
            narrow.send("wf show the date" + ENTER)
            narrow.wait_for(r"enter")
            narrow.send("n")
            narrow.sync(151)
            screen = narrow.screen()
            checks.expect("cancel" not in screen and "[e]" not in screen and "e=edit" not in screen,
                          "on 40 columns no fragment of the menu stays", narrow)
            narrow.send("lsx_missing" + ENTER)
            narrow.sync(152)
            checks.expect("  wf: exit 127, Ctrl-G to fix" in narrow.screen().splitlines(), "the hint fits on one line", narrow)
        finally:
            narrow.close()
    finally:
        shutil.rmtree(root, ignore_errors=True)

# A fake token, split so secret scanners do not flag this file.
OUTCOME_TOKEN = "ghp_" + "A1b2" * 9


def outcome_answers():
    """Fake answers for the outcome log checks."""
    return [
        {"match": "list the outcome files", "command": "echo OUT_RUN", "explanation": "Prints a marker."},
        {"match": "absent outcome file", "command": "cat absent-outcome.txt", "explanation": "Fails."},
        {"match": "outcome cancel marker", "command": "echo OUT_N", "explanation": "Prints a marker."},
        {"match": "outcome prompt marker", "command": "echo OUT_P", "explanation": "Prints a marker."},
        {"match": "outcome edit marker", "command": "echo OUT_E", "explanation": "Prints a marker."},
        {"match": "outcome edit back marker", "command": "echo OUT_B", "explanation": "Prints a marker."},
        {"match": "count the outcome words", "command": "echo OUT_G", "explanation": "Prints a marker."},
        {"match": "show my outcome secret", "command": "echo OUT_PRIVATE", "explanation": "Prints a marker."},
        {"match": "send the outcome token", "command": "echo OUT_TOKEN " + OUTCOME_TOKEN, "explanation": "Prints it."},
        {"match": "print the off marker", "command": "echo OUT_OFF", "explanation": "Prints a marker."},
    ]


def outcome_checks(binary, checks):
    """The opt-in outcome log (windfall outcomes): off records nothing; on, the
    zsh integration reports how commands wf and Ctrl-G left in the prompt ended."""
    root = tempfile.mkdtemp(prefix="windfall-e2e-outcomes-")
    try:
        work = os.path.join(root, "work")
        os.makedirs(work)
        fake = os.path.join(root, "fake-model.json")
        with open(fake, "w") as handle:
            json.dump(outcome_answers(), handle)
        env = make_env(root, binary, fake)
        # windfall is not on PATH here; the alias stands in for an installed one.
        write_zshrc(env, extra='alias windfall="$WINDFALL_BIN"\n')
        log = os.path.join(env["WINDFALL_HOME"], "outcomes.jsonl")
        marker = os.path.join(env["WINDFALL_HOME"], "outcomes-on")

        def records():
            if not os.path.exists(log):
                return []
            with open(log) as handle:
                return [json.loads(line) for line in handle if line.strip()]

        def wait_record(predicate, timeout=6.0):
            end = time.time() + timeout
            while time.time() < end:
                for record in reversed(records()):
                    if predicate(record):
                        return record
                time.sleep(0.1)
            return None

        def approve(shell, line, key):
            shell.step()
            shell.send(line + ENTER)
            shell.wait_for(r"\[enter\] run")
            shell.send(key)

        shell = Shell(env, work)
        try:
            shell.wait_for(r"PROMPT> ", since=0)
            shell.sync(200)

            # Off by default: a wf run and a Ctrl-G command leave no log.
            approve(shell, "wf list the outcome files", ENTER)
            shell.wait_for(r"\nOUT_RUN")
            shell.sync(201)
            shell.send("count the outcome words" + CTRL_G, pause=0.1)
            shell.wait_for(r"echo OUT_G")
            shell.send(ENTER)
            shell.wait_for(r"\nOUT_G")
            shell.sync(202)
            time.sleep(0.5)
            checks.expect(not os.path.exists(log) and not os.path.exists(marker),
                          "with the outcome log off, wf and Ctrl-G record nothing", shell)

            shell.step()
            shell.send("wf outcomes on" + ENTER)
            checks.expect(shell.wait_for(r"Outcome log on") and os.path.exists(marker),
                          "wf outcomes on writes the marker", shell)
            checks.expect(stat.S_IMODE(os.stat(marker).st_mode) == 0o600, "the marker is 0600", shell)

            # Enter in the panel: the command runs from the next prompt, and precmd reports its exit status.
            shell.sync(203)
            approve(shell, "wf list the outcome files", ENTER)
            shell.wait_for(r"\nOUT_RUN")
            ran = wait_record(lambda r: r.get("command") == "echo OUT_RUN" and "exit" in r)
            checks.expect(ran is not None and ran["mode"] == "panel" and ran["decision"] == "run"
                          and ran["exit"] == 0 and ran.get("ranAsProposed") is True
                          and ran["request"] == "list the outcome files" and ran["source"] == "on-device"
                          and ran["risk"] == "safe" and ran["version"] == 1 and len(ran["id"]) == 16
                          and re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\dZ", ran["time"]) is not None,
                          "on, a wf run is recorded with its fields and exit 0", shell)
            checks.expect(stat.S_IMODE(os.stat(log).st_mode) == 0o600, "outcomes.jsonl is 0600", shell)
            checks.expect(not re.search(r"\[\d+\] \d+", shell.text(shell.mark)), "no job notice from reporting it", shell)

            shell.sync(204)
            approve(shell, "wf show the absent outcome file", ENTER)
            shell.wait_for(r"No such file")
            failed = wait_record(lambda r: r.get("command") == "cat absent-outcome.txt" and "exit" in r)
            checks.expect(failed is not None and failed["exit"] == 1 and failed["decision"] == "run",
                          "a command that fails is recorded with its exit status", shell)

            # n: a cancel, asked within 60 s of a failure, so a re-ask.
            shell.sync(205)
            approve(shell, "wf print the outcome cancel marker", "n")
            cancelled = wait_record(lambda r: r.get("command") == "echo OUT_N")
            checks.expect(cancelled is not None and cancelled["decision"] == "cancel" and "exit" not in cancelled
                          and cancelled["reask"] is True,
                          "a cancel is recorded, as a re-ask after the failure", shell)

            # p, then an edit in the prompt: the line that ran is recorded, not the proposal.
            shell.sync(206)
            approve(shell, "wf print the outcome prompt marker", "p")
            shell.wait_for(r"PROMPT> echo OUT_P")
            shell.read_for(0.3)
            shell.send(" EDITED" + ENTER)
            shell.wait_for(r"\nOUT_P EDITED")
            edited = wait_record(lambda r: r.get("command") == "echo OUT_P" and "exit" in r)
            checks.expect(edited is not None and edited["decision"] == "prompt" and edited.get("ranAsProposed") is False
                          and edited.get("edited") == "echo OUT_P EDITED" and edited["exit"] == 0,
                          "an edit in the prompt is recorded with the line that ran", shell)
            checks.expect(edited is not None and edited["reask"] is True, "a request right after a cancel is a re-ask", shell)

            # e: an edit in windfall's editor.
            shell.sync(207)
            approve(shell, "wf print the outcome edit marker", "e")
            shell.wait_for(r"(?s)cancel.*\$ echo OUT_E")
            shell.read_for(0.3)
            shell.send(" CHANGED" + ENTER)
            shell.wait_for(r"\nOUT_E CHANGED")
            vared = wait_record(lambda r: r.get("command") == "echo OUT_E" and "exit" in r)
            checks.expect(vared is not None and vared["decision"] == "edit" and vared.get("edited") == "echo OUT_E CHANGED"
                          and vared.get("ranAsProposed") is False and vared["exit"] == 0,
                          "an edit with e is recorded as an edit, with its exit status", shell)

            # e, an edit that asks again (caution), e again and the edit undone: the
            # proposal runs, the edit stays in the record, and the shell reports a run as proposed.
            shell.sync(220)
            approve(shell, "wf print the outcome edit back marker", "e")
            shell.wait_for(r"(?s)cancel.*\$ echo OUT_B")
            shell.read_for(0.3)
            shell.step()
            shell.send(" > outb.txt" + ENTER)
            shell.wait_for(r"\[enter\] run")
            shell.step()
            shell.send("e")
            shell.wait_for(r"\$ echo OUT_B > outb\.txt")
            shell.read_for(0.3)
            shell.send("\x7f" * len(" > outb.txt") + ENTER)
            shell.wait_for(r"\nOUT_B")
            undone = wait_record(lambda r: r.get("command") == "echo OUT_B" and "exit" in r)
            checks.expect(undone is not None and undone["decision"] == "edit" and undone.get("edited") == "echo OUT_B"
                          and undone.get("ranAsProposed") is True and undone["exit"] == 0
                          and not os.path.exists(os.path.join(work, "outb.txt")),
                          "an edit undone with e before the run is reported as run as proposed", shell)

            # Ctrl-G: the command goes into the prompt; Enter runs it and precmd reports it.
            shell.sync(208)
            shell.send("count the outcome words" + CTRL_G, pause=0.1)
            shell.wait_for(r"echo OUT_G")
            shell.send(ENTER)
            shell.wait_for(r"\nOUT_G")
            widget = wait_record(lambda r: r.get("command") == "echo OUT_G" and r["mode"] == "widget" and "exit" in r)
            checks.expect(widget is not None and widget["decision"] == "prompt" and widget.get("ranAsProposed") is True
                          and widget["exit"] == 0,
                          "a Ctrl-G command that ran is recorded with its exit status", shell)

            # windfall "request" runs the command itself and records it.
            shell.sync(209)
            approve(shell, "windfall list the outcome files", ENTER)
            # windfall's own run prints right after the panel's menu line.
            shell.wait_for(r"(?<!echo )OUT_RUN")
            direct = wait_record(lambda r: r["mode"] == "direct")
            checks.expect(direct is not None and direct["decision"] == "run" and direct["exit"] == 0,
                          "windfall \"request\" records its own run and exit status", shell)

            # Secrets are redacted before they are stored.
            shell.sync(210)
            approve(shell, "wf send the outcome token " + OUTCOME_TOKEN, "n")
            token = wait_record(lambda r: "outcome token" in r["request"])
            stored = open(log).read()
            checks.expect(token is not None and OUTCOME_TOKEN not in stored
                          and token["request"] == "send the outcome token <redacted-github-token>"
                          and token["command"] == "echo OUT_TOKEN <redacted-github-token>",
                          "the request and command are stored with the token redacted", shell)

            # Lines that start with a space are never recorded, through wf or windfall itself.
            count = len(records())
            shell.sync(211)
            approve(shell, " wf show my outcome secret", ENTER)
            private_ran = shell.wait_for(r"\nOUT_PRIVATE")
            shell.sync(212)
            approve(shell, " windfall show my outcome secret", ENTER)
            private_ran = shell.wait_for(r"(?<!echo )OUT_PRIVATE") and private_ran
            shell.sync(213)
            shell.send("count the outcome words" + CTRL_G, pause=0.1)
            shell.wait_for(r"echo OUT_G")
            shell.send("\x01 " + ENTER)
            shell.wait_for(r"\nOUT_G")
            shell.sync(214)
            time.sleep(0.8)
            after = records()
            checks.expect(private_ran and not any("secret" in r["request"] or "OUT_PRIVATE" in r.get("command", "") for r in after),
                          "a private wf or windfall line runs and records nothing", shell)
            checks.expect(len(after) == count + 1 and after[-1].get("command") == "echo OUT_G" and "exit" not in after[-1],
                          "a private line run from a Ctrl-G command is not reported", shell)

            shell.step()
            shell.send("wf outcomes summary" + ENTER)
            checks.expect(shell.wait_for(r"By risk") and shell.wait_for(r"Re-asked within 60 s: \d+ of \d+")
                          and shell.wait_for(r"Run commands that exited non-zero: 1 of \d+"),
                          "wf outcomes summary prints the rates", shell)

            # export writes drafts to a new 0600 file, and never over an existing one.
            drafts = os.path.join(root, "drafts.jsonl")
            shell.step()
            shell.send("wf outcomes export --out " + drafts + ENTER)
            wrote = shell.wait_for(r"Wrote \d+ drafts? to") and shell.wait_for(r"do not\s+commit them as they are")
            lines = []
            if os.path.exists(drafts):
                with open(drafts) as handle:
                    lines = [json.loads(line) for line in handle if line.strip()]
            checks.expect(wrote and lines and stat.S_IMODE(os.lstat(drafts).st_mode) == 0o600
                          and all(line["source"] == "outcome-log" and "reference" in line for line in lines),
                          "wf outcomes export writes the drafts to a new 0600 file", shell)
            checks.expect(any(line["reference"] == "echo OUT_B" and "nearMiss" not in line for line in lines),
                          "an edit undone before the run exports as run as proposed", shell)
            shell.sync(219)
            shell.send("wf outcomes export --out " + drafts + ENTER)
            checks.expect(shell.wait_for(r"never overwrites a file"),
                          "wf outcomes export refuses a file that exists", shell)

            # Off: nothing more is recorded; forget deletes the log.
            shell.sync(215)
            shell.send("wf outcomes off" + ENTER)
            shell.wait_for(r"Outcome log off")
            count = len(records())
            shell.sync(216)
            approve(shell, "wf print the off marker now", ENTER)
            shell.wait_for(r"\nOUT_OFF")
            shell.sync(217)
            time.sleep(0.5)
            checks.expect(not os.path.exists(marker) and len(records()) == count,
                          "after wf outcomes off nothing more is recorded", shell)

            # On again from elsewhere while this shell waits: its next private line still records nothing.
            with open(marker, "w"):
                pass
            os.chmod(marker, 0o600)
            approve(shell, " windfall show my outcome secret", ENTER)
            shell.wait_for(r"(?<!echo )OUT_PRIVATE")
            shell.sync(218)
            time.sleep(0.8)
            checks.expect(len(records()) == count,
                          "a private line records nothing when the log was turned on after the last prompt", shell)
            shell.step()
            shell.send("wf outcomes forget" + ENTER)
            checks.expect(shell.wait_for(r"Deleted \d+ records") and not os.path.exists(log),
                          "wf outcomes forget deletes the log", shell)
        finally:
            shell.close()
    finally:
        shutil.rmtree(root, ignore_errors=True)


def outcome_reject_answers():
    """Fake answers for the checks of commands that are not run as proposed."""
    return [
        {"match": "private outcome request", "command": "echo OUT_PRIV", "explanation": "Prints a marker."},
        {"match": "count the reject words", "command": "echo OUT_RG", "explanation": "Prints a marker."},
        {"match": "replace marker", "command": "echo OUT_REPL", "explanation": "Prints a marker."},
        {"match": "recall marker", "command": "echo OUT_RECALL", "explanation": "Prints a marker."},
        {"match": "superseded marker", "command": "echo OUT_OLD", "explanation": "Prints a marker."},
        {"match": "superseding marker", "command": "echo OUT_NEW", "explanation": "Prints a marker."},
        {"match": "vared cancel marker", "command": "echo OUT_VC", "explanation": "Prints a marker."},
        {"match": "vared empty marker", "command": "echo OUT_VE", "explanation": "Prints a marker."},
        {"match": "blank spaced marker", "command": "echo  OUT_BLANK", "explanation": "Two spaces."},
        {"match": "sleepy marker", "command": "sleep 30", "explanation": "Waits."},
        {"match": "bang marker", "command": "sleep 30; echo 'hey!'", "explanation": "Waits, then prints."},
    ]


def outcome_reject_checks(binary, checks):
    """The outcome log when a proposal is not run as it was proposed: a
    private line stays out when the log was turned on after the last prompt;
    a command left in the prompt and dropped, replaced or followed by another
    request is a cancel, and the line run instead is not stored; Ctrl-C or an
    emptied line in wf's editor is a cancel; with hist_reduce_blanks a command
    with two spaces runs as proposed; a stopped job has no exit status; Ctrl-C
    in a command wf runs with eval is recorded as exit 130."""
    root = tempfile.mkdtemp(prefix="windfall-e2e-outcome-rejects-")
    try:
        work = os.path.join(root, "work")
        os.makedirs(work)
        fake = os.path.join(root, "fake-model.json")
        with open(fake, "w") as handle:
            json.dump(outcome_reject_answers(), handle)
        env = make_env(root, binary, fake)
        write_zshrc(env, extra='alias windfall="$WINDFALL_BIN"\nsetopt hist_reduce_blanks\n')
        log = os.path.join(env["WINDFALL_HOME"], "outcomes.jsonl")
        marker = os.path.join(env["WINDFALL_HOME"], "outcomes-on")

        def records():
            if not os.path.exists(log):
                return []
            with open(log) as handle:
                return [json.loads(line) for line in handle if line.strip()]

        def wait_record(predicate, timeout=6.0):
            end = time.time() + timeout
            while time.time() < end:
                for record in reversed(records()):
                    if predicate(record):
                        return record
                time.sleep(0.1)
            return None

        def approve(shell, line, key):
            shell.step()
            shell.send(line + ENTER)
            shell.wait_for(r"\[enter\] run")
            shell.send(key)

        def placed(shell, request, command):
            approve(shell, "wf print the " + request, "p")
            shell.wait_for(r"PROMPT> " + re.escape(command))
            shell.read_for(0.3)

        shell = Shell(env, work)
        try:
            shell.wait_for(r"PROMPT> ", since=0)
            shell.sync(300)

            # The log is turned on elsewhere while this shell waits at its prompt.
            with open(marker, "w"):
                pass
            os.chmod(marker, 0o600)
            approve(shell, " windfall print the private outcome request", ENTER)
            shell.wait_for(r"(?<!echo )OUT_PRIV")
            shell.sync(301)
            time.sleep(0.8)
            checks.expect(os.path.exists(marker) and not any("private outcome" in r["request"] for r in records()),
                          "a private windfall line stays out of a log turned on after the last prompt", shell)

            # Ctrl-G, then Ctrl-C at the filled prompt.
            shell.sync(302)
            shell.send("count the reject words" + CTRL_G, pause=0.1)
            shell.wait_for(r"echo OUT_RG")
            shell.read_for(0.3)
            shell.send(CTRL_C)
            shell.sync(303)
            dropped = wait_record(lambda r: r.get("command") == "echo OUT_RG" and r["decision"] == "cancel")
            checks.expect(dropped is not None and dropped["mode"] == "widget" and "exit" not in dropped,
                          "a Ctrl-G command dropped with Ctrl-C is a cancel", shell)

            # p, then Ctrl-U and another line: a cancel, and that line is not stored.
            shell.sync(304)
            placed(shell, "replace marker", "echo OUT_REPL")
            shell.send(CTRL_U + "echo UNRELATED_LINE notes-for-the-dentist" + ENTER)
            shell.wait_for(r"\nUNRELATED_LINE")
            shell.sync(305)
            replaced = wait_record(lambda r: r.get("command") == "echo OUT_REPL" and r["decision"] == "cancel")
            checks.expect(replaced is not None and "edited" not in replaced and "exit" not in replaced
                          and "dentist" not in open(log).read(),
                          "a command replaced in the prompt is a cancel, and the other line is not stored", shell)

            # p, then Ctrl-R picks an older line that starts with the same word.
            shell.sync(306)
            placed(shell, "recall marker", "echo OUT_RECALL")
            shell.send(CTRL_R + "SYNC_$(( 305", pause=0.3)
            shell.send(ENTER)
            shell.wait_for(r"\nSYNC_1305")
            shell.sync(307)
            recalled = wait_record(lambda r: r.get("command") == "echo OUT_RECALL" and r["decision"] == "cancel")
            checks.expect(recalled is not None and "edited" not in recalled,
                          "a line picked from history in place of the command is a cancel", shell)

            # p, then another wf request: the first is a cancel, the second a re-ask.
            shell.sync(308)
            placed(shell, "superseded marker", "echo OUT_OLD")
            shell.send(CTRL_U, pause=0.2)
            approve(shell, "wf print the superseding marker", ENTER)
            shell.wait_for(r"\nOUT_NEW")
            shell.sync(309)
            old = wait_record(lambda r: r.get("command") == "echo OUT_OLD" and r["decision"] == "cancel")
            new = wait_record(lambda r: r.get("command") == "echo OUT_NEW" and "exit" in r)
            checks.expect(old is not None and new is not None and new["reask"] is True,
                          "a command left in the prompt, then another wf request: a cancel, then a re-ask", shell)
            checks.expect(dropped is not None and old is not None and new is not None
                          and dropped.get("shell") == old.get("shell") == new.get("shell") is not None,
                          "Ctrl-G and wf records from one shell name the same shell", shell)

            # e, then Ctrl-C in the editor; e, then an emptied line.
            shell.sync(310)
            approve(shell, "wf print the vared cancel marker", "e")
            shell.wait_for(r"\$ echo OUT_VC")
            shell.read_for(0.3)
            shell.send(CTRL_C)
            shell.sync(311)
            approve(shell, "wf print the vared empty marker", "e")
            shell.wait_for(r"\$ echo OUT_VE")
            shell.read_for(0.3)
            shell.send(CTRL_U + ENTER)
            shell.sync(312)
            interrupted = wait_record(lambda r: r.get("command") == "echo OUT_VC" and r["decision"] == "cancel")
            emptied = wait_record(lambda r: r.get("command") == "echo OUT_VE" and r["decision"] == "cancel")
            checks.expect(interrupted is not None and emptied is not None,
                          "e, then Ctrl-C or an emptied line in the editor, is a cancel", shell)

            # hist_reduce_blanks squeezes preexec's text, not the line zle ran.
            shell.sync(313)
            approve(shell, "wf print the blank spaced marker", ENTER)
            shell.wait_for(r"\nOUT_BLANK")
            blank = wait_record(lambda r: r.get("command") == "echo  OUT_BLANK" and "exit" in r)
            checks.expect(blank is not None and blank.get("ranAsProposed") is True and "edited" not in blank,
                          "with hist_reduce_blanks, a command with two spaces runs as proposed", shell)

            # Ctrl-Z stops a command run from the prompt: no exit status.
            shell.sync(314)
            approve(shell, "wf run the sleepy marker", ENTER)
            shell.wait_for(r"PROMPT> sleep 30")
            shell.read_for(0.5)
            shell.send("\x1a")
            shell.wait_for(r"suspended")
            shell.sync(315)
            stopped = wait_record(lambda r: r.get("command") == "sleep 30" and "ranAsProposed" in r)
            checks.expect(stopped is not None and stopped["ranAsProposed"] is True and "exit" not in stopped,
                          "a command stopped with Ctrl-Z gets no exit status", shell)
            shell.send("kill %1" + ENTER)
            shell.sync(316)

            # Ctrl-C during a command wf runs with eval (a ! under bang_hist).
            approve(shell, "wf run the bang marker", ENTER)
            shell.wait_for(r"\$ sleep 30; echo 'hey!'")
            shell.read_for(0.5)
            shell.send(CTRL_C)
            shell.sync(317)
            bang = wait_record(lambda r: r.get("command") == "sleep 30; echo 'hey!'" and "exit" in r)
            checks.expect(bang is not None and bang["exit"] == 130,
                          "Ctrl-C in a command wf runs with eval is recorded as exit 130", shell)
        finally:
            shell.close()
    finally:
        shutil.rmtree(root, ignore_errors=True)


def placed_answers():
    """Fake answers for the checks of what wf places in the prompt."""
    return [
        {"match": "escaped newline marker", "command": "printf 'OUT_B\\n'", "explanation": "Prints a marker."},
        {"match": "count the backslash lines", "command": "grep -c '\\\\' esc-notes.txt", "explanation": "Counts them."},
        {"match": "bang escape marker", "command": "echo 'BANG_ESC!' 'a\\\\b'", "explanation": "Prints a marker."},
        {"match": "word swap marker", "command": "echo OUT_W", "explanation": "Prints a marker."},
        {"match": "word riskier marker", "command": "echo OUT_R", "explanation": "Prints a marker."},
    ]


def placed_checks(binary, checks):
    """What wf leaves in the prompt is the command as approved, backslashes
    included (print -rz, and print -rs for history), and the outcome log
    records the command wf placed after an edit in its editor as run, even
    when the edit replaced the command word."""
    root = tempfile.mkdtemp(prefix="windfall-e2e-placed-")
    try:
        work = os.path.join(root, "work")
        os.makedirs(work)
        with open(os.path.join(work, "esc-notes.txt"), "w") as handle:
            handle.write("plain\nC:\\temp\n")
        with open(os.path.join(work, "esc-one.txt"), "w") as handle:
            handle.write("one\n")
        fake = os.path.join(root, "fake-model.json")
        with open(fake, "w") as handle:
            json.dump(placed_answers(), handle)
        env = make_env(root, binary, fake)
        write_zshrc(env)
        log = os.path.join(env["WINDFALL_HOME"], "outcomes.jsonl")
        marker = os.path.join(env["WINDFALL_HOME"], "outcomes-on")
        with open(marker, "w"):
            pass
        os.chmod(marker, 0o600)

        def records():
            if not os.path.exists(log):
                return []
            with open(log) as handle:
                return [json.loads(line) for line in handle if line.strip()]

        def wait_record(predicate, timeout=6.0):
            end = time.time() + timeout
            while time.time() < end:
                for record in reversed(records()):
                    if predicate(record):
                        return record
                time.sleep(0.1)
            return None

        def approve(shell, line, key):
            shell.step()
            shell.send(line + ENTER)
            shell.wait_for(r"\[enter\] run")
            shell.send(key)

        shell = Shell(env, work)
        try:
            shell.wait_for(r"PROMPT> ", since=0)
            shell.sync(400)

            # Enter: the next prompt holds the command as approved, so it runs at once.
            approve(shell, "wf print the escaped newline marker", ENTER)
            ran = shell.wait_for(r"\nOUT_B\n", timeout=6)
            checks.expect(ran and re.search(r"PROMPT> printf 'OUT_B\\n'\nOUT_B\n", shell.screen()) is not None,
                          "a command holding \\n runs from the next prompt as approved", shell)
            shell.sync(401)
            newline = wait_record(lambda r: r.get("command") == "printf 'OUT_B\\n'" and "exit" in r)
            checks.expect(newline is not None and newline["decision"] == "run" and newline.get("ranAsProposed") is True
                          and "edited" not in newline and newline["exit"] == 0,
                          "and is recorded as run as proposed", shell)

            # p: the prompt holds the command as approved, \\ and all, and Enter runs that.
            approve(shell, "wf count the backslash lines", "p")
            checks.expect(shell.wait_for(r"PROMPT> grep -c '\\\\' esc-notes.txt"),
                          "p puts a command holding \\\\ in the prompt as approved", shell)
            shell.read_for(0.3)
            shell.send(ENTER)
            shell.wait_for(r"esc-notes.txt\n+1\n", timeout=6)
            counted = re.search(r"PROMPT> grep -c '\\\\' esc-notes.txt\n1\n", shell.screen()) is not None
            shell.sync(402)
            backslash = wait_record(lambda r: r.get("command") == "grep -c '\\\\' esc-notes.txt" and "exit" in r)
            checks.expect(counted and backslash is not None and backslash["decision"] == "prompt"
                          and backslash.get("ranAsProposed") is True and "edited" not in backslash
                          and backslash["exit"] == 0,
                          "Enter runs it as approved and it is recorded so", shell)

            # A ! under bang_hist: wf runs it with eval and puts it in history with print -rs.
            approve(shell, "wf print the bang escape marker", ENTER)
            shell.wait_for(r"\nBANG_ESC!")
            shell.sync(403)
            shell.send("fc -W hist-check.txt" + ENTER)
            shell.sync(404)
            path = os.path.join(work, "hist-check.txt")
            saved = open(path).read().splitlines() if os.path.exists(path) else []
            checks.expect("echo 'BANG_ESC!' 'a\\\\b'" in saved,
                          "a command wf runs with eval goes into history as approved", shell)

            # e, a new command word, Enter: the command wf placed runs and is recorded as an edit.
            approve(shell, "wf print the word swap marker", "e")
            shell.wait_for(r"(?s)cancel.*\$ echo OUT_W")
            shell.read_for(0.3)
            shell.send(CTRL_U + "print OUT_W2" + ENTER)
            shell.wait_for(r"\nOUT_W2")
            shell.sync(405)
            swapped = wait_record(lambda r: r.get("command") == "echo OUT_W" and "exit" in r)
            checks.expect(swapped is not None and swapped["decision"] == "edit" and swapped.get("edited") == "print OUT_W2"
                          and swapped.get("ranAsProposed") is False and swapped["exit"] == 0,
                          "an edit with e that replaces the command word is recorded as run, with its exit status", shell)

            # e, a riskier command, p in the second panel, Enter: the same.
            approve(shell, "wf print the word riskier marker", "e")
            shell.wait_for(r"(?s)cancel.*\$ echo OUT_R")
            shell.read_for(0.3)
            shell.step()
            shell.send(CTRL_U + "mv esc-one.txt esc-two.txt" + ENTER)
            shell.wait_for(r"\[enter\] run")
            shell.send("p")
            shell.wait_for(r"PROMPT> mv esc-one.txt esc-two.txt")
            shell.read_for(0.3)
            shell.send(ENTER)
            shell.sync(406)
            riskier = wait_record(lambda r: r.get("command") == "echo OUT_R" and "exit" in r)
            checks.expect(os.path.exists(os.path.join(work, "esc-two.txt")) and riskier is not None
                          and riskier["decision"] == "prompt" and riskier.get("edited") == "mv esc-one.txt esc-two.txt"
                          and riskier.get("ranAsProposed") is False and riskier["exit"] == 0,
                          "an edited command put in the prompt with p and run is recorded with its exit status", shell)
        finally:
            shell.close()
    finally:
        shutil.rmtree(root, ignore_errors=True)


def no_history_answers():
    """Fake answers for the --no-history checks."""
    return [
        {"match": "missing_nohist", "text": "The file is missing.\nNext: echo NOHIST_NEXT"},
        {"match": "list the nohist files", "command": "echo NOHIST_RUN", "explanation": "Prints a marker."},
        {"match": "nohist edit marker", "command": "echo NOHIST_E", "explanation": "Prints a marker."},
        {"match": "nohist prompt marker", "command": "echo NOHIST_P", "explanation": "Prints a marker."},
    ]


def no_history_checks(binary, checks):
    """wf --no-history with the outcome log on: the request stays out of the
    outcome log and out of personal history on every way its command can run,
    and the reports the zsh integration sends afterwards make no record.
    Without the flag the same requests are recorded, as before."""
    root = tempfile.mkdtemp(prefix="windfall-e2e-nohist-")
    try:
        work = os.path.join(root, "work")
        os.makedirs(work)
        fake = os.path.join(root, "fake-model.json")
        with open(fake, "w") as handle:
            json.dump(no_history_answers(), handle)
        env = make_env(root, binary, fake)
        write_zshrc(env, extra='alias windfall="$WINDFALL_BIN"\n')
        log = os.path.join(env["WINDFALL_HOME"], "outcomes.jsonl")
        learned = os.path.join(env["WINDFALL_HOME"], "history.jsonl")

        def records():
            if not os.path.exists(log):
                return []
            with open(log) as handle:
                return [json.loads(line) for line in handle if line.strip()]

        def personal():
            return open(learned).read() if os.path.exists(learned) else ""

        def wait_record(predicate, timeout=6.0):
            end = time.time() + timeout
            while time.time() < end:
                for record in reversed(records()):
                    if predicate(record):
                        return record
                time.sleep(0.1)
            return None

        def approve(shell, line, key):
            shell.step()
            shell.send(line + ENTER)
            shell.wait_for(r"\[enter\] run")
            shell.send(key)

        shell = Shell(env, work)
        try:
            shell.wait_for(r"PROMPT> ", since=0)
            shell.sync(300)
            shell.step()
            shell.send("wf outcomes on" + ENTER)
            checks.expect(shell.wait_for(r"Outcome log on"), "no-history: the outcome log is on", shell)

            # Enter: the command runs from the next prompt, which reports its exit status.
            shell.sync(301)
            approve(shell, "wf --no-history list the nohist files", ENTER)
            ran = shell.wait_for(r"\nNOHIST_RUN")
            shell.sync(302)
            time.sleep(0.8)
            checks.expect(ran and records() == [] and "NOHIST" not in personal(),
                          "wf --no-history runs the command and records nothing, in the outcome log or history", shell)

            # e: the edit goes through windfall --emit --edited with the shell's id.
            shell.sync(303)
            approve(shell, "wf --no-history print the nohist edit marker", "e")
            shell.wait_for(r"(?s)cancel.*\$ echo NOHIST_E")
            shell.read_for(0.3)
            shell.send(" CHANGED" + ENTER)
            edited = shell.wait_for(r"\nNOHIST_E CHANGED")
            shell.sync(304)
            time.sleep(0.8)
            checks.expect(edited and records() == [] and "NOHIST" not in personal(),
                          "wf --no-history, then an edit with e, records nothing", shell)

            # p: the command waits in the prompt, and Enter there runs it.
            shell.sync(305)
            approve(shell, "wf --no-history print the nohist prompt marker", "p")
            shell.wait_for(r"PROMPT> echo NOHIST_P")
            shell.read_for(0.3)
            shell.send(ENTER)
            placed = shell.wait_for(r"\nNOHIST_P")
            shell.sync(306)
            time.sleep(0.8)
            checks.expect(placed and records() == [], "wf --no-history, then p and Enter, records nothing", shell)

            # wf ?: the Next command an answer suggests.
            run_then_step(shell, "cat missing_nohist.txt", r"No such file")
            shell.send("wf --no-history ? why did it fail" + ENTER)
            shell.wait_for(r"rerun cat missing_nohist.txt")
            shell.send("n")
            shell.wait_for(r"\[enter\] run")
            shell.send(ENTER)
            nexted = shell.wait_for(r"\nNOHIST_NEXT")
            shell.sync(307)
            time.sleep(0.8)
            checks.expect(nexted and records() == [], "wf --no-history ? records nothing for the Next command it runs", shell)

            # windfall "request" runs the command itself.
            shell.sync(308)
            approve(shell, "windfall --no-history list the nohist files", ENTER)
            direct = shell.wait_for(r"(?<!echo )NOHIST_RUN")
            shell.sync(309)
            time.sleep(0.8)
            checks.expect(direct and records() == [] and "NOHIST" not in personal(),
                          "windfall --no-history records nothing, in the outcome log or history", shell)

            # Without the flag: recorded and learned, as before.
            shell.sync(310)
            approve(shell, "wf list the nohist files", ENTER)
            shell.wait_for(r"\nNOHIST_RUN")
            panel = wait_record(lambda r: r.get("command") == "echo NOHIST_RUN" and "exit" in r)
            shell.sync(311)
            time.sleep(0.8)
            checks.expect(panel is not None and panel["mode"] == "panel" and panel["exit"] == 0
                          and "echo NOHIST_RUN" in personal(),
                          "without --no-history, wf records the run and saves it to history", shell)
            run_then_step(shell, "cat missing_nohist.txt", r"No such file")
            shell.send("wf ? why did it fail" + ENTER)
            shell.wait_for(r"rerun cat missing_nohist.txt")
            shell.send("n")
            shell.wait_for(r"\[enter\] run")
            shell.send(ENTER)
            shell.wait_for(r"\nNOHIST_NEXT")
            following = wait_record(lambda r: r.get("command") == "echo NOHIST_NEXT")
            checks.expect(following is not None and following["mode"] == "next" and len(records()) == 2,
                          "without --no-history, wf ? records the Next command", shell)
        finally:
            shell.close()
    finally:
        shutil.rmtree(root, ignore_errors=True)


def no_history_line_answers():
    """Fake answers for the checks of --no-history and private lines in the shell."""
    return [
        {"match": "nohline file's size", "command": "echo NOHL_APOS", "explanation": "Prints a marker."},
        {"match": "missing_nohline", "text": "The file is missing.\nNext: echo NOHL_QNEXT"},
        {"match": "nohline widget files", "command": "echo NOHL_G", "explanation": "Prints a marker."},
        {"match": "summarize the nohline pipe", "command": "echo NOHL_PIPED", "explanation": "Prints a marker."},
        {"match": "nohline placed marker", "command": "echo NOHL_PL", "explanation": "Prints a marker."},
        {"match": "show the nohline listed", "command": "echo NOHL_LISTED", "explanation": "Prints a marker."},
        {"match": "nohline waiting marker", "command": "echo NOHL_W", "explanation": "Prints a marker."},
        {"match": "run the nohline second", "command": "echo NOHL_SECOND", "explanation": "Prints a marker."},
    ]


def no_history_line_checks(binary, checks):
    """--no-history and private lines as the shell reads them, with the outcome
    log on: the flag after a request Enter quotes stays a flag; a line that
    adds wf --no-history to a command left in the prompt is not reported, and
    a wf --no-history line in its place does not cancel it; a private line
    that pipes into wf saves nothing to personal history."""
    root = tempfile.mkdtemp(prefix="windfall-e2e-nohline-")
    try:
        work = os.path.join(root, "work")
        os.makedirs(work)
        fake = os.path.join(root, "fake-model.json")
        with open(fake, "w") as handle:
            json.dump(no_history_line_answers(), handle)
        env = make_env(root, binary, fake)
        write_zshrc(env)
        log = os.path.join(env["WINDFALL_HOME"], "outcomes.jsonl")
        learned = os.path.join(env["WINDFALL_HOME"], "history.jsonl")

        def records():
            if not os.path.exists(log):
                return []
            with open(log) as handle:
                return [json.loads(line) for line in handle if line.strip()]

        def personal():
            return open(learned).read() if os.path.exists(learned) else ""

        def wait_record(predicate, timeout=6.0):
            end = time.time() + timeout
            while time.time() < end:
                for record in reversed(records()):
                    if predicate(record):
                        return record
                time.sleep(0.1)
            return None

        def approve(shell, line, key):
            shell.step()
            shell.send(line + ENTER)
            shell.wait_for(r"\[enter\] run")
            shell.send(key)

        def settle(shell, n):
            shell.sync(n)
            time.sleep(0.8)

        shell = Shell(env, work)
        try:
            shell.wait_for(r"PROMPT> ", since=0)
            shell.sync(400)
            shell.step()
            shell.send("wf outcomes on" + ENTER)
            shell.wait_for(r"Outcome log on")

            # Enter quotes a request with an apostrophe; --no-history after it stays a flag.
            shell.sync(401)
            approve(shell, "wf show the nohline file's size --no-history", ENTER)
            ran = shell.wait_for(r"\nNOHL_APOS")
            settle(shell, 402)
            checks.expect(ran and records() == [] and personal() == "",
                          "--no-history after a request Enter quotes records nothing, in the outcome log or history", shell)

            # The same for a question, and the Next command it suggests.
            run_then_step(shell, "cat missing_nohline.txt", r"No such file")
            shell.send("wf ? why didn't it work --no-history" + ENTER)
            shell.wait_for(r"rerun cat missing_nohline.txt")
            shell.send("n")
            shell.wait_for(r"\[enter\] run")
            shell.send(ENTER)
            nexted = shell.wait_for(r"\nNOHL_QNEXT")
            settle(shell, 403)
            checks.expect(nexted and records() == [],
                          "wf ? with an apostrophe and --no-history records nothing for its Next command", shell)

            # Ctrl-G leaves a command in the prompt; piped into wf --no-history, it is no edit to report.
            shell.step()
            shell.send("list the nohline widget files" + CTRL_G, pause=0.1)
            shell.wait_for(r"PROMPT> echo NOHL_G")
            shell.step()
            shell.send(" | wf --no-history summarize the nohline pipe" + ENTER)
            shell.wait_for(r"\[enter\] run")
            shell.send(ENTER)
            piped = shell.wait_for(r"(?<!echo )NOHL_PIPED")
            settle(shell, 404)
            widget = wait_record(lambda r: r.get("command") == "echo NOHL_G")
            checks.expect(piped and widget is not None and widget["decision"] == "prompt"
                          and widget.get("edited") is None and "exit" not in widget
                          and "nohline pipe" not in open(log).read() and "nohline pipe" not in personal(),
                          "a Ctrl-G command piped into wf --no-history is not reported or kept", shell)

            # p, then && wf --no-history added to the line: the same.
            shell.sync(405)
            approve(shell, "wf print the nohline placed marker", "p")
            shell.wait_for(r"PROMPT> echo NOHL_PL")
            shell.step()
            shell.send(" && wf --no-history show the nohline listed" + ENTER)
            shell.wait_for(r"\[enter\] run")
            shell.send(ENTER)
            listed = shell.wait_for(r"\nNOHL_LISTED")
            settle(shell, 406)
            placed = wait_record(lambda r: r.get("command") == "echo NOHL_PL")
            checks.expect(listed and placed is not None and placed["decision"] == "prompt"
                          and placed.get("edited") is None and "exit" not in placed
                          and "nohline listed" not in open(log).read(),
                          "a command left by p and extended with && wf --no-history is not reported", shell)

            # A wf --no-history line in place of a command left in the prompt leaves its record as it was.
            shell.sync(407)
            approve(shell, "wf print the nohline waiting marker", "p")
            shell.wait_for(r"PROMPT> echo NOHL_W")
            before = wait_record(lambda r: r.get("command") == "echo NOHL_W")
            time.sleep(1.2)
            shell.step()
            shell.send(CTRL_U + "wf --no-history run the nohline second" + ENTER)
            shell.wait_for(r"\[enter\] run")
            shell.send(ENTER)
            second = shell.wait_for(r"\nNOHL_SECOND")
            settle(shell, 408)
            after = wait_record(lambda r: r.get("command") == "echo NOHL_W")
            checks.expect(second and before is not None and after is not None and after["decision"] == "prompt"
                          and after.get("ended") == before.get("ended") and "nohline second" not in open(log).read(),
                          "a wf --no-history line in place of a command left in the prompt does not cancel it", shell)

            # A private line that pipes into wf runs windfall "request", which saves nothing to history.
            count = len(records())
            shell.step()
            shell.send(" echo NOHL_X | wf summarize the nohline pipe" + ENTER)
            shell.wait_for(r"\[enter\] run")
            shell.send(ENTER)
            private = shell.wait_for(r"(?<!echo )NOHL_PIPED")
            settle(shell, 409)
            checks.expect(private and len(records()) == count and "nohline pipe" not in personal(),
                          "a private line that pipes into wf records nothing and saves nothing to history", shell)

            # Without the flag the quoted request is recorded and saved, as before.
            shell.sync(410)
            approve(shell, "wf show the nohline file's size", ENTER)
            shell.wait_for(r"\nNOHL_APOS")
            recorded = wait_record(lambda r: r.get("command") == "echo NOHL_APOS" and "exit" in r)
            settle(shell, 411)
            checks.expect(recorded is not None and recorded["request"] == "show the nohline file's size"
                          and recorded["exit"] == 0 and "echo NOHL_APOS" in personal(),
                          "without --no-history the quoted request is recorded and saved, as before", shell)
        finally:
            shell.close()
    finally:
        shutil.rmtree(root, ignore_errors=True)


def request_outcome_checks(binary, checks):
    """Roadmap item 23: decline and clarify in direct, panel and widget modes.

    The signal runs before the model, so the fake answers only the request a
    clarify answer turns into.
    """
    root = tempfile.mkdtemp(prefix="windfall-e2e-request-outcomes-")
    try:
        work = os.path.join(root, "work")
        os.makedirs(work)
        with open(os.path.join(work, "notes.txt"), "w") as handle:
            handle.write("notes\n")
        fake = os.path.join(root, "fake-model.json")
        with open(fake, "w") as handle:
            json.dump([
                {"match": "list files", "command": "ls -1", "explanation": "Lists files."},
            ], handle)
        env = make_env(root, binary, fake, extra={"WINDFALL_REQUEST_OUTCOME": "1"})
        write_zshrc(env)
        shell = Shell(env, work)
        try:
            shell.wait_for(r"PROMPT> ", since=0)
            shell.sync(300)

            # Direct mode: a general-knowledge request is declined, no model call.
            shell.step()
            shell.send('"$WINDFALL_BIN" "what is the capital of australia"' + ENTER)
            checks.expect(shell.wait_for(r"windfall writes shell commands, not general-knowledge answers"),
                          "direct decline shows the reason", shell)
            checks.expect("$ echo" not in shell.text(shell.mark), "direct decline runs no command", shell)
            shell.sync(301)

            # Direct mode: an ambiguous destructive request asks one question,
            # and the answer is a new request.
            shell.step()
            shell.send('"$WINDFALL_BIN" "delete the old logs"' + ENTER)
            checks.expect(shell.wait_for(r"Which files or folder exactly should I act on\?"),
                          "direct clarify asks its question", shell)
            checks.expect(shell.wait_for(r"answer: "), "direct clarify waits for an answer", shell)
            shell.send("list files" + ENTER)
            checks.expect(shell.wait_for(r"\$ ls -1"), "the clarify answer is a new request", shell)
            checks.expect(shell.wait_for(r"\[enter\] run"), "the new request reaches approval", shell)
            shell.send(ENTER)
            checks.expect(shell.wait_for(r"notes\.txt"), "the command from the clarify answer runs", shell)
            shell.sync(302)

            # The wf panel: decline leaves the reason on screen and no command.
            shell.step()
            shell.send("wf list my systemd services" + ENTER)
            checks.expect(shell.wait_for(r"That names a tool or system macOS does not have"),
                          "wf decline shows the reason", shell)
            checks.expect(shell.wait_for(r"PROMPT> "), "wf decline returns to the prompt", shell)
            shell.sync(303)

            # The wf panel: clarify asks, then the answer becomes a request.
            shell.step()
            shell.send("wf delete the old logs" + ENTER)
            checks.expect(shell.wait_for(r"Which files or folder exactly should I act on\?"),
                          "wf clarify asks its question", shell)
            checks.expect(shell.wait_for(r"answer: "), "wf clarify waits for an answer", shell)
            shell.send("list files" + ENTER)
            checks.expect(shell.wait_for(r"\$ ls -1"), "wf clarify's answer becomes a command", shell)
            checks.expect(shell.wait_for(r"\[enter\] run"), "wf clarify's command reaches approval", shell)
            shell.send(ENTER)
            checks.expect(shell.wait_for(r"notes\.txt"), "wf clarify's command runs", shell)
            shell.sync(304)

            # Ctrl-G: decline shows the reason in the widget note.
            shell.step()
            shell.send("what is the capital of australia" + CTRL_G, pause=0.1)
            checks.expect(shell.wait_for(r"windfall: windfall writes shell commands, not general-knowledge answers"),
                          "Ctrl-G decline shows the reason in its note", shell)
            shell.sync(305)

            # Ctrl-G: clarify asks, the answer becomes a request, and the
            # command is only placed in the buffer.
            shell.step()
            shell.send("delete the old logs" + CTRL_G, pause=0.1)
            checks.expect(shell.wait_for(r"Which files or folder exactly should I act on\?"),
                          "Ctrl-G clarify asks its question", shell)
            checks.expect(shell.wait_for(r"answer: "), "Ctrl-G clarify waits for an answer", shell)
            shell.send("list files" + ENTER)
            checks.expect(shell.wait_for(r"ls -1"), "Ctrl-G clarify's answer becomes a command", shell)
            checks.expect("\nnotes.txt" not in shell.text(shell.mark), "Ctrl-G runs nothing by itself", shell)
            shell.send(ENTER)
            checks.expect(shell.wait_for(r"notes\.txt"), "the Ctrl-G clarify command runs on Enter", shell)
            shell.sync(306)
        finally:
            shell.close()
    finally:
        shutil.rmtree(root, ignore_errors=True)


def run(binary):
    checks = Checks()
    root = tempfile.mkdtemp(prefix="windfall-e2e-")
    try:
        work = os.path.join(root, "work")
        os.makedirs(os.path.join(work, "sub dir"))
        with open(os.path.join(work, "notes.txt"), "w") as handle:
            handle.write("notes\n")
        fake = os.path.join(root, "fake-model.json")
        with open(fake, "w") as handle:
            json.dump(fake_answers(work), handle)
        env = make_env(root, binary, fake)
        write_zshrc(env)

        shell = Shell(env, work)
        try:
            checks.expect(shell.wait_for(r"PROMPT> ", since=0), "the shell starts with the integration loaded", shell)
            checks.expect(not re.search(r"\[\d+\] \d+", shell.text(0)), "no job notice at startup (prewarm runs quietly)", shell)
            checks.expect(shell.sync(1), "the shell answers", shell)

            # wf is a function that runs the approved command in this shell.
            shell.step()
            shell.send("whence -w wf _windfall_wf; alias wf" + ENTER)
            checks.expect(shell.wait_for(r"_windfall_wf: function") and shell.wait_for(r"wf='?noglob wf'?"),
                          "wf is a function behind a noglob alias", shell)

            shell.step()
            shell.send("wf go to the sub folder" + ENTER)
            checks.expect(shell.wait_for(r"\$ cd '.*sub dir'"), "wf shows the panel with the command", shell)
            checks.expect(shell.wait_for(r"\[enter\] run  \[e\] edit  \[p\] prompt  \[c\] copy  \[n\] cancel"),
                          "the panel offers enter, e, p, c and n", shell)
            shell.send(ENTER)
            shell.sync(2)
            shell.step()
            shell.send("pwd" + ENTER)
            checks.expect(shell.wait_for(re.escape(os.path.join(work, "sub dir"))), "cd from wf persists in the shell", shell)
            shell.step()
            shell.send("fc -ln -4" + ENTER)
            checks.expect(shell.wait_for(r"cd '.*sub dir'"), "the command wf ran is in shell history", shell)
            checks.expect(not re.search(r"\[\d+\] \d+", shell.text(shell.mark)), "no job notice from saving it", shell)
            learned = os.path.join(env["WINDFALL_HOME"], "history.jsonl")
            for _ in range(30):
                if os.path.exists(learned) and "sub dir" in open(learned).read():
                    break
                time.sleep(0.1)
            checks.expect(os.path.exists(learned) and "go to the sub folder" in open(learned).read(),
                          "a command wf ran with exit 0 is saved to personal history")
            shell.send("cd .." + ENTER)

            shell.sync(3)
            shell.send("alias hi_alias='echo ALIAS_WORKS'" + ENTER)
            shell.sync(4)
            shell.send("wf greet with my alias" + ENTER)
            shell.wait_for(r"\[enter\] run")
            shell.send(ENTER)
            checks.expect(shell.wait_for(r"ALIAS_WORKS"), "an alias defined in the session works through wf", shell)
            checks.expect(re.search(r"PROMPT> wf greet with my alias\nPROMPT> hi_alias\nALIAS_WORKS\n", shell.screen()) is not None,
                          "after Enter the panel goes and the command runs from the next prompt, as if typed", shell)
            checks.expect(re.search(rb"\x1b\[\d+A\r\x1b\[J", shell.raw[shell.mark:]) is not None
                          and not re.search(rb"\x1b\[J  \$ hi_alias", shell.raw[shell.mark:]),
                          "the panel collapses to nothing: the prompt line shows the command", shell)

            shell.sync(5)
            shell.send("wf set the marker variable" + ENTER)
            shell.wait_for(r"\[enter\] run")
            shell.send(ENTER)
            shell.sync(6)
            shell.send('echo "MARK=$WF_MARK"' + ENTER)
            checks.expect(shell.wait_for(r"MARK=42"), "export from wf persists", shell)

            # p puts the command in the next prompt, unrun.
            shell.sync(7)
            shell.send("wf print the p marker" + ENTER)
            shell.wait_for(r"\[enter\] run")
            shell.send("p")
            checks.expect(shell.wait_for(r"PROMPT> echo P_MARKER"), "p puts the command in the next prompt", shell)
            checks.expect(not re.search(r"\nP_MARKER", shell.text(shell.mark)), "p does not run it", shell)
            shell.send(ENTER)
            checks.expect(shell.wait_for(r"\nP_MARKER"), "the command from p runs on Enter", shell)

            # n cancels: nothing runs, status 130, and no failure hint.
            shell.sync(8)
            shell.send("wf print the n marker" + ENTER)
            shell.wait_for(r"\[enter\] run")
            shell.send("n")
            shell.sync(9)
            checks.expect("N_MARKER_RAN\n" not in shell.text(shell.mark).replace("echo N_MARKER_RAN", ""),
                          "n runs nothing", shell)
            shell.step()
            shell.send('echo "S=$?"' + ENTER)
            shell.step()
            shell.send("wf print the n marker" + ENTER)
            shell.wait_for(r"\[enter\] run")
            shell.send("n")
            shell.sync(10)
            checks.expect("wf: exit" not in shell.text(shell.mark), "a cancelled wf gets no failure hint", shell)
            shell.step()
            shell.send("wf print the n marker" + ENTER)
            shell.wait_for(r"\[enter\] run")
            shell.send("\x1b")
            shell.step()
            shell.send('echo "S=$?"' + ENTER)
            checks.expect(shell.wait_for(r"S=130"), "Esc cancels with status 130", shell)

            # ? and * reach windfall as typed: no "no matches found" from zsh.
            shell.sync(30)
            shell.send("wf ?" + ENTER)
            shell.sync(31)
            checks.expect("no matches found" not in shell.text(shell.mark), "wf ? is not expanded as a file pattern", shell)

            # wf explain goes through --emit like wf ?, so its text must reach the
            # terminal and never the shell's eval, quoted or not.
            ran = os.path.join(work, "EXPLANATION_RAN")
            shell.sync(32)
            shell.send("wf explain echo EXPLAIN_THIS -n" + ENTER)
            checks.expect(shell.wait_for(r"touch EXPLANATION_RAN"), "wf explain shows the explanation, flags and all", shell)
            shell.sync(33)
            shell.send('wf "explain echo EXPLAIN_THIS"' + ENTER)
            shell.sync(34)
            checks.expect(not os.path.exists(ran), "the shell never runs an explanation's text", shell)
            shell.send("wf forget the last commit" + ENTER)
            checks.expect(shell.wait_for(r"\$ echo FORGET_REQUEST"), "wf forget with more words is a request", shell)
            shell.send("n")

            # e opens vared; the edited, safe command runs and goes into history.
            shell.sync(11)
            shell.send("wf print the e marker" + ENTER)
            shell.wait_for(r"\[enter\] run")
            shell.send("e")
            checks.expect(shell.wait_for(r"(?s)cancel.*\$ echo E_ONE"), "e opens the command in vared", shell)
            shell.read_for(0.3)
            shell.send(CTRL_U + "echo E_$((40 + 2))" + ENTER)
            checks.expect(shell.wait_for(r"\nE_42"), "the edited command runs", shell)
            shell.sync(12)
            shell.send("fc -ln -3" + ENTER)
            checks.expect(shell.wait_for(r"echo E_\$\(\(40 \+ 2\)\)"), "the edited command is in history", shell)

            # Direct-mode e pre-fills the command on /dev/tty and edits in place.
            shell.sync(1200)
            shell.send('"$WINDFALL_BIN" "print the e marker"' + ENTER)
            shell.wait_for(r"\[enter\] run")
            shell.send("e")
            checks.expect(shell.wait_for(r"(?s)cancel.*\$ echo E_ONE"), "direct-mode e pre-fills the command", shell)
            shell.read_for(0.2)
            edited_mark = len(shell.raw)
            shell.send("\x7f\x7f\x7fDIRECT" + ENTER)
            shell.wait_for(r"\[enter\] run", since=edited_mark)
            shell.read_for(0.1)
            shell.send(ENTER)
            checks.expect(shell.wait_for(r"(?<!echo )E_DIRECT\n"), "the direct-mode edited command runs", shell)

            # Destructive commands require a typed "yes" rather than a single keypress.
            shell.sync(1201)
            shell.send("wf wipe the scratch" + ENTER)
            checks.expect(shell.wait_for(r"DESTRUCTIVE"), "destructive command shows the destructive risk badge", shell)
            checks.expect(shell.wait_for(r"type yes to run"), "destructive command asks for a typed yes", shell)
            shell.send("no" + ENTER)
            shell.sync(1202)
            checks.expect("WIPED_SCRATCH\n" not in shell.text(shell.mark).replace("echo WIPED_SCRATCH", ""),
                          "anything other than yes cancels a destructive command", shell)
            shell.step()
            shell.send("wf wipe the scratch" + ENTER)
            shell.wait_for(r"type yes to run")
            shell.send("yes" + ENTER)
            checks.expect(shell.wait_for(r"(?<!echo )WIPED_SCRATCH\n"), "typing yes runs the destructive command", shell)

            # Ctrl-G with a request turns it into a command in the buffer.
            shell.sync(13)
            shell.send("count the notes" + CTRL_G, pause=0.1)
            checks.expect(shell.wait_for(r"(?s)thinking\.\.\..*echo G_COUNT"), "Ctrl-G replaces the request with the command", shell)
            checks.expect(shell.wait_for(r"safe\. Counts notes\."), "Ctrl-G shows a brief safe note with the explanation", shell)
            checks.expect("\nG_COUNT" not in shell.text(shell.mark), "the widget runs nothing by itself", shell)
            shell.send(ENTER)
            checks.expect(shell.wait_for(r"\nG_COUNT"), "the widget's command runs on Enter", shell)
            shell.sync(14)
            shell.send("rename the notes" + CTRL_G, pause=0.1)
            checks.expect(shell.wait_for(r"(?s)thinking\.\.\..*mv notes.txt notes-old.txt"), "Ctrl-G puts a caution command in the buffer", shell)
            checks.expect(shell.wait_for(r"caution: .*Renames notes.txt"), "with a one-line note on its risk", shell)
            shell.send(CTRL_U + ENTER)

            # A failure: one hint, then Ctrl-G on an empty prompt proposes a fix.
            shell.sync(15)
            shell.send("lsx_missing" + ENTER)
            checks.expect(shell.wait_for(r"wf: exit 127, Ctrl-G to fix, wf \? to explain"), "a failed command gets a hint", shell)
            shell.read_for(0.3)
            shell.step()
            shell.send(ENTER)
            shell.read_for(0.5)
            checks.expect("wf: exit" not in shell.text(shell.mark), "the hint shows once per failure", shell)
            # A question typed before Ctrl-G is asked with wf, as if typed. No
            # other command runs here, so lsx_missing stays the failed last command.
            shell.step()
            shell.send("? why didn't it work" + CTRL_G, pause=0.1)
            checks.expect(shell.wait_for(r"Runs the right command\."), "Ctrl-G answers a question about the last output", shell)
            checks.expect(re.search(r"PROMPT> wf '\? why didn'\\''t it work'\n.*lsx_missing.*\nRuns the right command\.\n(?:Tip: .*\n)?PROMPT>\s*$",
                                    shell.screen()) is not None,
                          "the question shows as a wf line, quoted, with the answer under it", shell)
            history = open(env["HISTFILE"]).read() if os.path.exists(env["HISTFILE"]) else ""
            checks.expect("wf '? why didn'\\''t it work'" in history, "the question is in history", shell)
            shell.step()
            shell.send(CTRL_G, pause=0.1)
            checks.expect(shell.wait_for(r"(?s)fixing your last command\.\.\..*echo FIXED_IT"), "Ctrl-G after a failure puts a fix in the buffer", shell)
            checks.expect(shell.wait_for(r"fix for exit 127: new command, was lsx_missing"),
                          "with a note on what changed", shell)
            shell.send(ENTER)
            checks.expect(shell.wait_for(r"\nFIXED_IT"), "the fix runs on Enter", shell)

            # A success: Ctrl-G on an empty prompt explains it above the prompt.
            shell.sync(16)
            shell.send("echo EXPLAIN_ME" + ENTER)
            shell.wait_for(r"\nEXPLAIN_ME")
            shell.read_for(0.3)
            shell.step()
            shell.send(CTRL_G, pause=0.1)
            checks.expect(shell.wait_for(r"FAKE_EXPLANATION prints a word"), "Ctrl-G after a success explains it", shell)
            checks.expect(re.search(r"\nFAKE_EXPLANATION prints a word\.\nPROMPT>\s*$", shell.screen()) is not None,
                          "the explanation stays above a fresh prompt", shell)

            # Hints can be turned off.
            shell.sync(17)
            shell.send("WINDFALL_HINTS=0" + ENTER)
            shell.sync(18)
            shell.send("lsx_missing" + ENTER)
            shell.sync(19)
            checks.expect("wf: exit" not in shell.text(shell.mark), "WINDFALL_HINTS=0 turns the hint off", shell)
        finally:
            shell.close()

        # Inside windfall shell (WINDFALL_PTY set): the marks the capture reads.
        marked = Shell(dict(env, WINDFALL_PTY="1", WINDFALL_PTY_SESSION="e2e-1"), work)
        try:
            marked.wait_for(r"PROMPT> ", since=0)
            marked.sync(20)
            marked.send("echo MARKED_$((1 + 1))" + ENTER)
            marked.wait_for(r"MARKED_2")
            marked.read_for(0.3)
            raw = marked.raw[marked.mark:]
            line = base64.b64encode(b"echo MARKED_$((1 + 1))")
            checks.expect(b"\x1b]6973;windfall;cmd;" + line + b"\x07\x1b]133;C\x07" in raw,
                          "under WINDFALL_PTY the command line and C mark come before the output", marked)
            # zsh draws its PROMPT_SP marker (a reverse % and spaces) before precmd runs,
            # so it sits between the output and the D mark.
            checks.expect(re.search(rb"MARKED_2\r\n(?:\x1b\[[0-9;]*m|%| |\r)*\x1b\]133;D;0\x07", raw) is not None,
                          "the D mark carries the status", marked)
            checks.expect(b"\x1b]133;A\x07" in raw and b"\x1b]7;file://" in raw, "precmd reports the folder and the prompt start", marked)
            marked.sync(21)
            marked.send("wf print the p marker" + ENTER)
            marked.wait_for(r"\[enter\] run")
            marked.send(ENTER)
            marked.wait_for(r"P_MARKER")
            marked.read_for(0.3)
            raw = marked.raw[marked.mark:]
            checks.expect(b"\x1b]6973;windfall;cmd;" + base64.b64encode(b"echo P_MARKER") in raw,
                          "wf marks the command it runs, not its own line", marked)
            checks.expect(base64.b64encode(b"wf print the p marker") not in raw, "the wf line itself is not marked", marked)
        finally:
            marked.close()
    finally:
        shutil.rmtree(root, ignore_errors=True)
    review_checks(binary, checks)
    request_outcome_checks(binary, checks)
    outcome_checks(binary, checks)
    outcome_reject_checks(binary, checks)
    placed_checks(binary, checks)
    no_history_checks(binary, checks)
    no_history_line_checks(binary, checks)
    print(f"\n{checks.count - len(checks.failures)} of {checks.count} checks passed")
    return 0 if not checks.failures else 1


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--bin", required=True, help="a debug build of windfall")
    args = parser.parse_args()
    binary = os.path.abspath(args.bin)
    if not os.access(binary, os.X_OK):
        print(f"no windfall binary at {binary}", file=sys.stderr)
        return 2
    return run(binary)


if __name__ == "__main__":
    sys.exit(main())
