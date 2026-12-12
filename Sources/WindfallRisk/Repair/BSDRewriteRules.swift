// GNU-only options rewritten to their exact BSD equivalents (roadmap item 14,
// mechanicalFixes). Each rule fires only on a form whose meaning it keeps
// exactly, and returns nil on anything else, so the linter's error and the
// retry stay as they were.
//
// Checked on this machine (macOS 27.2, Darwin 27.2.0) with `man -P cat <cmd>`
// and by running /usr/bin/<cmd> in a scratch folder:
//
//   du --max-depth=N  ->  du -d N
//     man du: "-d depth  Display an entry for all files and directories depth
//     directories deep", the same as GNU's --max-depth. The synopsis makes -a,
//     -s and -d exclusive, and `du -a -d 1` and `du -s -d 1` exit 64 with the
//     usage text where GNU accepts -a with --max-depth, so a command with -a,
//     -s or -d is left alone. BSD getopt stops at the first operand
//     (`du . -d 1` reads -d and 1 as files), so the option must come first.
//     -B differs too: GNU -B SIZE sets the unit it prints in, BSD -B blocksize
//     rounds each file up to that block size and still prints 512-byte blocks
//     (`du -B 1M -d 1` printed 9768 for a 5 MB folder), and BSD rejects -BM
//     with exit 64. A command with -B is left alone.
//
//   sed -i SCRIPT  ->  sed -i '' SCRIPT    (also -Ei, -ni, and --in-place)
//     man sed: "-i extension  Edit files in-place ... treat each file
//     independently", GNU's -i with no suffix. An empty extension saves no
//     backup, as GNU does without a suffix; running it left no backup file.
//     The edit inserts '' after the option word. Only an -i before the script
//     or first file is rewritten, again because BSD getopt does not permute.
//     The script itself must mean the same to BSD sed: a script with GNU-only
//     syntax (GNUSedScript.swift), or one read from a file with -f, is left
//     alone. Without the suffix BSD fails with no edit; with it, a GNU script
//     such as s/foo/\U&/ would edit the file wrongly.
//
//   head -n -N [file]  ->  sed '$d' [file]                        (N = 1)
//                      ->  sed -e :a -e '$d;N;2,Nba' -e 'P;D' [file]  (N >= 2)
//     man head lists only positive counts, and `head -n -1` fails with
//     "illegal line count". GNU prints all but the last N lines, counting a
//     last line without a newline as a line. Both sed forms matched that on 400
//     random inputs (0 to 30 lines, with and without a final newline, N from 1
//     to 35, N larger than the input) and on empty input; the
//     `tail -r | tail -n +K | tail -r` alternative did not (it drops a line
//     without a final newline). GNU prints a header per file when given more
//     than one, so the rule needs at most one plain file operand and is not
//     used under xargs or find -exec ... +.
//
// Deliberately not rewritten:
//   ls --color         works on macOS 27 (man ls: --color=when), so there is no error to fix.
//   stat -c, find -printf, date -d, grep -P, cp --parents, top -p, ps --sort,
//   netstat -tulpn     their BSD forms differ in format codes or semantics, so
//                      no rewrite is exact; the linter's hint and the retry handle them.

/// One rewrite of a run of words in a command's argv.
struct WordEdit {
    /// The words replaced, as indices into the segment's argv.
    var range: Range<Int>
    /// The words written instead: `raw` as it goes into the command text, `value` after quote removal.
    var replacement: [(raw: String, value: String)]
    /// A short rule name for the record of applied fixes.
    var rule: String
}

enum BSDRewriteRules {
    /// The rewrite for one command, or nil when no rule applies exactly.
    static func edit(_ argv: [String], getsMoreOperands: Bool) -> WordEdit? {
        guard let first = argv.first else { return nil }
        switch CommandWords.baseName(first) {
        case "du": return du(argv)
        case "sed": return sed(argv)
        case "head": return getsMoreOperands ? nil : head(argv)
        default: return nil
        }
    }

    private static func isDigits(_ text: some StringProtocol) -> Bool {
        !text.isEmpty && text.allSatisfy { $0.isASCII && $0.isNumber }
    }

    private static func plain(_ word: String) -> (raw: String, value: String) { (word, word) }

