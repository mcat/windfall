#!/usr/bin/env python3 -I
"""End-to-end checks for `windfall shell` and `wf ?`, on a real pseudo-terminal.

Run from the repository root with a debug build (the fake model is debug only):

    swift build --product windfall
    python3 -I Tests/e2e/shell_e2e.py --bin .build/debug/windfall

Everything runs with a temporary HOME, ZDOTDIR, HISTFILE, WINDFALL_HOME and
TMPDIR. The real ~/.zshrc, ~/.zsh_history and ~/.windfall are never read or
changed, and only files the test made are written or removed.

Checks:
  passthrough   command output reaches the terminal byte for byte as in a plain zsh
  speed         throughput and keystroke echo latency against a plain zsh
  less          a full-screen program works, exits cleanly, and is not captured as text
  resize        a window size change reaches programs in the shell
  jobs          Ctrl-Z, fg and Ctrl-C reach the foreground job
  capture       last.json and history.jsonl hold the right output and status, 0600 in 0700
  kill          after kill -9 of the shell, windfall exits and the terminal mode is restored
  fallback      when windfall shell cannot start, a plain zsh starts instead
  explain       wf ? explains the last output (fake model)
  rerun         without windfall shell, wf ? offers to rerun a read-only command (fake model)
  privacy       a wf line with a leading space is not captured or saved (fake model)
  routing       with output captured, "X and sort them" still asks for a command (fake model)
  outcomes      the outcome log records wf runs and exit statuses, and no private line (fake model)
  forged        marks in a command's output neither split nor flood the capture
  crash         after windfall crashes, its session's output is gone from disk
"""

import argparse
import base64
import fcntl
import json
import os
import re
import select
import shutil
import signal
import stat
import struct
import subprocess
import sys
import tempfile
import termios
import time

PROMPT = b"@@P@@ "
BEGIN = b"@@BEGIN@@\r\n"
END = b"@@END@@"
# The typed command must not contain the markers, or the echo would match.
BEGIN_CMD = "printf '@@BE''GIN@@\\n'"
END_CMD = "printf '@@E''ND@@\\n'"

# The marks of the shared contract, for a windfall.zsh that does not emit them yet.
MARKS_SHIM = r"""
if [[ -n $WINDFALL_PTY ]] && ! (( ${+functions[_windfall_mark_preexec]} )); then
  _wf_test_preexec() {
    print -rn -- $'\e]6973;windfall;cmd;'"$(print -rn -- "$1" | /usr/bin/base64)"$'\a\e]133;C\a'
  }
  _wf_test_precmd() {
    local s=$?
    print -rn -- $'\e]133;D;'"$s"$'\a\e]133;A\a'
    return $s
  }
  autoload -Uz add-zsh-hook
  add-zsh-hook preexec _wf_test_preexec
  precmd_functions=(_wf_test_precmd ${precmd_functions:#_wf_test_precmd})
fi
"""


class Sandbox:
    """A temporary home with a .zshrc that loads windfall's integration."""

    def __init__(self, binary):
        self.root = tempfile.mkdtemp(prefix="wf-e2e-")
        self.binary = os.path.abspath(binary)
        self.home = os.path.join(self.root, "home")
        self.zdotdir = os.path.join(self.root, "zdot")
        self.windfall_home = os.path.join(self.root, "windfall")
        self.tmp = os.path.join(self.root, "tmp")
        self.work = os.path.join(self.root, "work")
        for path in (self.home, self.zdotdir, self.tmp, self.work):
            os.makedirs(path)
        init = subprocess.run([self.binary, "init", "zsh"], capture_output=True, text=True, env=self.env(), check=True).stdout
        self.has_marks = "133;C" in init
        with open(os.path.join(self.zdotdir, ".zshenv"), "w") as f:
            f.write("unsetopt GLOBAL_RCS\n")
        with open(os.path.join(self.zdotdir, ".zshrc"), "w") as f:
            f.write("PROMPT='@@P@@ '\nRPROMPT=''\nunsetopt BEEP\nHISTFILE=%s\n" % os.path.join(self.root, "history"))
            f.write("export PATH=%s:$PATH\n" % os.path.dirname(self.binary))
            f.write('eval "$(windfall init zsh)"\n')
            if not self.has_marks:
                f.write(MARKS_SHIM)

    def env(self, **extra):
        env = {
            "HOME": self.home, "ZDOTDIR": self.zdotdir, "WINDFALL_HOME": self.windfall_home, "TMPDIR": self.tmp,
            "HISTFILE": os.path.join(self.root, "history"), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "SHELL": "/bin/zsh", "TERM": "xterm-256color", "LANG": "en_US.UTF-8", "LC_ALL": "en_US.UTF-8",
            "USER": os.environ.get("USER", "test"), "LOGNAME": os.environ.get("USER", "test"),
        }
        env.update({k: v for k, v in extra.items() if v is not None})
        return env

    def cleanup(self):
        shutil.rmtree(self.root, ignore_errors=True)


