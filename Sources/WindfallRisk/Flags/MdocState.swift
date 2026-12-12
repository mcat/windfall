import Foundation

// The state of one pass over an mdoc page: what the options are, what values
// they take, and how they are described. MdocFlagParser drives it.

/// Parsing state for one mdoc page.
struct MdocState {
    /// Every option mentioned, with what the mentions say about it.
    var mentions: [String: FlagSpec] = [:]
    /// Single-dash entries of more than one letter given a value in SYNOPSIS, such as `-onlyin dir`.
    var synopsisWords: Set<String> = []
    /// Options named on `.It` lines.
    var itemFlags: Set<String> = []
    /// Names from `.Nm` in the NAME section.
    var names: Set<String> = []
    /// The current `.Sh` section, in capitals.
    var section = ""
    /// The page documents `-` followed by any value (`.Fl Ar signal`).
    var acceptsDashValue = false
    /// A SYNOPSIS block starts with a subcommand (`.Ar verb`, `.Cm collect`).
    var verbFirst = false
    /// In SYNOPSIS, true right after `.Nm` until an option or operand is seen.
    private var blockStart = false
    /// Options of the current `.It` item, waiting for their description.
    private var pendingSummary: [String] = []
    private var summaryText = ""

    /// Reads one logical line. `next` gives the words of the following macro
    /// line, for an option whose value is written on the line after it.
    mutating func read(_ line: String, next: () -> [String]) {
        guard line.hasPrefix(".") || line.hasPrefix("'") else {
            addSummaryText(RoffText.decode(line))
            return
        }
        if line.hasPrefix(".\\\"") { return }
        let words = RoffText.words(line.dropFirst())
        guard let macro = words.first else { return }
        switch macro {
        case "Sh":
            finishSummary()
            section = words.dropFirst().map { RoffText.decode($0) }.joined(separator: " ").uppercased()
            return
        case "It", "El", "Bl", "Ss", "Pp":
            finishSummary()
        default:
            break
        }
        if section == "NAME", macro == "Nm" {
            for word in words.dropFirst() where !MdocFlagParser.delimiters.contains(word) {
                names.insert(RoffText.decode(word))
            }
        }
        if section == "SYNOPSIS" { noteVerb(words) }
        var found = flags(in: words, next: next)
        if Self.bareWordMacros.contains(macro) { found += addBareDashWords(words) }
        if macro == "It" {
            shareValue(found)
            itemFlags.formUnion(found)
            pendingSummary = found
            summaryText = ""
        } else if !pendingSummary.isEmpty {
            addSummaryText(Self.plain(words))
        }
    }

    /// The names on one `.It` line are spellings of one option
    /// (`.It Fl a , Fl -architecture Ar arch`), so a value one takes, all take.
    private mutating func shareValue(_ flags: [String]) {
        guard flags.count > 1 else { return }
        let value = flags.compactMap { mentions[$0]?.value }.max() ?? .none
        guard value != .none else { return }
        for flag in flags where (mentions[flag]?.value ?? .none) < value { mentions[flag]?.value = value }
    }

    /// Lines whose words may be options written without `Fl`. Block macros
    /// (`.Bl -tag -width`, `.Bk -words`) and examples (`.Dl`) are left out.
    static let bareWordMacros: Set<String> = [
        "It", "Op", "Oo", "Oc", "Nm", "Ar", "Cm", "Li", "Sy", "Em", "No", "Xo", "Xc", "Pq", "Aq", "Bq", "Brq", "Dq",
        "Qq", "Sq", "Ql", "Ic",
    ]
    /// Macros whose arguments are never options: `.St -p1003.2`, `.Ex -std`, `.Xr ls 1`.
    static let nonOptionMacros: Set<String> = [
        "St", "Ex", "Rv", "Lb", "Xr", "Bx", "Ux", "At", "Bsx", "Fx", "Nx", "Ox", "Dx", "Sx", "Lk", "Mt", "Pa", "Fl",
        "Ev", "Va", "Dv", "Er", "Fn", "Fa", "Ft", "Vt", "In", "Cd", "Ad", "An", "Tn",
    ]

