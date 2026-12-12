// Behaviour of a few utilities that their man pages do not describe. Each
// entry was found by running the binary on macOS 27.2 (build 26B131) with
// every letter its table lacked, in a scratch folder, and seeing which ones it
// accepted instead of printing "illegal option" and its usage.

enum FlagQuirks {
    /// Single-letter switches the binary accepts although its page does not list them.
    static let undocumentedLetters: [String: String] = [
        "netstat": "uFPQ", // -u lists Unix domain sockets
        "top": "W",
        "touch": "f",
        "diff": "hH", // accepted and ignored, as in GNU diff
        "gzip": "a", "gunzip": "a", "zcat": "a", // --ascii, "ignored on this system"
        "file": "S",
        "who": "dlprt",
        "chmod": "n",
        "mdls": "rs",
        "lsbom": "X",
    ]
    /// Single-letter options that take a value, accepted although the page does not list them.
    static let undocumentedValued: [String: String] = ["mdfind": "s"]
    /// Long options the binary accepts although its page does not list them.
    static let undocumentedLongs: [String: [String]] = ["base64": ["--version"]]

    /// Pages that list fewer options than their binary accepts, by utility, with
    /// what each misses. Their tables are never used, even when the page's own
    /// examples agree with them. Each was checked on macOS 27.2 (build 26B131)
    /// against the usage text the binary prints, the option names in the binary,
    /// or a run in a scratch folder. The pages without examples among them are
    /// skipped anyway (`ManPageExamples.vouch`); they are listed so a later
    /// page with examples does not bring their tables back unchecked.
    static let incompletePages: [String: String] = [
        "afplay": "-v/--volume, -t/--time, -r/--rate, -q, --leaks (the page lists only -h)",
        "afconvert": "every option, such as -f, -d and -o (the page lists only -h)",
        "qlmanage": "-o, -F, -z, -c, -g and more, which qlmanage -h lists",
        "mdls": "-attr, -raw, -nullMarker, -plist, -sdb and their one-letter forms such as -n",
        "mdfind": "-attr and -reprint",
        "softwareupdate": "--history, --dump-state and other long options its usage lists",
        "nettop": "-h",
        "spctl": "--master-disable, --master-enable and --list, which the binary still accepts",
        "ditto": "the single-dash forms of its long options, such as -rsrc",
        "open": "-i, -o, -j and long forms such as --new, --hide, --reveal, --wait-apps, --fresh, --url, --stdin and --env",
    ]

    /// Adds what the binary accepts beyond its page.
    static func apply(to table: inout FlagTable) {
        for letter in undocumentedLetters[table.utility] ?? "" { table.add("-" + String(letter)) }
        for letter in undocumentedValued[table.utility] ?? "" { table.add("-" + String(letter), FlagSpec(value: .required)) }
        for long in undocumentedLongs[table.utility] ?? [] { table.add(long) }
    }

    /// True when `word` is an operand of `utility` although it starts with a dash.
    ///
    /// - chmod takes a symbolic mode such as `-w` or `-rwx` in place of
    ///   options (`chmod -w file` removes write permission), and ACL edits
    ///   such as `-a#`. Its page writes these as operands.
    static func isOperand(_ word: String, utility: String) -> Bool {
        switch utility {
        case "chmod":
            return word.dropFirst().allSatisfy { "rwxXstugoa#".contains($0) }
        default:
            return false
        }
    }
}
