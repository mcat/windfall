import Foundation

/// A detail the request names that the command has to keep (roadmap item 17,
/// `slotCoverage`): a time span, a size, a count, a file extension or an
/// order. Slots are found by fixed patterns, never by a model, so the same
/// request always gives the same slots.
///
/// The prompt lists them (`RequestSlots.promptLine`), and the request
/// checker in WindfallRisk reports each one the command does not cover.
public struct RequestSlot: Sendable, Hashable {
    /// What the slot asks for.
    public enum Kind: Sendable, Hashable {
        /// A time span in seconds: "30 days", "an hour", "the last week".
        case duration(seconds: Double)
        /// A size as written: `value` times 1000 or 1024 to the `power`
        /// (0 bytes, 1 KB, 2 MB, 3 GB, 4 TB). "100MB" is 100 with power 2.
        case size(value: Double, power: Int)
        /// How many items: "top 10", "last 50", "5 largest", "3 times".
        case count(Int)
        /// A file extension without its dot, lowercased: "log" for ".log",
        /// "*.log" or "log files", "py" for "python files".
        case fileExtension(String)
        /// An order the output must have.
        case order(Order)
    }

    /// Orders a request can ask for.
    public enum Order: String, Sendable, Hashable, CaseIterable {
        case newest, oldest, byTime
        case largest, smallest, bySize
        case ascending, descending, reverse

        /// What the order is by: time, amount, or only a direction.
        public enum Group: Sendable, Hashable { case time, amount, direction }

        public var group: Group {
            switch self {
            case .newest, .oldest, .byTime: .time
            case .largest, .smallest, .bySize: .amount
            case .ascending, .descending, .reverse: .direction
            }
        }
    }

    public var kind: Kind
    /// The request's own words for the slot, in the request's case when they
    /// can be found there as they are ("24 hours", "top 10", ".DS_Store"), and
    /// lowercased otherwise ("100M" reads as "100 mb").
    public var text: String

    public init(kind: Kind, text: String) {
        self.kind = kind
        self.text = text
    }
}

/// Finds the slots of a request. See `RequestSlot`.
///
/// - Time spans and sizes need a number and a unit: "24 hours", "30-day",
///   "100MB", "2G", "1.5 GB", "an hour", "a gig", "half an hour", and
///   "the last week" or "past hour" (one unit). A glued lowercase "m" is
///   left out, because "5m" can be minutes or megabytes.
/// - Counts need a word that picks from a list next to the number: "top 10",
///   "first 15", "last 50", "5 largest", "3 most recent", "ping it 5 times".
///   "copy 3 files" has no such word and gives no slot. "the newest file"
///   (one file, folder or download picked by an order word) is a count of 1.
/// - Extensions are a dot word on its own (".log", "*.swift") or a known
///   file type before a word such as "files" ("csv files", "python
///   scripts"), or after "every", "all" or "each" ("every csv", "all the pdfs").
///   A dot inside a name ("node.js", "notes.txt") is a name, not a slot.
/// - Orders are words such as newest, oldest, biggest, smallest, "most
///   memory", "sorted by size", ascending, descending and "reverse order".
///   "first" and "last" alone are not orders: "the last commit" and "the
///   last command" do not ask for a sort.
public enum RequestSlots {
    /// The slots of `request`, in this order: time spans and sizes, counts,
    /// extensions, orders. Each value appears once.
    public static func extract(_ request: String) -> [RequestSlot] {
        var text = normalized(request)
        var slots: [RequestSlot] = []
        slots += quantities(in: &text)
        slots += counts(in: text)
        slots += extensions(in: text)
        slots += orders(in: text)
        var unique: [RequestSlot] = []
        for var slot in slots where !unique.contains(where: { $0.kind == slot.kind }) {
            // Show the words as the user typed them (".DS_Store", not ".ds_store") when they are still there.
            if let range = request.range(of: slot.text, options: .caseInsensitive) { slot.text = String(request[range]) }
            unique.append(slot)
        }
        return unique
    }

    /// The line the prompt shows before the request, or nil when there are no slots.
    public static func promptLine(_ slots: [RequestSlot]) -> String? {
        guard !slots.isEmpty else { return nil }
        return "Details to keep: " + slots.map(\.text).joined(separator: ", ")
    }

    // MARK: - Text

