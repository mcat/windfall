import Foundation

// Text helpers for the mdoc parser: option names as written, and macro lines as plain text.

extension MdocState {
    /// The options one written name stands for, with any value its spelling shows:
    /// `-[no]verify` is `-verify` and `-noverify`; `--color=when` takes a value;
    /// `-I[FMT]` takes an optional one.
    static func expand(_ name: String) -> [(String, FlagSpec.Value)] {
        var name = name
        var value = FlagSpec.Value.none
        if name.contains("[no]") {
            let plain = name.replacingOccurrences(of: "[no]", with: "")
            let negated = name.replacingOccurrences(of: "[no]", with: "no")
            return [plain, negated].filter(isOptionName).map { ($0, .none) }
        }
        if let equals = name.firstIndex(of: "="), name.distance(from: name.startIndex, to: equals) >= 2 {
            name = String(name[..<equals])
            value = .required
        }
        if let bracket = name.firstIndex(of: "["), bracket > name.index(after: name.startIndex) {
            name = String(name[..<bracket])
            value = .optional
        }
        return isOptionName(name) ? [(name, value)] : []
    }

    /// True for `-x`, `--word` and `-word`, without blanks, quotes or markup left in them.
    static func isOptionName(_ name: String) -> Bool {
        guard name.count >= 2, name.hasPrefix("-"), name != "--" else { return false }
        let body = name.hasPrefix("--") ? name.dropFirst(2) : name.dropFirst()
        guard let first = body.first, first != "-" else { return false }
        return !body.contains { $0.isWhitespace || "\"'<>|\\/{}()".contains($0) }
    }

    /// A macro line as plain text, for option descriptions.
    static func plain(_ words: [String]) -> String {
        var out = ""
        var dash = false
        var join = false
        for word in words {
            if MdocFlagParser.callable.contains(word) {
                if word == "Fl" { dash = true } else if word == "Ns" { join = true } else { dash = false }
                continue
            }
            let text = RoffText.decode(word)
            let isDelimiter = MdocFlagParser.delimiters.contains(word)
            if !(out.isEmpty || join || (isDelimiter && word != "(" && word != "[")) { out += " " }
            out += (dash && !isDelimiter ? "-" : "") + text
            join = word == "(" || word == "["
        }
        return out
    }
}
