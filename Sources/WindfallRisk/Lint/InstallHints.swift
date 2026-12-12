// Hints for commands that are missing from a stock Mac.

enum InstallHints {
    /// Command name to Homebrew formula, for tools people often assume are installed.
    static let brewFormula: [String: String] = [
        "rg": "ripgrep", "fd": "fd", "jq": "jq", "yq": "yq", "tree": "tree", "wget": "wget", "htop": "htop",
        "btop": "btop", "gtimeout": "coreutils", "greadlink": "coreutils", "gdate": "coreutils", "gstat": "coreutils",
        "gdu": "coreutils", "gls": "coreutils", "gsed": "gnu-sed", "gawk": "gawk", "gfind": "findutils",
        "gxargs": "findutils", "ggrep": "grep", "gtar": "gnu-tar", "tldr": "tlrc", "bat": "bat", "eza": "eza",
        "fzf": "fzf", "ffmpeg": "ffmpeg", "ffprobe": "ffmpeg", "magick": "imagemagick", "convert": "imagemagick",
        "pandoc": "pandoc", "gh": "gh", "nmap": "nmap", "watch": "watch", "pv": "pv", "tmux": "tmux",
        "http": "httpie", "ncdu": "ncdu", "duf": "duf", "dust": "dust", "sd": "sd", "hyperfine": "hyperfine",
        "7z": "p7zip", "7zz": "sevenzip", "telnet": "telnet", "git-lfs": "git-lfs", "node": "node", "npm": "node",
        "npx": "node", "yarn": "yarn", "pnpm": "pnpm", "go": "go", "cargo": "rust", "rustc": "rust",
        "shellcheck": "shellcheck", "parallel": "parallel", "rename": "rename", "sponge": "moreutils",
        "aria2c": "aria2", "youtube-dl": "youtube-dl", "yt-dlp": "yt-dlp", "exiftool": "exiftool",
        "gpg": "gnupg", "mtr": "mtr", "iperf3": "iperf3", "lazygit": "lazygit", "delta": "git-delta",
        "docker": "docker", "kubectl": "kubernetes-cli", "terraform": "terraform", "redis-cli": "redis",
        "psql": "postgresql", "mysql": "mysql", "sqlite3": "sqlite", "ag": "the_silver_searcher",
        "tig": "tig", "zoxide": "zoxide", "direnv": "direnv", "jless": "jless", "glow": "glow",
        "sha256sum": "coreutils", "md5sum": "coreutils", "nproc": "coreutils", "tac": "coreutils",
    ]

    /// Linux-only commands and the macOS way to do the same thing.
    static let macAlternative: [String: String] = [
        "apt": "apt is the Linux package manager; use brew install on macOS",
        "apt-get": "apt-get is the Linux package manager; use brew install on macOS",
        "yum": "yum is the Linux package manager; use brew install on macOS",
        "dnf": "dnf is the Linux package manager; use brew install on macOS",
        "pacman": "pacman is the Linux package manager; use brew install on macOS",
        "systemctl": "macOS uses launchctl instead of systemctl",
        "service": "macOS uses launchctl or brew services instead of service",
        "ip": "macOS has no ip command; use ifconfig, or netstat -rn for routes",
        "free": "macOS has no free command; use vm_stat or top -l 1 | head -n 10",
        "xdg-open": "use open on macOS",
        "xclip": "use pbcopy and pbpaste on macOS",
        "xsel": "use pbcopy and pbpaste on macOS",
        "lsblk": "use diskutil list on macOS",
        "ss": "use netstat -an or lsof -i on macOS",
        "python": "macOS has python3, not python",
        "pip": "use pip3, or python3 -m pip",
        "nproc": "use sysctl -n hw.ncpu on macOS",
        "tac": "use tail -r on macOS",
        "journalctl": "use log show on macOS",
        "update-alternatives": "not available on macOS",
    ]

    /// The fix hint for a missing command, if windfall knows one.
    static func hint(for name: String) -> String? {
        if let alternative = macAlternative[name] { return alternative }
        if let formula = brewFormula[name] { return "not installed; try brew install \(formula)" }
        return nil
    }

    /// The hint for a missing command with no specific one. The name may not be a
    /// command at all, such as `dir` in `find . -exec dir`, so it points back to
    /// the tools a stock Mac has. The retry advisor adds it under broadRetry; the
    /// linter itself never does, so lint output is unchanged.
    static func generalHint(for name: String) -> String {
        "\(name) is not installed or not a command; use a tool that ships with macOS instead"
    }
}
