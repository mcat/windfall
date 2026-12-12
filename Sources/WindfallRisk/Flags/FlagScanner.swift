// Walks a command's words the way getopt would and finds the options a flag
// table does not list. Whenever a word might not be an option, it is left alone.

/// An option the table does not list.
struct UnknownFlag: Sendable, Hashable {
    /// The option as the man page would write it: `-Z`, `--max-size`, `-getinfo`.
    var flag: String
    /// The word it came from: `-lZ`, `--max-size=1G`.
    var word: String
}

enum FlagScanner {
    /// What a scan found.
    struct Result: Sendable, Hashable {
        var unknown: [UnknownFlag] = []
        /// The operands seen before the scan stopped, in order.
        var operands: [String] = []
        /// Where each of `operands` is in the scanned words.
        var operandIndices: [Int] = []
    }

    /// Scans `args`, the words after the utility (or after git's subcommand).
    ///
    /// - The scan ends at `--`, at an option that hands every later word to
    ///   another program (`open --args`), and at the first operand unless the
    ///   table permutes. A verb-first table steps over one operand, its verb.
    /// - `stop` ends the scan at an operand, such as `foreach` in
    ///   `git submodule foreach`, whose later words belong to another command.
    /// - Words that may be values rather than options are skipped (`isUncertain`).
    static func scan(_ args: [String], table: FlagTable, stop: (String) -> Bool = { _ in false }) -> Result {
        var result = Result()
        var index = 0
        while index < args.count {
            let word = args[index]
            index += 1
            if word == "--" { break }
            guard word.hasPrefix("-"), word != "-" else {
                result.operands.append(word)
                result.operandIndices.append(index - 1)
                if stop(word) { break }
                if table.permutes { continue }
                if table.verbFirst, result.operands.count == 1 { continue }
                break
            }
            if isUncertain(word, table: table) || FlagQuirks.isOperand(word, utility: table.utility) {
                if table.permutes || (table.verbFirst && result.operands.count <= 1) { continue }
                result.operands.append(word)
                result.operandIndices.append(index - 1)
                break
            }
            switch check(word, next: index < args.count ? args[index] : nil, table: table) {
            case .valid(let consumesNext, let rest):
                if rest { return result }
                if consumesNext { index += 1 }
            case .unknown(let flag):
                result.unknown.append(flag)
            }
        }
        return result
    }

    /// The verdict on one option word.
    enum Verdict: Sendable, Hashable {
        /// A documented option. `consumesNext` when its value is the next word;
        /// `rest` when every later word belongs to another program.
        case valid(consumesNext: Bool, rest: Bool)
        case unknown(UnknownFlag)
    }

    /// Checks one word that starts with a dash.
    static func check(_ word: String, next: String?, table: FlagTable) -> Verdict {
        if word.hasPrefix("--") {
            let hasValue = word.contains("=")
            let name = hasValue ? String(word[..<word.firstIndex(of: "=")!]) : word
            guard let spec = table.longSpec(name) else {
                return .unknown(UnknownFlag(flag: name, word: word))
            }
            return .valid(consumesNext: spec.value == .required && !hasValue && next != nil, rest: spec.consumesRest)
        }
        if let spec = table.words[word] {
            return .valid(consumesNext: spec.value == .required && next != nil, rest: spec.consumesRest)
        }
        if let equals = word.firstIndex(of: "="), table.words[String(word[..<equals])] != nil {
            return .valid(consumesNext: false, rest: false)
        }
        return checkLetters(word, next: next, table: table)
    }

    /// Checks `-abc` as combined single letters. For a table whose page
    /// documents more single-dash words (`-size`, `-getinfo`) than single
    /// letters, the utility parses whole words, as hdiutil and networksetup do:
    /// an unknown word is reported whole, and combined letters count only when
    /// each is a plain switch.
    private static func checkLetters(_ word: String, next: String?, table: FlagTable) -> Verdict {
        let letters = Array(word.dropFirst())
        let wordTool = table.words.count > table.shorts.count
        // Such utilities often parse with getopt_long_only, which takes any
        // unambiguous start of an option (`sw_vers -b` for -buildVersion).
        if wordTool, letters.count > 0, abbreviates(String(letters), table: table) {
            return .valid(consumesNext: false, rest: false)
        }
        for (offset, letter) in letters.enumerated() {
            // An attached value with an expansion or a blank (`-n$count`, `-m"two words"`) ends what can be checked.
            if "$`{}".contains(letter) || letter.isWhitespace { return .valid(consumesNext: false, rest: false) }
            guard let spec = table.shorts[letter] else {
                if table.acceptsDashValue { return .valid(consumesNext: false, rest: false) }
                if offset == 0, letters.count > 1, wordTool || table.shorts.isEmpty {
                    return .unknown(UnknownFlag(flag: word, word: word))
                }
                if wordTool, letters.count > 1 { return .unknown(UnknownFlag(flag: word, word: word)) }
                return .unknown(UnknownFlag(flag: "-" + String(letter), word: word))
            }
            if spec.consumesRest { return .valid(consumesNext: false, rest: true) }
            guard spec.value != .none else { continue }
            let isLast = offset == letters.count - 1
            if wordTool, !isLast { return .unknown(UnknownFlag(flag: word, word: word)) }
            return .valid(consumesNext: isLast && spec.value == .required && next != nil, rest: false)
        }
        return .valid(consumesNext: false, rest: false)
    }

    /// True when `body` starts a documented word or long option, without its dashes.
    private static func abbreviates(_ body: String, table: FlagTable) -> Bool {
        table.words.keys.contains { $0.dropFirst().hasPrefix(body) }
            || table.longs.keys.contains { $0.dropFirst(2).hasPrefix(body) }
    }

    /// True for a word that may be a value rather than an option, or whose
    /// option name the shell may rewrite:
    /// - a number such as `-10` or `-5`, or a digit and letters such as `-1d`,
    ///   unless the table lists that single digit as an option (`ls -1`, `gzip -9`);
    /// - a long option whose name (before any `=`) has `$`, a backquote, a brace or a blank;
    /// - a single-dash word with a blank (`'-lcurl -I/usr/include'`, a value
    ///   passed on to another program), or one that starts with `$`, a
    ///   backquote or a brace.
    static func isUncertain(_ word: String, table: FlagTable) -> Bool {
        let isLong = word.hasPrefix("--")
        let name = isLong ? (word.split(separator: "=", maxSplits: 1).first.map(String.init) ?? word) : word
        let body = name.drop { $0 == "-" }
        guard let first = body.first else { return true }
        if isLong { return name.contains { "$`{}".contains($0) || $0.isWhitespace } }
        if name.contains(where: \.isWhitespace) { return true }
        if first.isNumber {
            if body.count > 1, body.allSatisfy(\.isNumber) { return true }
            return table.shorts[first] == nil
        }
        return "$`{}".contains(first)
    }
}