    /// Lowercased, with curly quotes made straight, a hyphen between a
    /// number and a word made a space ("30-day" reads as "30 day"), and a
    /// size written with a capital letter glued on spelled out before the
    /// case is lost ("100M" reads as "100 mb"), since a lowercase m can also be minutes.
    static func normalized(_ request: String) -> String {
        var text = request
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "\u{2018}", with: "'")
        for (letter, unit) in [("K", "kb"), ("M", "mb"), ("G", "gb"), ("T", "tb")] {
            text = text.replacingOccurrences(
                of: #"(?<![\w.:/])(\d+(?:\.\d+)?)"# + letter + #"\b"# + notResolution, with: "$1 " + unit, options: .regularExpression
            )
        }
        text = text.lowercased()
        return text.replacingOccurrences(of: #"(\d)-([a-z])"#, with: "$1 $2", options: .regularExpression)
    }

    /// Words after "4k" that make it a resolution, not a size.
    static let notResolution = #"(?!\s+(?:videos?|movies?|footage|monitors?|displays?|screens?|tvs?|resolution|streams?))"#

    /// The UTF-8 offset of a range, to sort slots into request order.
    static func offset(_ range: Range<String.Index>, in text: String) -> Int {
        text.utf8.distance(from: text.startIndex, to: range.lowerBound)
    }

    /// Number words, for "two hours" and "top ten". "one" is only a number
    /// before a unit: "the last one" is not a count.
    static let numberWords: [String: Double] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
        "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
        "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50,
        "sixty": 60, "ninety": 90, "hundred": 100,
    ]

    /// The value of a digit string or number word.
    static func number(_ word: String) -> Double? {
        if let value = Double(word) { return value }
        return numberWords[word]
    }

    /// Every match of `pattern` in `text`, as capture group strings (empty for a group that did not take part).
    static func matches(_ pattern: String, in text: String) -> [(range: Range<String.Index>, groups: [String])] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: ns).compactMap { match in
            guard let range = Range(match.range, in: text) else { return nil }
            let groups = (1..<max(1, match.numberOfRanges)).map { index -> String in
                guard let r = Range(match.range(at: index), in: text) else { return "" }
                return String(text[r])
            }
            return (range, groups)
        }
    }

    /// `text` with `range` replaced by spaces, so later patterns cannot use it
    /// again. The spaces take the same number of UTF-8 bytes, so ranges found
    /// before the change still point at the same text.
    static func blank(_ range: Range<String.Index>, in text: inout String) {
        let count = text[range].utf8.count
        text.replaceSubrange(range, with: String(repeating: " ", count: count))
    }
}

// MARK: - Patterns

extension RequestSlots {
    /// Time units and their length in seconds. Months are 30 days and years 365.
    static let durationUnits: [(pattern: String, seconds: Double)] = [
        ("seconds?|secs?", 1), ("minutes?|mins?", 60), ("hours?|hrs?", 3_600), ("days?", 86_400),
        ("weeks?|wks?", 604_800), ("months?", 2_592_000), ("years?|yrs?", 31_536_000),
    ]

    /// Size units and their power of 1000 or 1024.
    static let sizeUnits: [(pattern: String, power: Int)] = [
        ("bytes?", 0), ("kb|kib|kilobytes?", 1), ("mb|mib|megs?|megabytes?", 2),
        ("gb|gib|gigs?|gigabytes?", 3), ("tb|tib|terabytes?", 4),
    ]

    /// A number written with digits or words, for time spans and sizes.
    static let quantityNumber = #"(\d+(?:\.\d+)?|half an?|an?|"# + numberWords.keys.sorted().joined(separator: "|") + ")"