    /// Finds every `Fl` in a macro line and records its options.
    private mutating func flags(in words: [String], next: () -> [String]) -> [String] {
        var found: [String] = []
        var extraDash = false
        var index = 0
        while index < words.count {
            guard words[index] == "Fl" else {
                index += 1
                continue
            }
            var cursor = index + 1
            var rawNames: [String] = []
            while cursor < words.count, !MdocFlagParser.callable.contains(words[cursor]) {
                if !MdocFlagParser.delimiters.contains(words[cursor]) { rawNames.append(words[cursor]) }
                cursor += 1
            }
            if rawNames.isEmpty {
                let follower = cursor < words.count ? words[cursor] : nil
                if follower == "Fl" {
                    extraDash = true
                } else if follower == "Ar" || (follower == "Ns" && cursor + 1 < words.count && words[cursor + 1] == "Ar") {
                    acceptsDashValue = true
                }
                index = cursor
                continue
            }
            let dash = extraDash ? "--" : "-"
            extraDash = false
            let nextLine: NextLineValue = index == 0 ? .anyValueMacro
                : index == 1 && words.first == "It" ? .argumentOnly : .never
            let value = valueAfter(words, from: cursor, nextLine: nextLine, next: next)
            for (offset, raw) in rawNames.enumerated() {
                let isLast = offset == rawNames.count - 1
                // `.Fl a, -architecture` writes the comma inside the word.
                var name = RoffText.decode(raw)
                while name.count > 1, let last = name.last, ",;".contains(last) { name.removeLast() }
                for (flag, ownValue) in Self.expand(dash + name) {
                    var spec = FlagSpec()
                    spec.value = max(ownValue, isLast ? value.value : .none)
                    if isLast {
                        spec.valueName = value.name
                        spec.consumesRest = value.rest
                    }
                    mentions[flag] = mentions[flag].map { $0.merged(with: spec) } ?? spec
                    found.append(flag)
                    if section == "SYNOPSIS", !flag.hasPrefix("--"), flag.count > 2, spec.value != .none {
                        synopsisWords.insert(flag)
                    }
                }
            }
            if section == "SYNOPSIS" { blockStart = false }
            index = cursor
        }
        return found
    }

    /// Whether an option that ends its line takes a value written on the next macro line.
    enum NextLineValue {
        /// The line has more before the option, as in `.Op Fl v`: never.
        case never
        /// `.Fl v` alone on its line: any value macro on the next line (`.Ar`, `.Pa`, `.Cm`, ...) or `.Op Ar`.
        case anyValueMacro
        /// `.It Fl T`, the option alone on an item line: only an `.Ar` line, as
        /// screencapture writes `.It Fl T` then `.Ar <seconds>`. A description
        /// often starts with `.Dq` or `.Em` (du's `.It Fl h` then `.Dq Human-readable`),
        /// and that is no value. An item that names a verb first
        /// (`.It Sy addexclusion Op Fl pv` then `.Ar item ...`) is left alone:
        /// that `.Ar` is the verb's operand.
        case argumentOnly
    }

    /// What follows an option's name: a value, an optional value, or nothing.
    /// - Parameter nextLine: whether a value on the next macro line belongs to the option.
    private func valueAfter(_ words: [String], from start: Int, nextLine: NextLineValue,
                            next: () -> [String]) -> (value: FlagSpec.Value, name: String?, rest: Bool) {
        var cursor = start
        if cursor < words.count, words[cursor] == "Ns" {
            cursor += 1
            // `Ns = Ns Ar when` or `Ns Ar value`: an attached value.
            if cursor < words.count, RoffText.decode(words[cursor]).hasPrefix("=") { cursor += 1 }
            if cursor < words.count, words[cursor] == "Ns" { cursor += 1 }
        }
        guard cursor < words.count else {
            guard nextLine != .never else { return (.none, nil, false) }
            let following = next()
            if let first = following.first,
               nextLine == .argumentOnly ? first == "Ar" : MdocFlagParser.valueMacros.contains(first) {
                return (.required, following.dropFirst().first.map { RoffText.decode($0) }, false)
            }
            if nextLine == .anyValueMacro, following.count > 1, ["Op", "Oo"].contains(following[0]),
               MdocFlagParser.valueMacros.contains(following[1]) {
                return (.optional, nil, false)
            }
            return (.none, nil, false)
        }
        let macro = words[cursor]
        if MdocFlagParser.valueMacros.contains(macro) {
            let args = Array(words[(cursor + 1)...].prefix { !MdocFlagParser.callable.contains($0) })
            let rest = args.dropFirst().contains { RoffText.decode($0) == "..." }
            return (.required, args.first.map { RoffText.decode($0) }, rest)
        }
        if macro == "Op" || macro == "Oo", cursor + 1 < words.count {
            var inner = cursor + 1
            if words[inner] == "Ns" { inner += 1 }
            if inner < words.count, RoffText.decode(words[inner]).hasPrefix("=") { inner += 1 }
            if inner < words.count, words[inner] == "Ns" { inner += 1 }
            if inner < words.count, MdocFlagParser.valueMacros.contains(words[inner]) {
                return (.optional, inner + 1 < words.count ? RoffText.decode(words[inner + 1]) : nil, false)
            }
        }
        return (.none, nil, false)
    }

