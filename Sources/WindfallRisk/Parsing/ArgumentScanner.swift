// getopt-style option parsing used by the per-command rules.

struct ArgumentScanner: Sendable {
    /// Short options seen, e.g. `-rf` gives `r` and `f`.
    private(set) var shortFlags: Set<Character> = []
    /// Long options seen, without any `=value`, e.g. `--force`.
    private(set) var longFlags: Set<String> = []
    /// Values given to short options that take one.
    private(set) var shortValues: [Character: [String]] = [:]
    /// Values given to long options, from `--x=y` or `--x y`.
    private(set) var longValues: [String: [String]] = [:]
    /// Non-option words, including those after `--`.
    private(set) var positionals: [String] = []
    /// True when a bare `--` ended option parsing.
    private(set) var sawDoubleDash = false
    /// Words after `--`.
    private(set) var afterDoubleDash: [String] = []

    /// - Parameters:
    ///   - valueLetters: short options that take a value (attached or as the next word).
    ///   - valueLongs: long options that take the next word as a value when no `=` is given.
    ///   - stopAtFirstPositional: stop option parsing at the first non-option (POSIX style).
    init(_ args: some Collection<String>, valueLetters: Set<Character> = [], valueLongs: Set<String> = [],
         stopAtFirstPositional: Bool = false) {
        let words = Array(args)
        var index = 0
        var optionsDone = false
        while index < words.count {
            let word = words[index]
            index += 1
            if optionsDone || word == "-" || !word.hasPrefix("-") {
                positionals.append(word)
                if sawDoubleDash { afterDoubleDash.append(word) }
                if stopAtFirstPositional { optionsDone = true }
                continue
            }
            if word == "--" {
                sawDoubleDash = true
                optionsDone = true
                continue
            }
            if word.hasPrefix("--") {
                if let eq = word.firstIndex(of: "=") {
                    let name = String(word[..<eq])
                    longFlags.insert(name)
                    longValues[name, default: []].append(String(word[word.index(after: eq)...]))
                } else {
                    longFlags.insert(word)
                    if valueLongs.contains(word), index < words.count {
                        longValues[word, default: []].append(words[index])
                        index += 1
                    }
                }
                continue
            }
            var rest = word.dropFirst()
            while let letter = rest.first {
                rest = rest.dropFirst()
                shortFlags.insert(letter)
                if valueLetters.contains(letter) {
                    if !rest.isEmpty {
                        shortValues[letter, default: []].append(String(rest))
                    } else if index < words.count {
                        shortValues[letter, default: []].append(words[index])
                        index += 1
                    }
                    break
                }
            }
        }
    }

    func has(_ letter: Character) -> Bool { shortFlags.contains(letter) }
    /// A one-letter string checks a short flag (`has("f")`); anything longer checks a long flag (`has("--force")`).
    func has(_ flag: String) -> Bool {
        flag.count == 1 ? shortFlags.contains(Character(flag)) : longFlags.contains(flag)
    }
    func hasAny(_ letters: String, _ longs: String...) -> Bool {
        letters.contains(where: { shortFlags.contains($0) }) || longs.contains(where: { longFlags.contains($0) })
    }
}

/// Finds the index of the first word that is not an option, honouring options that take values.
/// Returns `words.count` when every word is an option. Consumes a bare `--`.
func firstNonOption(_ words: [String], from start: Int, valueLetters: Set<Character> = [],
                    valueLongs: Set<String> = []) -> Int {
    var index = start
    while index < words.count {
        let word = words[index]
        if word == "--" { return index + 1 }
        guard word.hasPrefix("-"), word != "-" else { return index }
        index += 1
        if word.hasPrefix("--") {
            if !word.contains("="), valueLongs.contains(word) { index += 1 }
            continue
        }
        var rest = word.dropFirst()
        while let letter = rest.first {
            rest = rest.dropFirst()
            if valueLetters.contains(letter) {
                if rest.isEmpty { index += 1 }
                break
            }
        }
    }
    return min(index, words.count)
}
