// The options one utility documents in its man page (roadmap item 16).

/// What a man page says about one option.
struct FlagSpec: Sendable, Hashable {
    /// Whether the option takes a value.
    enum Value: Int, Sendable, Hashable, Comparable {
        /// A switch such as `-l`.
        case none
        /// The value may be left out. getopt then wants it attached (`-Ifmt`, `--color=when`).
        case optional
        /// The value is attached (`-n5`, `--lines=5`) or is the next word (`-n 5`).
        case required

        static func < (lhs: Value, rhs: Value) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    var value: Value = .none
    /// The value's name in the page, such as `depth` for `-d depth`.
    var valueName: String?
    /// The first words of the option's description, for fix hints.
    var summary: String?
    /// True when every later word belongs to another program, as with `open --args`.
    var consumesRest = false

    /// Combines two mentions of one option. Taking a value wins, so a later word is
    /// never checked as an option when one mention says it is a value.
    func merged(with other: FlagSpec) -> FlagSpec {
        FlagSpec(value: max(value, other.value), valueName: valueName ?? other.valueName,
                 summary: summary ?? other.summary, consumesRest: consumesRest || other.consumesRest)
    }
}

/// Every option a utility's man page documents, in three shapes: single
/// letters (`-l`), long options (`--color`) and single-dash words (`-size`,
/// `-getinfo`), as hdiutil and networksetup use them.
struct FlagTable: Sendable, Hashable {
    /// The utility, such as `ls` or `git push`.
    var utility: String
    /// The man page the table came from.
    var source: String
    /// Single-letter options by letter.
    var shorts: [Character: FlagSpec] = [:]
    /// Long options, keyed with their two dashes: `--color`.
    var longs: [String: FlagSpec] = [:]
    /// Single-dash options longer than one letter, keyed with the dash: `-size`.
    var words: [String: FlagSpec] = [:]
    /// The page documents `-` followed by any value (`kill -signal`), so an
    /// unknown single-dash word may be that value.
    var acceptsDashValue = false
    /// Options may follow operands, as in git (`git push origin main --force`).
    /// Otherwise the scan stops at the first operand, as POSIX getopt does.
    var permutes = false
    /// The first operand names a subcommand or verb (`hdiutil create`), so
    /// options after it are still checked, up to the next operand.
    var verbFirst = false
    /// `--no-X` is valid wherever `--X` is, and the reverse (git's parse-options).
    var negatable = false

    init(utility: String, source: String) {
        self.utility = utility
        self.source = source
    }

    /// True when the table lists no option at all.
    var isEmpty: Bool { shorts.isEmpty && longs.isEmpty && words.isEmpty }

    /// Adds one documented option, written with its dashes: `-l`, `--color`, `-size`.
    mutating func add(_ flag: String, _ spec: FlagSpec = FlagSpec()) {
        if flag.hasPrefix("--") {
            guard flag.count > 2 else { return }
            longs[flag] = longs[flag].map { $0.merged(with: spec) } ?? spec
        } else if flag.hasPrefix("-") {
            let body = flag.dropFirst()
            if body.count == 1, let letter = body.first {
                shorts[letter] = shorts[letter].map { $0.merged(with: spec) } ?? spec
            } else if body.count > 1 {
                words[flag] = words[flag].map { $0.merged(with: spec) } ?? spec
            }
        }
    }

    /// Adds each letter of a combined synopsis entry such as `-Aclnx` as a switch.
    mutating func addLetters(of cluster: String) {
        for letter in cluster.dropFirst() where shorts[letter] == nil {
            shorts[letter] = FlagSpec()
        }
    }

    /// Every option with its spec, single letters first, for hints and dumps.
    var allFlags: [(flag: String, spec: FlagSpec)] {
        shorts.map { ("-" + String($0.key), $0.value) }.sorted { $0.0 < $1.0 }
            + words.map { ($0.key, $0.value) }.sorted { $0.0 < $1.0 }
            + longs.map { ($0.key, $0.value) }.sorted { $0.0 < $1.0 }
    }

    /// The spec of a long option written as given, or through git's `--no-`
    /// negation, or as an unambiguous or ambiguous prefix (getopt_long and git
    /// accept unique abbreviations). Nil when no documented option fits.
    func longSpec(_ name: String) -> FlagSpec? {
        if let spec = longs[name] { return spec }
        if negatable {
            if name.hasPrefix("--no-"), let spec = longs["--" + name.dropFirst(5)] { return spec }
            if let spec = longs["--no-" + name.dropFirst(2)] { return spec }
        }
        let matches = longs.filter { $0.key.hasPrefix(name) }
        if matches.isEmpty { return nil }
        if matches.count == 1 { return matches.first?.value }
        // Ambiguous: getopt rejects it, but the name is not invented. Consume a value only if all take one.
        let value = matches.values.map(\.value).min() ?? .none
        return FlagSpec(value: value)
    }
}
