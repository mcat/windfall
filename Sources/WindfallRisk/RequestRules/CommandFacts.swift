import Foundation

/// What the slot check (roadmap item 17, `slotCoverage`) reads from a
/// command: the tools it runs, the numbers bound to an option whose unit is
/// known, and every other number.
///
/// Bound numbers are read strictly, so `find -mtime -24` is 24 days and
/// `head -n 10` is ten lines. Every other number is loose: it covers a slot
/// when it equals the slot's value in any unit, which keeps the check from
/// blaming a command it cannot read.
struct CommandFacts {
    /// A number bound to an option, in seconds, bytes or items.
    struct Bound {
        var value: Double
        /// The size of one step of the option's unit (86400 for `-mtime -3`, 1 for a count).
        var unit: Double
        /// The words it came from, for messages: "-mtime -24".
        var source: String
    }

    /// A number that is not bound, with any letters glued after it ("24h", "1G").
    struct Loose {
        var value: Double
        var suffix: String
    }

    /// Each simple command after wrappers, find -exec commands included.
    var invocations: [[String]] = []
    var durations: [Bound] = []
    /// Bytes. A size option is read both as powers of 1000 and of 1024 (see `sizeReadings`).
    var sizes: [Bound] = []
    var counts: [Bound] = []
    /// True when head or tail runs without a count, so it shows 10 lines.
    var defaultTen = false
    var loose: [Loose] = []

    /// Base names of every command that runs.
    var tools: Set<String> { Set(invocations.compactMap { $0.first.map(CommandWords.baseName) }) }

    init(_ command: String) {
        for script in ShellParser.parseDeep(command) {
            for pipeline in script.pipelines {
                for simple in pipeline.commands {
                    guard let words = CommandWords.effective(simple), !words.isEmpty else { continue }
                    for check in CommandLinter.commandsToCheck(words) where !check.argv.isEmpty {
                        invocations.append(check.argv)
                    }
                }
            }
        }
        var consumed: [Int: Set<Int>] = [:]
        for (index, argv) in invocations.enumerated() {
            consumed[index] = read(argv)
        }
        for (index, argv) in invocations.enumerated() {
            for (position, word) in argv.enumerated() where !(consumed[index]?.contains(position) ?? false) {
                loose += Self.looseNumbers(in: word)
            }
        }
    }

    /// Reads the bound numbers of one command and returns the word positions it used.
    private mutating func read(_ argv: [String]) -> Set<Int> {
        let name = CommandWords.baseName(argv[0])
        var used: Set<Int> = []
        func value(after index: Int) -> (String, Int)? {
            index + 1 < argv.count ? (argv[index + 1], index + 1) : nil
        }
        switch name {
        case "find":
            for (index, word) in argv.enumerated() {
                guard let (arg, at) = value(after: index) else { continue }
                if ["-mtime", "-atime", "-ctime", "-Btime"].contains(word), let span = Self.findTime(arg) {
                    durations.append(Bound(value: span.seconds, unit: span.unit, source: "\(word) \(arg)"))
                    used.insert(at)
                } else if ["-mmin", "-amin", "-cmin", "-Bmin"].contains(word), let n = Self.plainNumber(arg) {
                    durations.append(Bound(value: n * 60, unit: 60, source: "\(word) \(arg)"))
                    used.insert(at)
                } else if word == "-size", addSize(arg, bare: 512, source: "-size \(arg)") {
                    used.insert(at)
                }
            }
        case "caffeinate":
            for (index, word) in argv.enumerated() where word == "-t" {
                guard let (arg, at) = value(after: index), let n = Double(arg) else { continue }
                durations.append(Bound(value: n, unit: 1, source: "caffeinate -t \(arg)"))
                used.insert(at)
            }
        case "sleep":
            if argv.count == 2, let span = Self.sleepTime(argv[1]) {
                durations.append(Bound(value: span, unit: 1, source: "sleep \(argv[1])"))
                used.insert(1)
            }
        case "head", "tail":
            var counted = false
            for (index, word) in argv.enumerated().dropFirst() {
                // A byte count, or a line count this reader cannot read ("-n $N"), is still not the default 10.
                if ["-c", "-n", "--lines", "--bytes"].contains(where: { word.hasPrefix($0) }) { counted = true }
                if let n = Self.lineCount(word, next: value(after: index)?.0) {
                    counts.append(Bound(value: n.value, unit: 1, source: "\(name) \(n.text)"))
                    used.insert(index)
                    if n.usesNext { used.insert(index + 1) }
                    counted = true
                }
            }
            if !counted { defaultTen = true }
        case "git":
            guard argv.count > 1, ["log", "shortlog", "reflog", "whatchanged"].contains(argv[1]) else { break }
            for (index, word) in argv.enumerated().dropFirst(2) {
                if let n = Self.lineCount(word, next: value(after: index)?.0, longName: "--max-count") {
                    counts.append(Bound(value: n.value, unit: 1, source: "git \(argv[1]) \(n.text)"))
                    used.insert(index)
                    if n.usesNext { used.insert(index + 1) }
                }
            }
        case "top", "ping":
            let flag = name == "top" ? "-n" : "-c"
            for (index, word) in argv.enumerated() {
                if word == flag {
                    guard let (arg, at) = value(after: index), let n = Double(arg) else { continue }
                    counts.append(Bound(value: n, unit: 1, source: "\(name) \(flag) \(arg)"))
                    used.insert(at)
                } else if word.hasPrefix(flag), let n = Double(word.dropFirst(flag.count)) {
                    // The value attached, as getopt allows: `ping -c4`, `top -n5`.
                    counts.append(Bound(value: n, unit: 1, source: "\(name) \(word)"))
                    used.insert(index)
                }
            }
        case "sed":
            // `sed q` and `sed 3q` print the first lines only, like `head -n 3`.
            for (index, word) in argv.enumerated().dropFirst() {
                let script = word.trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
                guard script.hasSuffix("q"), script.dropLast().allSatisfy(\.isNumber) else { continue }
                let n = script.count == 1 ? 1 : Double(script.dropLast()) ?? 1
                counts.append(Bound(value: n, unit: 1, source: "sed \(word)"))
                used.insert(index)
            }
        case "du", "split", "zip":
            let flag = ["du": "-t", "split": "-b", "zip": "-s"][name]!
            let bare: Double = name == "zip" ? 1_048_576 : 1
            for (index, word) in argv.enumerated() where word == flag {
                guard let (arg, at) = value(after: index), addSize(arg, bare: bare, source: "\(name) \(flag) \(arg)") else { continue }
                used.insert(at)
            }
        default:
            break
        }
        return used
    }

    /// Adds a size option's value, read with its letter as a power of 1024
    /// and, for k, M, G and T, also as a power of 1000. False when it is not a size.
    private mutating func addSize(_ arg: String, bare: Double, source: String) -> Bool {
        guard let size = Self.suffixedSize(arg, bare: bare) else { return false }
        sizes.append(Bound(value: size.bytes, unit: size.unit, source: source))
        var power = 0
        var unit = size.unit
        while unit >= 1_024, unit.truncatingRemainder(dividingBy: 1_024) == 0 {
            unit /= 1_024
            power += 1
        }
        let lettered = arg.last.map { $0.isLetter && $0 != "c" && $0 != "b" } ?? false
        if power > 0, unit == 1, lettered {
            let decimal = pow(1_000, Double(power))
            sizes.append(Bound(value: size.bytes / size.unit * decimal, unit: decimal, source: source))
        }
        return true
    }
}
