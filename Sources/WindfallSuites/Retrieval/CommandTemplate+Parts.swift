// Helpers for CommandTemplate: find and xargs, subcommands, wrappers and word tests.

extension CommandTemplate {
    /// `find` keeps its primaries whole, and each `-exec CMD ;` becomes a "+" segment.
    static func findSegments(_ args: [String], joiner: String, depth: Int) -> [Segment] {
        var flags: Set<String> = []
        var inner: [Segment] = []
        var index = 0
        while index < args.count {
            let arg = args[index]
            index += 1
            if ["-exec", "-execdir", "-ok", "-okdir"].contains(arg) {
                flags.insert(arg)
                var words: [String] = []
                while index < args.count, args[index] != ";", args[index] != "+" {
                    words.append(args[index])
                    index += 1
                }
                index += 1
                inner += segments(words: words, joiner: "+", depth: depth + 1).map {
                    var segment = $0
                    if segment.joiner.isEmpty { segment.joiner = "+" }
                    return segment
                }
            } else if isFindPrimary(arg) {
                flags.insert(arg)
            }
        }
        return [Segment(joiner: joiner, name: "find", flags: flags.sorted())] + inner
    }

    /// `xargs` keeps its own options; the command it runs becomes a "+" segment.
    static func xargsSegments(_ args: [String], joiner: String, depth: Int) -> [Segment] {
        var flags: Set<String> = []
        var index = 0
        while index < args.count, args[index].hasPrefix("-"), args[index] != "-" {
            let arg = args[index]
            index += 1
            if arg == "--" { break }
            if arg.hasPrefix("--") {
                flags.insert(String(arg.prefix(while: { $0 != "=" })))
                continue
            }
            if arg.dropFirst().allSatisfy(\.isNumber) {
                flags.insert(arg)
                continue
            }
            let cluster = shortCluster(arg.dropFirst(), valueLetters: TemplateRules.valueLetters["xargs"] ?? [])
            flags.formUnion(cluster.flags)
            if cluster.valueIsNextWord { index += 1 }
        }
        let head = Segment(joiner: joiner, name: "xargs", flags: flags.sorted())
        let inner = segments(words: Array(args[min(index, args.count)...]), joiner: "+", depth: depth + 1).map {
            var segment = $0
            if segment.joiner.isEmpty { segment.joiner = "+" }
            return segment
        }
        return [head] + inner
    }

    /// Splits off the subcommand words. Options before them stay as options, except for
    /// tools with global options (`git -C dir`, `xcrun --sdk`), whose pre-subcommand options are dropped.
    static func subcommands(of name: String, _ args: [String]) -> (verbs: [String], rest: [String]) {
        let valueOptions = TemplateRules.globalValueOptions[name]
        var index = 0
        var before: [String] = []
        while index < args.count, args[index].hasPrefix("-") {
            let arg = args[index]
            index += 1
            if arg == "--" { return ([], Array(args[index...])) }
            if let valueOptions {
                if valueOptions.contains(arg) { index += 1 }
            } else {
                before.append(arg)
            }
        }
        guard index < args.count, isVerb(args[index]) else { return ([], args) }
        var verbs = [args[index]]
        index += 1
        if TemplateRules.twoLevel[name]?.contains(verbs[0]) == true, index < args.count, isVerb(args[index]) {
            verbs.append(args[index])
            index += 1
        }
        return (verbs, before + Array(args[index...]))
    }

    /// Drops a wrapper's own options (and env's NAME=value words) to reach the wrapped command.
    static func dropWrapperOptions(_ words: ArraySlice<String>, valueLetters: Set<Character>, isEnv: Bool) -> ArraySlice<String> {
        var rest = words
        while let next = rest.first {
            if next == "--" { return rest.dropFirst() }
            if isEnv, isAssignment(next) {
                rest = rest.dropFirst()
                continue
            }
            guard next.hasPrefix("-"), next.count > 1 else { break }
            rest = rest.dropFirst()
            if next.hasPrefix("--") { continue }
            if shortCluster(next.dropFirst(), valueLetters: valueLetters).valueIsNextWord { rest = rest.dropFirst() }
        }
        return rest
    }

    /// A plain word such as `log`, `s_client` or `listSnapshots`: a letter, then letters, digits or `._:@-`.
    static func isVerb(_ word: String) -> Bool {
        guard let first = word.unicodeScalars.first, isASCIILetter(first) else { return false }
        return word.unicodeScalars.allSatisfy { isASCIILetter($0) || isASCIIDigit($0) || "._:@-".unicodeScalars.contains($0) }
    }

    /// `NAME=value`, `NAME+=value` or `NAME[key]=value` with an identifier name.
    static func isAssignment(_ word: String) -> Bool {
        let scalars = Array(word.unicodeScalars)
        guard let first = scalars.first, isASCIILetter(first) || first == "_" else { return false }
        var index = 1
        while index < scalars.count, isASCIILetter(scalars[index]) || isASCIIDigit(scalars[index]) || scalars[index] == "_" {
            index += 1
        }
        if index < scalars.count, scalars[index] == "[" {
            while index < scalars.count, scalars[index] != "]" { index += 1 }
            index += 1
        }
        if index < scalars.count, scalars[index] == "+" { index += 1 }
        return index < scalars.count && scalars[index] == "="
    }

    /// A find primary such as `-name`, `-mtime` or `-print0`: a dash, lowercase letters, an optional 0.
    static func isFindPrimary(_ word: String) -> Bool {
        var scalars = Array(word.unicodeScalars)
        guard scalars.count > 1, scalars.removeFirst() == "-" else { return false }
        if scalars.last == "0" { scalars.removeLast() }
        return !scalars.isEmpty && scalars.allSatisfy { $0.value >= 97 && $0.value <= 122 }
    }

    static func isASCIILetter(_ scalar: Unicode.Scalar) -> Bool {
        (scalar.value >= 65 && scalar.value <= 90) || (scalar.value >= 97 && scalar.value <= 122)
    }

    static func isASCIIDigit(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value >= 48 && scalar.value <= 57
    }

    static func baseName(_ word: String) -> String {
        guard word.contains("/"), let last = word.split(separator: "/").last else { return word }
        return String(last)
    }
}