class Terminal:
    """A program on a new pty. The slave stays open here so its mode can be read."""

    def __init__(self, argv, env, cwd, rows=24, cols=80):
        self.master, self.slave = os.openpty()
        fcntl.ioctl(self.master, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
        self.original_mode = termios.tcgetattr(self.slave)
        slave = self.slave

        def controlling_tty():
            fcntl.ioctl(0, termios.TIOCSCTTY, 0)

        self.process = subprocess.Popen(
            argv, stdin=slave, stdout=slave, stderr=slave, env=env, cwd=cwd,
            start_new_session=True, preexec_fn=controlling_tty, close_fds=True,
        )
        self.out = bytearray()
        self.mark = 0

    def read_some(self, timeout):
        ready, _, _ = select.select([self.master], [], [], timeout)
        if not ready:
            return False
        try:
            data = os.read(self.master, 65536)
        except OSError:
            return False
        if not data:
            return False
        self.out += data
        return True

    def expect(self, pattern, timeout=10.0, since=None):
        """Waits for `pattern` (bytes) after position `since` and returns the end of the match."""
        start = self.mark if since is None else since
        deadline = time.time() + timeout
        while True:
            index = self.out.find(pattern, start)
            if index >= 0:
                return index + len(pattern)
            # Only new bytes need a look next time.
            start = max(start, len(self.out) - len(pattern))
            remaining = deadline - time.time()
            if remaining <= 0 or (not self.read_some(min(remaining, 0.5)) and self.process.poll() is not None and not self.read_some(0.1)):
                raise AssertionError("timed out waiting for %r; last output: %r" % (pattern, bytes(self.out[-600:])))

    def send(self, data):
        if isinstance(data, str):
            data = data.encode()
        os.write(self.master, data)

    def run(self, command, timeout=20.0):
        """Types `command`, presses Enter, waits for the next prompt, returns the output in between."""
        self.mark = len(self.out)
        self.send(command + "\r")
        end = self.expect(PROMPT, timeout=timeout, since=self.mark)
        text = bytes(self.out[self.mark:end])
        self.mark = end
        return text

    def run_timed(self, command, timeout=120.0):
        """Types `command` and returns the seconds until END, keeping only a small tail of the output."""
        self.out = bytearray()
        self.mark = 0
        self.send(command + "\r")
        started = time.time()
        tail = b""
        while END not in tail:
            if time.time() - started > timeout:
                raise AssertionError("timed out reading %r" % command)
            ready, _, _ = select.select([self.master], [], [], 1.0)
            if ready:
                tail = (tail + os.read(self.master, 1 << 20))[-4096:]
        seconds = time.time() - started
        self.out = bytearray(tail)
        self.wait_prompt(timeout=timeout)
        return seconds

    def wait_prompt(self, timeout=10.0):
        self.mark = self.expect(PROMPT, timeout=timeout)

    def drain(self, seconds=0.2):
        deadline = time.time() + seconds
        while time.time() < deadline:
            self.read_some(0.05)

    def close(self):
        try:
            if self.process.poll() is None:
                os.killpg(self.process.pid, signal.SIGKILL)
        except OSError:
            pass
        # A session leader blocks in exit until its pending output is read.
        deadline = time.time() + 5
        while self.process.poll() is None and time.time() < deadline:
            self.read_some(0.05)
        self.process.wait(timeout=1)
        for fd in (self.master, self.slave):
            try:
                os.close(fd)
            except OSError:
                pass


def segment(output):
    """The bytes a command printed between the BEGIN and END markers."""
    start = output.find(BEGIN)
    end = output.find(END, start)
    assert start >= 0 and end >= 0, "markers missing in %r" % output[-300:]
    return output[start + len(BEGIN):end]


def open_wrapped(box, **env):
    term = Terminal([box.binary, "shell"], box.env(**env), box.work)
    term.wait_prompt()
    return term


def open_plain(box):
    term = Terminal(["/bin/zsh", "-i"], box.env(), box.work)
    term.wait_prompt()
    return term


def capture_dir(box):
    root = os.path.join(box.windfall_home, "capture")
    sessions = [d for d in os.listdir(root) if not d.startswith(".")] if os.path.isdir(root) else []
    assert len(sessions) == 1, "expected one session, got %r" % sessions
    return root, os.path.join(root, sessions[0])


def last_entry(box, timeout=3.0):
    deadline = time.time() + timeout
    while True:
        try:
            _, folder = capture_dir(box)
            with open(os.path.join(folder, "last.json")) as f:
                return json.load(f)
        except (AssertionError, OSError, ValueError):
            if time.time() > deadline:
                raise
            time.sleep(0.05)


def wait_entry(box, command, timeout=3.0):
    deadline = time.time() + timeout
    while True:
        try:
            entry = last_entry(box, timeout=0.2)
            if entry["command"] == command:
                return entry
        except (AssertionError, OSError, ValueError):
            pass
        if time.time() > deadline:
            raise AssertionError("no capture for %r" % command)
        time.sleep(0.05)


# MARK: - Checks

def check_passthrough(box):
    blob = os.path.join(box.work, "blob.bin")
    with open(blob, "wb") as f:
        data = bytearray(os.urandom(65536))
        # Leave out ESC so the random bytes cannot form a terminal query.
        f.write(bytes(b if b != 0x1B else 0x20 for b in data))
    samples = [
        "seq 1 3000",
        r"printf '\e[31mred\e[0m \xe2\x9c\x93 tab\tx\r\nbare\rcr\n'",
        "cat blob.bin",
        "head -c 100000 /dev/zero | tr '\\0' a; echo",
        "printf 'no newline at end'",
    ]
    plain, wrapped = open_plain(box), open_wrapped(box)
    try:
        for sample in samples:
            line = "%s; %s; %s" % (BEGIN_CMD, sample, END_CMD)
            # A pty that turns \n into \r\n sometimes writes the \r twice when its
            # output queue fills mid-line, plain zsh included. That is the kernel's
            # doing, not windfall's, and shows nothing on screen.
            a = re.sub(rb"\r+\n", b"\r\n", segment(plain.run(line)))
            b = re.sub(rb"\r+\n", b"\r\n", segment(wrapped.run(line)))
            assert a == b, "output differs for %r: plain %d bytes, wrapped %d bytes" % (sample, len(a), len(b))
    finally:
        plain.close()
        wrapped.close()
    return "%d samples identical" % len(samples)


def check_speed(box):
    big = os.path.join(box.work, "big.txt")
    with open(big, "w") as f:
        line = "the quick brown fox jumps over the lazy dog 0123456789\n"
        f.write(line * (40 * 1024 * 1024 // len(line)))
    size = os.path.getsize(big)
    results = {}
    for name, opener in (("plain", open_plain), ("wrapped", open_wrapped)):
        term = opener(box)
        try:
            seconds = min(term.run_timed("%s; cat big.txt; %s" % (BEGIN_CMD, END_CMD)) for _ in range(2))
            term.out = bytearray()
            term.mark = 0
            # Echo latency: cat in cooked mode echoes through the line discipline.
            term.send("cat\r")
            term.drain(0.3)
            samples = []
            for i in range(200):
                ch = b"abcdefghij"[i % 10:i % 10 + 1]
                at = len(term.out)
                t0 = time.perf_counter()
                term.send(ch)
                term.expect(ch, timeout=5, since=at)
                samples.append((time.perf_counter() - t0) * 1000)
            term.send("\x03")
            term.wait_prompt()
            samples.sort()
            results[name] = (size / seconds / 1e6, samples[len(samples) // 2], samples[int(len(samples) * 0.95)])
        finally:
            term.close()
    p, w = results["plain"], results["wrapped"]
    # Two line disciplines instead of one roughly halve raw throughput; terminals draw far slower.
    assert w[0] > p[0] * 0.35 and w[0] > 20, "throughput dropped: plain %.0f MB/s, wrapped %.0f MB/s" % (p[0], w[0])
    assert w[1] - p[1] < 2.0, "echo latency rose: plain %.2f ms, wrapped %.2f ms" % (p[1], w[1])
    return ("throughput plain %.0f MB/s, wrapped %.0f MB/s; echo p50 plain %.2f ms, wrapped %.2f ms; "
            "p95 plain %.2f ms, wrapped %.2f ms" % (p[0], w[0], p[1], w[1], p[2], w[2]))


def check_less(box):
    with open(os.path.join(box.work, "pages.txt"), "w") as f:
        f.write("".join("page line %d\n" % i for i in range(1, 400)))
    term = open_wrapped(box)
    try:
        term.mark = len(term.out)
        term.send("less pages.txt\r")
        term.expect(b"page line 1", since=term.mark)
        term.send("G")
        term.expect(b"page line 399")
        term.send("q")
        term.wait_prompt()
        shown = bytes(term.out)
        assert b"\x1b[?1049h" in shown and b"\x1b[?1049l" in shown, "less did not use the alternate screen"
        entry = wait_entry(box, "less pages.txt")
        assert entry["output"] == "[full-screen program output not kept]", "less output was kept: %r" % entry["output"][:80]
        assert b"ok-after-less" in term.run("echo ok-after-less")
    finally:
        term.close()
    return "less ran, quit, and left a one-line marker in the capture"


def check_resize(box):
    term = open_wrapped(box)
    try:
        assert b"24 80" in term.run("stty size")
        fcntl.ioctl(term.master, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 120, 0, 0))
        # zle redraws its prompt on SIGWINCH; let that pass before typing.
        term.drain(0.5)
        out = term.run("stty size")
        assert b"40 120" in out, "size not passed on: %r" % out
    finally:
        term.close()
    return "stty size followed a resize to 40x120"


def check_jobs(box):
    term = open_wrapped(box)
    try:
        term.mark = len(term.out)
        term.send("sleep 30\r")
        time.sleep(0.5)
        term.send("\x1a")
        term.expect(b"suspended", since=term.mark)
        term.wait_prompt()
        term.mark = len(term.out)
        term.send("fg\r")
        time.sleep(0.5)
        term.send("\x03")
        term.wait_prompt()
        out = term.run("echo status=$?")
        assert b"status=130" in out, "Ctrl-C did not reach sleep: %r" % out
    finally:
        term.close()
    return "Ctrl-Z suspended, fg resumed, Ctrl-C ended the job (status 130)"


def check_capture(box):
    term = open_wrapped(box)
    try:
        term.run("printf 'hello\\n'; false")
        entry = wait_entry(box, "printf 'hello\\n'; false")
        assert entry["status"] == 1 and entry["output"] == "hello", entry
        assert entry["cwd"] in (box.work, os.path.realpath(box.work), "unknown"), entry["cwd"]
        token = "ghp_" + "A1b2" * 9
        term.run("echo token " + token)
        entry = wait_entry(box, "echo token <redacted-github-token>")
        assert token not in entry["output"] and "<redacted-github-token>" in entry["output"], entry
        term.run(" echo secret-not-kept")
        time.sleep(0.3)
        assert last_entry(box)["command"] != " echo secret-not-kept"
        for i in range(22):
            term.run("echo n%d" % i)
        wait_entry(box, "echo n21")
        root, folder = capture_dir(box)
        with open(os.path.join(folder, "history.jsonl")) as f:
            history = [json.loads(line) for line in f if line.strip()]
        assert len(history) == 20 and history[-1]["command"] == "echo n21", [h["command"] for h in history]
        for path, mode in ((root, 0o700), (folder, 0o700), (os.path.join(folder, "last.json"), 0o600),
                           (os.path.join(folder, "history.jsonl"), 0o600)):
            actual = stat.S_IMODE(os.stat(path).st_mode)
            assert actual == mode, "%s has mode %o" % (path, actual)
        out = term.run("windfall shell --status")
        assert b"windfall shell is on" in out, out
        term.run("wf forget")
        assert not os.path.exists(os.path.join(box.windfall_home, "capture", os.path.basename(folder), "history.jsonl"))
        term.run("echo after-forget")
        entry = wait_entry(box, "echo after-forget")
        with open(os.path.join(folder, "history.jsonl")) as f:
            commands = [json.loads(line)["command"] for line in f if line.strip()]
        assert "echo n21" not in commands, "forgotten entries came back: %r" % commands
    finally:
        term.close()
    return "status 1 and output kept, secret redacted, space-prefixed skipped, 20 kept, modes 0600/0700, forget works"


def check_kill(box):
    # Start windfall shell from a shell that stays, as a user does at a prompt.
    # (When the session leader itself exits, macOS revokes the terminal.)
    holder = "%s shell; echo WRAPPER_EXIT=$?; exec sleep 60" % box.binary
    term = Terminal(["/bin/sh", "-c", holder], box.env(), box.work)
    try:
        term.wait_prompt()
        raw = termios.tcgetattr(term.slave)
        assert raw[3] & termios.ICANON == 0, "the terminal is not in raw mode inside windfall shell"
        out = term.run("echo PID=$$")
        pid = int(re.search(rb"PID=(\d+)", out).group(1))
        _, folder = capture_dir(box)
        os.kill(pid, signal.SIGKILL)
        end = term.expect(b"WRAPPER_EXIT=", since=term.mark)
        term.drain(0.2)
        status = int(re.match(rb"(\d+)", bytes(term.out[end:])).group(1))
        restored = termios.tcgetattr(term.slave)
        # The kernel sets PENDIN (and may set FLUSHO) itself when a terminal goes back to canonical mode.
        kernel_bits = getattr(termios, "PENDIN", 0x20000000) | getattr(termios, "FLUSHO", 0x00800000)
        for i, name in ((0, "iflag"), (1, "oflag"), (3, "lflag")):
            mask = ~kernel_bits if i == 3 else ~0
            assert restored[i] & mask == term.original_mode[i] & mask, "%s not restored: %x != %x" % (name, restored[i], term.original_mode[i])
        assert status == 137, "windfall exited with %d" % status
        assert not os.path.exists(folder), "session folder left behind"
    finally:
        term.close()
    return "windfall exited 137, terminal mode restored, session folder removed"


def check_fallback(box):
    blocker = os.path.join(box.root, "not-a-folder")
    with open(blocker, "w") as f:
        f.write("x")
    term = Terminal([box.binary, "shell"], box.env(WINDFALL_HOME=blocker), box.work)
    try:
        term.wait_prompt()
        assert b"Starting plain zsh" in bytes(term.out), bytes(term.out[-300:])
        out = term.run("echo \"pty=[$WINDFALL_PTY] off=[$WINDFALL_NO_SHELL]\"")
        assert b"pty=[] off=[1]" in out, out
    finally:
        term.close()
    return "a plain zsh started with WINDFALL_NO_SHELL=1"


def ask(term, line, expect, answer_key=b"n", menu=True):
    """Types `line`, waits for `expect`, answers the approval menu, and returns what was shown."""
    start = term.mark = len(term.out)
    term.send(line + "\r")
    term.expect(expect, since=start, timeout=20)
    if menu:
        # Approval flushes keys typed before it asks, so wait for the menu.
        term.expect(b"[n] cancel", since=start)
        term.send(answer_key)
    term.wait_prompt(timeout=20)
    return bytes(term.out[start:])


def check_explain(box):
    fake = os.path.join(box.root, "fake.json")
    with open(fake, "w") as f:
        json.dump([
            {"match": "biggest", "text": "pages.txt is the biggest file.\nNext: du -h pages.txt"},
            {"match": "boom", "text": "The script failed with a boom error.\nNext: ls -la"},
            {"match": "all good", "text": "It printed all good and exited 0.\nNext: echo again"},
            {"match": "list files", "command": "ls -1", "explanation": "Lists the files."},
        ], f)
    with open(os.path.join(box.work, "pages.txt"), "w") as f:
        f.write("x\n")
    term = open_wrapped(box, WINDFALL_FAKE_MODEL=fake)
    try:
        term.run("printf 'boom error\\n'; false")
        wait_entry(box, "printf 'boom error\\n'; false")
        shown = ask(term, "wf ?", b"The script failed with a boom error.")
        assert b"printf 'boom error\\n'; false \xc2\xb7 exit 1" in shown, "header lacks the command and status: %r" % shown
        assert b"$ ls -la" in shown, "the Next command was not offered: %r" % shown
        # Asking again, or asking why, explains the same command, not the first answer.
        ask(term, "wf ?", b"The script failed with a boom error.")
        ask(term, "wf why did it fail", b"The script failed with a boom error.")
        # A question about the output (the ? stays literal thanks to noglob).
        term.run("ls")
        wait_entry(box, "ls")
        shown = ask(term, "wf which of these is biggest?", b"pages.txt is the biggest file.")
        assert b"$ du -h pages.txt" in shown, shown
        # Ctrl-G on an empty prompt after a command that worked: two lines above the prompt.
        term.run("echo all good")
        wait_entry(box, "echo all good")
        start = term.mark = len(term.out)
        term.send("\x07")
        term.expect(b"It printed all good and exited 0.", since=start, timeout=20)
        term.expect(b"Next: echo again", since=start)
        # A request that is not about the output still makes a command.
        shown = ask(term, "wf list files", b"$ ls -1")
        assert b"Lists the files." in shown, shown
    finally:
        term.close()
    return "wf ?, wf why..., a question, Ctrl-G brief and a plain request all routed right"


def check_rerun(box):
    """Outside windfall shell, wf ? offers to rerun a read-only command, and only after a yes."""
    fake = os.path.join(box.root, "fake.json")
    with open(fake, "w") as f:
        json.dump([{"match": "marker-file.txt", "text": "The folder holds marker-file.txt."}], f)
    open(os.path.join(box.work, "marker-file.txt"), "w").close()
    term = Terminal(["/bin/zsh", "-i"], box.env(WINDFALL_FAKE_MODEL=fake), box.work)
    try:
        term.wait_prompt()
        term.run("ls")
        start = term.mark = len(term.out)
        term.send("wf ?\r")
        term.expect(b"rerun ls to read its output? [y/N/q]", since=start, timeout=20)
        term.send("y")
        term.expect(b"The folder holds marker-file.txt.", since=start, timeout=20)
        term.wait_prompt(timeout=20)
        assert b"reran it" in bytes(term.out[start:]), bytes(term.out[start:])
        # A command that is not read-only is never offered.
        term.run("touch made-by-test.txt")
        start = term.mark = len(term.out)
        term.send("wf ?\r")
        term.wait_prompt(timeout=20)
        assert b"rerun" not in bytes(term.out[start:]), bytes(term.out[start:])
    finally:
        term.close()
    return "offered and ran ls again after y; never offered touch"


def check_privacy(box):
    """A wf line that starts with a space is private, like any such line."""
    fake = os.path.join(box.root, "fake.json")
    with open(fake, "w") as f:
        json.dump([{"match": "show my secret note", "command": "cat secret-note.txt", "explanation": "Shows it."}], f)
    with open(os.path.join(box.work, "secret-note.txt"), "w") as f:
        f.write("PRIVATE_NOTE_CONTENT\n")
    term = open_wrapped(box, WINDFALL_FAKE_MODEL=fake)
    try:
        term.run("echo before")
        wait_entry(box, "echo before")
        ask(term, " wf show my secret note", b"$ cat secret-note.txt", answer_key=b"\r")
        term.expect(b"PRIVATE_NOTE_CONTENT", since=term.mark - 400)
        term.run("echo after")
        wait_entry(box, "echo after")
        _, folder = capture_dir(box)
        with open(os.path.join(folder, "history.jsonl")) as f:
            kept = f.read()
        assert "PRIVATE_NOTE_CONTENT" not in kept, "the private command's output was captured"
        learned = os.path.join(box.windfall_home, "history.jsonl")
        assert not os.path.exists(learned) or "secret" not in open(learned).read(), "saved to personal history"
    finally:
        term.close()
    return "a space-prefixed wf line ran, and nothing of it was captured or saved"


def check_routing(box):
    """A pronoun with something before it to stand for asks for a command, captured output or not."""
    fake = os.path.join(box.root, "fake.json")
    with open(fake, "w") as f:
        json.dump([
            {"match": "find the log files", "command": "find . -name '*.log'", "explanation": "Finds log files."},
            {"match": "ls -1", "text": "ANSWER_INSTEAD_OF_A_COMMAND"},
        ], f)
    term = open_wrapped(box, WINDFALL_FAKE_MODEL=fake)
    try:
        term.run("ls -1")
        wait_entry(box, "ls -1")
        shown = ask(term, "wf find the log files and sort them by size", b"$ find . -name '*.log'")
        assert b"ANSWER_INSTEAD_OF_A_COMMAND" not in shown, shown
    finally:
        term.close()
    return "with ls -1 captured, the request got a command panel, not an answer"


def check_outcomes(box):
    """The outcome log inside windfall shell: off records nothing; on, a wf run is
    reported with its exit status; a private line records nothing (fake model)."""
    fake = os.path.join(box.root, "fake.json")
    with open(fake, "w") as f:
        json.dump([
            {"match": "list files", "command": "ls -1", "explanation": "Lists the files."},
            {"match": "show the missing note", "command": "cat missing-note.txt", "explanation": "Shows it."},
            {"match": "show my secret note", "command": "cat secret-note.txt", "explanation": "Shows it."},
        ], f)
    with open(os.path.join(box.work, "secret-note.txt"), "w") as f:
        f.write("PRIVATE_NOTE_CONTENT\n")
    log = os.path.join(box.windfall_home, "outcomes.jsonl")

    def records():
        if not os.path.exists(log):
            return []
        with open(log) as f:
            return [json.loads(line) for line in f if line.strip()]

    def wait_record(predicate, timeout=6.0):
        deadline = time.time() + timeout
        while time.time() < deadline:
            found = [r for r in records() if predicate(r)]
            if found:
                return found[-1]
            time.sleep(0.1)
        raise AssertionError("no outcome record matched; have %r" % records())

    def settle(n):
        """Waits until the shell has run everything typed so far: the autorun
        of an approved command adds a prompt that `ask` does not wait for."""
        start = len(term.out)
        term.send("echo SETTLED_$((%d + 1))\r" % n)
        term.mark = term.expect(b"SETTLED_%d" % (n + 1), since=start)
        term.wait_prompt()

    term = open_wrapped(box, WINDFALL_FAKE_MODEL=fake)
    try:
        ask(term, "wf list files", b"$ ls -1", answer_key=b"\r")
        settle(1)
        time.sleep(0.5)
        assert not os.path.exists(log), "logged while off"
        term.send("windfall outcomes on\r")
        settle(2)
        assert os.path.exists(os.path.join(box.windfall_home, "outcomes-on")), "no marker after windfall outcomes on"
        ask(term, "wf list files", b"$ ls -1", answer_key=b"\r")
        settle(3)
        ran = wait_record(lambda r: r.get("command") == "ls -1" and "exit" in r)
        assert ran["decision"] == "run" and ran["exit"] == 0 and ran["ranAsProposed"] is True, ran
        ask(term, "wf show the missing note", b"$ cat missing-note.txt", answer_key=b"\r")
        settle(4)
        failed = wait_record(lambda r: r.get("command") == "cat missing-note.txt" and "exit" in r)
        assert failed["exit"] == 1, failed
        count = len(records())
        ask(term, " wf show my secret note", b"$ cat secret-note.txt", answer_key=b"\r")
        term.expect(b"PRIVATE_NOTE_CONTENT", since=term.mark - 400)
        settle(5)
        time.sleep(0.5)
        assert len(records()) == count, "a private line was logged: %r" % records()[count:]
        assert stat.S_IMODE(os.stat(log).st_mode) == 0o600
    finally:
        term.close()
    return "off: nothing logged; on: run and exit 0 and 1 reported inside windfall shell; private line not logged"


def check_forged(box):
    """cat of a file full of OSC 133 marks: one capture, of the cat."""
    recording = os.path.join(box.work, "recording.txt")
    with open(recording, "wb") as f:
        f.write(b"\x1b]133;C\x07line\r\n\x1b]133;D;0\x07" * 20000 + b"\x1b]133;A\x07")
    term = open_wrapped(box)
    try:
        started = time.time()
        term.run("cat recording.txt", timeout=60)
        seconds = time.time() - started
        term.run("echo after")
        entry = wait_entry(box, "echo after")
        _, folder = capture_dir(box)
        with open(os.path.join(folder, "history.jsonl")) as f:
            commands = [json.loads(line)["command"] for line in f if line.strip()]
        assert "" not in commands, "forged marks made captures: %r" % commands[-5:]
        assert commands[-2:] == ["cat recording.txt", "echo after"], commands[-5:]
        assert entry["status"] == 0
    finally:
        term.close()
    return "20000 forged mark pairs: no extra captures, cat kept (%.1f s)" % seconds


def check_crash(box):
    holder = "%s shell; echo WRAPPER_EXIT=$?; exec sleep 60" % box.binary
    term = Terminal(["/bin/sh", "-c", holder], box.env(), box.work)
    try:
        term.wait_prompt()
        term.run("echo SECRET_OUTPUT_LINE")
        wait_entry(box, "echo SECRET_OUTPUT_LINE")
        out = term.run("echo PPID=$PPID")
        pid = int(re.search(rb"PPID=(\d+)", out).group(1))
        _, folder = capture_dir(box)
        os.kill(pid, signal.SIGSEGV)
        end = term.expect(b"WRAPPER_EXIT=", since=term.mark)
        term.drain(0.2)
        status = int(re.match(rb"(\d+)", bytes(term.out[end:])).group(1))
        assert status == 128 + signal.SIGSEGV, "windfall exited with %d" % status
        assert not os.path.exists(folder), "session folder left behind: %r" % os.listdir(folder)
        restored = termios.tcgetattr(term.slave)
        assert restored[3] & termios.ICANON, "the terminal mode was not restored"
    finally:
        term.close()
    return "SIGSEGV: exit 139, terminal mode restored, captured output deleted"


CHECKS = [
    ("passthrough", check_passthrough), ("speed", check_speed), ("less", check_less), ("resize", check_resize),
    ("jobs", check_jobs), ("capture", check_capture), ("kill", check_kill), ("fallback", check_fallback),
    ("explain", check_explain), ("rerun", check_rerun), ("privacy", check_privacy), ("routing", check_routing),
    ("outcomes", check_outcomes), ("forged", check_forged), ("crash", check_crash),
]


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--bin", default=".build/debug/windfall", help="the windfall binary (a debug build)")
    parser.add_argument("checks", nargs="*", help="checks to run (default: all)")
    args = parser.parse_args()
    wanted = args.checks or [name for name, _ in CHECKS]
    failures = 0
    for name, check in CHECKS:
        if name not in wanted:
            continue
        box = Sandbox(args.bin)
        started = time.time()
        try:
            note = check(box)
            print("ok    %-12s %5.1f s  %s%s" % (name, time.time() - started, note, "" if box.has_marks else " (test marks shim)"))
        except Exception as error:  # noqa: BLE001 - report every failure and go on
            failures += 1
            print("FAIL  %-12s %5.1f s  %s" % (name, time.time() - started, error))
        finally:
            box.cleanup()
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