    /// Time spans and sizes, in request order. Each match is blanked in
    /// `text` so its number is not also a count.
    static func quantities(in text: inout String) -> [RequestSlot] {
        var slots: [(at: Int, slot: RequestSlot)] = []
        // A rate is not a time span: "once a day", "twice a week", "3 times an hour", "per minute".
        for m in matches(#"\b(?:once|twice|thrice|times|per)\s+(?:an?\s+)?(?:second|minute|hour|day|week|month|year)\b"#, in: text).reversed() {
            blank(m.range, in: &text)
        }
        func add(_ kind: RequestSlot.Kind, _ range: Range<String.Index>) {
            slots.append((offset(range, in: text), RequestSlot(kind: kind, text: text[range].trimmingCharacters(in: .whitespaces))))
            blank(range, in: &text)
        }
        for unit in durationUnits {
            for m in matches(#"(?<![\w.:/])"# + quantityNumber + #"\s*(?:"# + unit.pattern + #")\b"#, in: text).reversed() {
                guard let value = amount(m.groups[0], unitText: String(text[m.range])) else { continue }
                add(.duration(seconds: value * unit.seconds), m.range)
            }
            // "the last week", "past hour": one unit. "this month" is no span: it names
            // the calendar period (`cal` for "this month's calendar", `cal -y` for this year).
            let single = unit.pattern.split(separator: "|").map { $0.replacingOccurrences(of: "s?", with: "") }.joined(separator: "|")
            for m in matches(#"\b(?:last|past|previous)\s+(?:"# + single + #")\b(?!'s)"#, in: text).reversed() {
                add(.duration(seconds: unit.seconds), m.range)
            }
        }
        for (letter, seconds) in [("s", 1.0), ("h", 3_600), ("d", 86_400), ("w", 604_800)] {
            for m in matches(#"(?<![\w.:/])(\d+)"# + letter + #"\b"#, in: text).reversed() {
                guard let value = Double(m.groups[0]) else { continue }
                add(.duration(seconds: value * seconds), m.range)
            }
        }
        for unit in sizeUnits {
            for m in matches(#"(?<![\w.:/])"# + quantityNumber + #"\s*(?:"# + unit.pattern + #")\b"#, in: text).reversed() {
                guard let value = amount(m.groups[0], unitText: String(text[m.range])) else { continue }
                add(.size(value: value, power: unit.power), m.range)
            }
        }
        // Glued lowercase letters: "500k", "2g". A capital one was spelled
        // out by `normalized`; a lowercase m or t is left out (minutes, or a typo).
        for (letter, power) in [("k", 1), ("g", 3)] {
            for m in matches(#"(?<![\w.:/])(\d+(?:\.\d+)?)"# + letter + #"\b"# + notResolution, in: text).reversed() {
                guard let value = Double(m.groups[0]) else { continue }
                add(.size(value: value, power: power), m.range)
            }
        }
        return slots.sorted { $0.at < $1.at }.map(\.slot)
    }

    /// The number for a quantity. "a" and "an" are one, but only before a
    /// single unit ("an hour", not "a 5 minute wait").
    static func amount(_ word: String, unitText: String) -> Double? {
        switch word {
        case "a", "an": return unitText.hasSuffix("s") && !unitText.hasSuffix("ss") ? nil : 1
        case "half a", "half an": return 0.5
        default: return number(word)
        }
    }

    /// Words that pick items from a list, next to a count.
    static let pickWords = "top|first|last|latest|newest|oldest|recent|biggest|largest|smallest"
    static let rankWords = "most|least|largest|biggest|smallest|newest|oldest|latest|recent|highest|lowest|heaviest|longest|shortest|last|first|top"

    /// A count written with digits or words, without "one".
    static let countNumber = #"(\d+|"# + numberWords.keys.filter { $0 != "one" }.sorted().joined(separator: "|") + ")"

    static func counts(in text: String) -> [RequestSlot] {
        var slots: [(at: Int, slot: RequestSlot)] = []
        let patterns = [
            #"\b(?:"# + pickWords + #")\s+"# + countNumber + #"(?![\w.:/%])"#,
            #"(?<![\w.:/$~-])"# + countNumber + #"\s+(?:(?:most|least)\s+[a-z]+|"# + rankWords + #")\b"#,
            #"(?<![\w.:/$~-])"# + countNumber + #"\s+times\b"#,
        ]
        for pattern in patterns {
            for m in matches(pattern, in: text) {
                guard let value = number(m.groups[0]), value >= 1, value < 100_000 else { continue }
                slots.append((offset(m.range, in: text), RequestSlot(kind: .count(Int(value)), text: String(text[m.range]))))
            }
        }
        // "the newest file": one item, picked by an order word.
        for m in matches(#"\bthe (?:newest|latest|oldest|biggest|largest|smallest|most recent(?:ly (?:changed|modified|edited|updated|added|created))?) (?:file|folder|directory|download)\b(?!s)"#, in: text) {
            slots.append((offset(m.range, in: text), RequestSlot(kind: .count(1), text: String(text[m.range]))))
        }
        // The longest wording of each count wins ("3 most recent" over "3 most"), then request order.
        let longestFirst = slots.sorted { $0.slot.text.count > $1.slot.text.count }
        var kept: [(at: Int, slot: RequestSlot)] = []
        for item in longestFirst where !kept.contains(where: { $0.slot.kind == item.slot.kind }) { kept.append(item) }
        return kept.sorted { $0.at < $1.at }.map(\.slot)
    }