    static func du(_ argv: [String]) -> WordEdit? {
        let firstOperand = firstNonOption(argv, from: 1, valueLetters: Set("BIt"), valueLongs: ["--max-depth"])
        var target: (range: Range<Int>, depth: String)?
        for index in 1..<min(firstOperand, argv.count) {
            let word = argv[index]
            if word.hasPrefix("--max-depth=") {
                guard target == nil else { return nil }
                target = (index..<(index + 1), String(word.dropFirst("--max-depth=".count)))
            } else if word == "--max-depth", index + 1 < argv.count {
                guard target == nil else { return nil }
                target = (index..<(index + 2), argv[index + 1])
            }
        }
        guard let target, isDigits(target.depth) else { return nil }
        let scan = ArgumentScanner(argv[1..<min(firstOperand, argv.count)], valueLetters: Set("BIt"),
                                   valueLongs: ["--max-depth"])
        // Only options BSD du has that mean the same as in GNU du: not -a, -s or -d,
        // which BSD will not combine with -d, and not -B, whose meaning differs.
        // With anything else the command would still fail or count differently.
        guard scan.longFlags.isSubset(of: ["--max-depth", "--si"]),
              scan.shortFlags.isSubset(of: Set("AclnxHLPghkmIt")) else { return nil }
        return WordEdit(range: target.range, replacement: [plain("-d"), plain(target.depth)], rule: "du --max-depth")
    }

    /// The options in BSD sed's synopsis, without -I, which no rule rewrites.
    static let bsdSedLetters = Set<Character>("EHalnruief")

    static func sed(_ argv: [String]) -> WordEdit? {
        var target: WordEdit?
        var scripts: [String] = []
        var index = 1
        // Every option word before the script or first file is checked, since BSD sed does not permute.
        while index < argv.count {
            let word = argv[index]
            guard word.hasPrefix("-"), word != "-", word != "--" else { break }
            if word == "--in-place" {
                guard target == nil else { return nil }
                target = WordEdit(range: index..<(index + 1), replacement: [plain("-i"), ("''", "")], rule: "sed --in-place")
                index += 1
                continue
            }
            // BSD sed has no long options; with another one the command fails anyway.
            if word.hasPrefix("--") { return nil }
            let letters = Array(word.dropFirst())
            var takesNext = false
            for (offset, letter) in letters.enumerated() {
                // Only letters BSD sed has; with a GNU-only one such as -s or -z the command would still fail.
                guard Self.bsdSedLetters.contains(letter) else { return nil }
                // A script read from a file cannot be checked for GNU-only syntax.
                if letter == "f" { return nil }
                if letter == "e" {
                    takesNext = offset == letters.count - 1
                    if !takesNext {
                        scripts.append(String(letters[(offset + 1)...]))
                    } else if index + 1 < argv.count {
                        scripts.append(argv[index + 1])
                    }
                    break
                }
                guard letter == "i" else { continue }
                // -i.bak: an attached suffix means the same to both seds, so there is nothing to fix.
                guard offset == letters.count - 1, index + 1 < argv.count, target == nil else { return nil }
                let next = argv[index + 1]
                // Already BSD style: an empty or dotted suffix follows.
                if next.isEmpty || next.hasPrefix(".") { return nil }
                target = WordEdit(range: index..<(index + 1), replacement: [plain(word), ("''", "")], rule: "sed -i")
            }
            index += takesNext ? 2 : 1
        }
        guard let target else { return nil }
        // Without -e, the script is the first word after the options.
        if scripts.isEmpty, index < argv.count { scripts.append(argv[index]) }
        // BSD would run a GNU-only script with another meaning once it has its suffix.
        guard !scripts.contains(where: { GNUSedScript.gnuOnlyForm(in: $0) != nil }) else { return nil }
        return target
    }

    static func head(_ argv: [String]) -> WordEdit? {
        guard argv.count >= 2 else { return nil }
        let option = argv[1]
        var count: String?
        var optionEnd = 2
        if option == "-n" || option == "--lines", argv.count >= 3 {
            count = argv[2]
            optionEnd = 3
        } else if option.hasPrefix("-n"), option.count > 2 {
            count = String(option.dropFirst(2))
        } else if option.hasPrefix("--lines=") {
            count = String(option.dropFirst("--lines=".count))
        }
        guard let count, count.hasPrefix("-"), isDigits(count.dropFirst()),
              let lines = Int(count.dropFirst()), lines >= 1 else { return nil }
        let operands = argv[optionEnd...]
        let plainOperand = #"^[A-Za-z0-9._/~+@%:,=][A-Za-z0-9._/~+@%:,=-]*$"#
        guard operands.count <= 1,
              operands.allSatisfy({ $0.range(of: plainOperand, options: .regularExpression) != nil }) else { return nil }
        let replacement: [(raw: String, value: String)] = lines == 1
            ? [plain("sed"), ("'$d'", "$d")]
            : [plain("sed"), plain("-e"), plain(":a"), plain("-e"), ("'$d;N;2,\(lines)ba'", "$d;N;2,\(lines)ba"),
               plain("-e"), ("'P;D'", "P;D")]
        return WordEdit(range: 0..<optionEnd, replacement: replacement, rule: "head -n -N")
    }
}