    /// Notes that a SYNOPSIS block starts with a subcommand: `.Nm` then
    /// `.Ar verb` (hdiutil) or `.Cm collect` (log).
    private mutating func noteVerb(_ words: [String]) {
        var rest = words[...]
        if rest.first == "Nm" {
            blockStart = true
            rest = rest.dropFirst()
            while let word = rest.first, !MdocFlagParser.callable.contains(word) { rest = rest.dropFirst() }
        }
        guard blockStart, let macro = rest.first else { return }
        if macro == "Cm" || (macro == "Ar" && rest.dropFirst().first.map { MdocFlagParser.verbNames.contains(RoffText.decode($0).lowercased()) } == true) {
            verbFirst = true
        }
        if ["Op", "Oo", "Fl", "Ar", "Cm", "Pa"].contains(macro) { blockStart = false }
    }

    /// Words such as `-a` in a macro line that are not marked up with `Fl`:
    /// chmod writes `.Op -a | +a | =a` and softwareupdate `.It Ar -a | --all`.
    /// They are options too. Returns the ones found.
    private mutating func addBareDashWords(_ words: [String]) -> [String] {
        var found: [String] = []
        var skipping = false
        for word in words.dropFirst() {
            if MdocFlagParser.callable.contains(word) {
                skipping = Self.nonOptionMacros.contains(word)
                continue
            }
            if skipping { continue }
            var decoded = RoffText.decode(word)
            while decoded.count > 2, let last = decoded.last, ",;".contains(last) { decoded.removeLast() }
            guard decoded.hasPrefix("-"), Self.isOptionName(decoded),
                  decoded.drop(while: { $0 == "-" }).first.map({ $0.isLetter }) == true else { continue }
            for (flag, value) in Self.expand(decoded) {
                mentions[flag] = mentions[flag].map { $0.merged(with: FlagSpec(value: value)) } ?? FlagSpec(value: value)
                found.append(flag)
            }
        }
        return found
    }

    /// Adds text to the description of the pending `.It` options.
    private mutating func addSummaryText(_ text: String) {
        guard !pendingSummary.isEmpty else { return }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        summaryText += (summaryText.isEmpty ? "" : " ") + trimmed
        if summaryText.count > 160 { finishSummary() }
    }

    /// Gives the pending `.It` options the first sentence of their description.
    private mutating func finishSummary() {
        defer {
            pendingSummary = []
            summaryText = ""
        }
        guard !pendingSummary.isEmpty, let summary = FlagHints.firstSentence(summaryText) else { return }
        for flag in pendingSummary where mentions[flag]?.summary == nil {
            mentions[flag]?.summary = summary
        }
    }

    /// The finished table. A single-dash entry of more than one letter is a
    /// word option (`-size`, `-getinfo`) when an `.It` line names it or SYNOPSIS
    /// gives it a value. Anywhere else, as in `.Op Fl Aclnx` or "the
    /// .Fl ghRMSsTVz flags are extensions", it is combined single letters, and
    /// each letter counts as a switch.
    func table(utility: String, source: String) -> FlagTable? {
        var table = FlagTable(utility: utility, source: source)
        for (flag, spec) in mentions {
            let isWordShaped = !flag.hasPrefix("--") && flag.count > 2
            if isWordShaped, !itemFlags.contains(flag), !synopsisWords.contains(flag) {
                table.addLetters(of: flag)
            } else {
                table.add(flag, spec)
            }
        }
        table.acceptsDashValue = acceptsDashValue
        table.verbFirst = verbFirst
        return table.isEmpty ? nil : table
    }
}