    /// File type words and the extension they stand for.
    static let typeWords: [String: String] = [
        "log": "log", "txt": "txt", "csv": "csv", "tsv": "tsv", "json": "json", "yaml": "yaml", "yml": "yml",
        "xml": "xml", "pdf": "pdf", "png": "png", "jpg": "jpg", "jpeg": "jpeg", "gif": "gif", "heic": "heic",
        "webp": "webp", "svg": "svg", "tiff": "tiff", "mp3": "mp3", "mp4": "mp4", "mov": "mov", "wav": "wav",
        "md": "md", "markdown": "md", "py": "py", "python": "py", "swift": "swift", "js": "js",
        "javascript": "js", "ts": "ts", "typescript": "ts", "rb": "rb", "ruby": "rb", "sh": "sh", "html": "html",
        "css": "css", "sql": "sql", "plist": "plist", "zip": "zip", "dmg": "dmg", "pkg": "pkg", "iso": "iso",
        "docx": "docx", "xlsx": "xlsx", "pptx": "pptx", "java": "java", "kotlin": "kt", "php": "php",
        "tmp": "tmp", "bak": "bak", "conf": "conf",
    ]

    /// Types that read as a file type on their own after "every", "all" or "each".
    static let pluralTypes: Set<String> = [
        "pdf", "csv", "jpg", "jpeg", "png", "gif", "heic", "webp", "mp3", "mp4", "mov", "wav", "zip", "dmg", "json", "txt", "svg",
    ]

    static func extensions(in text: String) -> [RequestSlot] {
        var slots: [RequestSlot] = []
        for m in matches(#"(?:^|[\s(,;"'])(\*?\.([a-z][a-z0-9_]{0,9}(?:\.[a-z][a-z0-9]{0,4})*))(?=$|[\s),;:!?"']|\.(?:\s|$))"#, in: text) {
            slots.append(RequestSlot(kind: .fileExtension(m.groups[1]), text: m.groups[0]))
        }
        let types = typeWords.keys.sorted { $0.count > $1.count }.joined(separator: "|")
        let nouns = "files?|scripts?|documents?|docs|sources?|code|sheets?|images?|photos?|pictures?|videos?|archives?"
        for m in matches(#"\b("# + types + #")s?\s+(?:"# + nouns + #")\b"#, in: text) {
            guard let ext = typeWords[m.groups[0]] else { continue }
            slots.append(RequestSlot(kind: .fileExtension(ext), text: String(text[m.range])))
        }
        let plurals = pluralTypes.sorted { $0.count > $1.count }.joined(separator: "|")
        for m in matches(#"\b(?:every|all|each)\s+(?:the\s+|of\s+the\s+|my\s+|these\s+|those\s+)?("# + plurals + #")s?\b"#, in: text) {
            slots.append(RequestSlot(kind: .fileExtension(m.groups[0]), text: String(text[m.range])))
        }
        return slots
    }

    /// Order patterns. Words after a magnitude that mean a setting, not a
    /// sort ("smallest possible", "highest compression"), and after a time
    /// word that mean software ("latest version"), rule the match out.
    static let orderPatterns: [(pattern: String, order: RequestSlot.Order)] = [
        (#"\b(?:newest|latest|most recent(?:ly)?(?: (?:changed|modified|edited|updated|added|created|used))?|recently (?:changed|modified|edited|updated|added|created))\b(?!\s+(?:versions?|updates?|releases?|changes|main|master|macos))"#, .newest),
        (#"\b(?:oldest|least recent(?:ly)?|earliest)\b(?!\s+(?:versions?|releases?))"#, .oldest),
        (#"\b(?:sort|sorted|order|ordered)\s+by\s+(?:date|time|age|modification(?: time| date)?|last modified|mtime)\b"#, .byTime),
        (#"\b(?:biggest|largest|heaviest|highest|most (?:memory|cpu|ram|disk space|space|storage|room))\b(?!\s+(?:possible|compression|priority|quality|level|resolution|setting|volume|brightness|version))"#, .largest),
        (#"\b(?:smallest|tiniest|lowest|least (?:memory|cpu|ram|space))\b(?!\s+(?:possible|compression|priority|quality|level|resolution|setting|volume|brightness|version))"#, .smallest),
        (#"\b(?:sort|sorted|order|ordered|rank|ranked)\s+by\s+(?:size|memory|cpu|mem|ram|disk usage|space)\b"#, .bySize),
        (#"\bascending\b"#, .ascending),
        (#"\bdescending\b"#, .descending),
        (#"\breversed?\s+(?:order|alphabetical(?:ly)?|sort(?:ed)?|chronological(?:ly)?)\b|\bin reverse\b"#, .reverse),
    ]

    static func orders(in text: String) -> [RequestSlot] {
        var slots: [RequestSlot] = []
        for (pattern, order) in orderPatterns {
            guard let m = matches(pattern, in: text).first else { continue }
            slots.append(RequestSlot(kind: .order(order), text: String(text[m.range])))
        }
        return slots
    }
}
