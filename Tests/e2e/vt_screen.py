"""A tiny VT100 screen for the end-to-end checks.

It understands what zsh's line editor and windfall write (printable text, CR,
LF, backspace, cursor moves, erase in line and display, OSC strings) well
enough to show what is left on screen, which a byte stream alone does not.
"""
import re

class Screen:
    def __init__(self, rows=40, cols=120):
        self.rows, self.cols = rows, cols
        self.lines = [[" "] * cols for _ in range(rows)]
        self.r = self.c = 0
        self.pending_wrap = False

    def scroll(self):
        self.lines.pop(0)
        self.lines.append([" "] * self.cols)
        self.r = self.rows - 1

    def put(self, ch):
        if self.pending_wrap:
            self.pending_wrap = False
            self.c = 0
            self.r += 1
            if self.r >= self.rows: self.scroll()
        self.lines[self.r][self.c] = ch
        if self.c == self.cols - 1:
            self.pending_wrap = True
        else:
            self.c += 1

    def feed(self, data: bytes):
        text = data.decode("utf-8", "replace")
        i = 0
        while i < len(text):
            ch = text[i]
            if ch == "\x1b":
                if i + 1 < len(text) and text[i + 1] == "[":
                    m = re.match(r"\x1b\[([?0-9;]*)([ -/]*)([@-~])", text[i:])
                    if m:
                        self.csi(m.group(1), m.group(3))
                        i += m.end()
                        continue
                if i + 1 < len(text) and text[i + 1] == "]":
                    m = re.match(r"\x1b\][^\x07\x1b]*(\x07|\x1b\\)", text[i:])
                    if m:
                        i += m.end()
                        continue
                i += 2
                continue
            if ch == "\r":
                self.c = 0; self.pending_wrap = False
            elif ch == "\n":
                self.pending_wrap = False
                self.r += 1
                if self.r >= self.rows: self.scroll()
            elif ch == "\b":
                self.c = max(0, self.c - 1); self.pending_wrap = False
            elif ch == "\x07":
                pass
            elif ch >= " ":
                self.put(ch)
            i += 1

    def csi(self, params, final):
        if params.startswith("?"):
            return
        nums = [int(p) if p else 0 for p in params.split(";")] if params else []
        n = nums[0] if nums and nums[0] else 1
        self.pending_wrap = False
        if final == "A": self.r = max(0, self.r - n)
        elif final == "B": self.r = min(self.rows - 1, self.r + n)
        elif final == "C": self.c = min(self.cols - 1, self.c + n)
        elif final == "D": self.c = max(0, self.c - n)
        elif final == "G": self.c = max(0, n - 1)
        elif final == "H":
            self.r = (nums[0] - 1 if nums and nums[0] else 0); self.c = (nums[1] - 1 if len(nums) > 1 and nums[1] else 0)
        elif final == "J":
            mode = nums[0] if nums else 0
            if mode == 0:
                self.lines[self.r][self.c:] = [" "] * (self.cols - self.c)
                for r in range(self.r + 1, self.rows): self.lines[r] = [" "] * self.cols
            elif mode == 2:
                self.lines = [[" "] * self.cols for _ in range(self.rows)]
        elif final == "K":
            mode = nums[0] if nums else 0
            if mode == 0: self.lines[self.r][self.c:] = [" "] * (self.cols - self.c)
            elif mode == 1: self.lines[self.r][:self.c + 1] = [" "] * (self.c + 1)
            elif mode == 2: self.lines[self.r] = [" "] * self.cols
        elif final == "P":
            row = self.lines[self.r]; del row[self.c:self.c + n]; row.extend([" "] * n)
        elif final == "@":
            row = self.lines[self.r]
            for _ in range(n): row.insert(self.c, " ")
            del row[self.cols:]

    def dump(self):
        out = ["".join(l).rstrip() for l in self.lines]
        while out and not out[-1]: out.pop()
        return "\n".join(out)
