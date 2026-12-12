import Foundation

/// Facts windfall reads from a listing itself, so the answer does not depend
/// on the small model doing arithmetic: how many entries, the largest file
/// and the newest entry of `ls -l` output, or the largest entry of `du` output.
struct ListingFacts: Sendable, Equatable {
    var entries: Int
    var folders: Int
    var largest: (name: String, size: String)?
    var newest: (name: String, date: String)?

    static func == (a: ListingFacts, b: ListingFacts) -> Bool {
        a.entries == b.entries && a.folders == b.folders
            && a.largest?.name == b.largest?.name && a.largest?.size == b.largest?.size
            && a.newest?.name == b.newest?.name && a.newest?.date == b.newest?.date
    }

    /// One line for the prompt, e.g. "6 entries, 1 folder. Largest file: big.log (4.8 MB). Newest: build (Nov 22 17:49)."
    var sentence: String {
        var parts = ["\(entries) \(entries == 1 ? "entry" : "entries")" + (folders > 0 ? ", \(folders) \(folders == 1 ? "folder" : "folders")" : "") + "."]
        if let largest { parts.append("Largest file: \(largest.name) (\(largest.size)).") }
        if let newest { parts.append("Newest: \(newest.name) (\(newest.date)).") }
        return parts.joined(separator: " ")
    }

    static let lsLine = try! NSRegularExpression(pattern:
        #"^([-dlcbps])[rwxsStT-]{9}[@+.]?\s+\d+\s+\S+\s+\S+\s+([0-9.]+[BKMGTP]?)\s+([A-Z][a-z]{2})\s+(\d{1,2})\s+(\d{1,2}:\d{2}|\d{4})\s+(.+)$"#)
    static let duLine = try! NSRegularExpression(pattern: #"^\s*([0-9.]+[BKMGTP]?)\s+(\S.*)$"#)
    static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// The facts of `ls -l` or `du` output, or nil for anything else.
    static func read(_ output: String, now: Date = Date()) -> ListingFacts? {
        let lines = output.split(separator: "\n").map(String.init)
        return readLS(lines, now: now) ?? readDU(lines)
    }

    static func readLS(_ lines: [String], now: Date) -> ListingFacts? {
        let year = Calendar(identifier: .gregorian).component(.year, from: now)
        var entries = 0
        var folders = 0
        var largest: (name: String, bytes: Double, size: String)?
        var newest: (name: String, key: Int, date: String)?
        for line in lines {
            guard let match = lsLine.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { continue }
            let field = { (i: Int) in String(line[Range(match.range(at: i), in: line)!]) }
            var name = field(6)
            if let arrow = name.range(of: " -> ") { name = String(name[..<arrow.lowerBound]) }
            guard name != ".", name != ".." else { continue }
            entries += 1
            if field(1) == "d" { folders += 1 }
            if field(1) == "-", let bytes = bytes(field(2)), bytes > (largest?.bytes ?? -1) {
                largest = (name, bytes, human(bytes))
            }
            guard let month = months.firstIndex(of: field(3)), let day = Int(field(4)) else { continue }
            let timeOrYear = field(5)
            var key = 0
            if timeOrYear.contains(":") {
                let hm = timeOrYear.split(separator: ":").compactMap { Int($0) }
                key = ((year * 100 + month) * 100 + day) * 10_000 + (hm.first ?? 0) * 100 + (hm.last ?? 0)
            } else if let y = Int(timeOrYear) {
                key = ((y * 100 + month) * 100 + day) * 10_000
            }
            if key > (newest?.key ?? -1) { newest = (name, key, "\(field(3)) \(day) \(timeOrYear)") }
        }
        guard entries >= 2 else { return nil }
        return ListingFacts(entries: entries, folders: folders, largest: largest.map { ($0.name, $0.size) }, newest: newest.map { ($0.name, $0.date) })
    }

    static func readDU(_ lines: [String]) -> ListingFacts? {
        var rows: [(String, Double, String)] = []
        for line in lines {
            guard let match = duLine.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let range = Range(match.range(at: 1), in: line), let name = Range(match.range(at: 2), in: line) else { return nil }
            let size = String(line[range])
            // du prints 512-byte blocks without -h, and whole units with it.
            guard let value = bytes(size) else { return nil }
            rows.append((String(line[name]), value, size))
        }
        guard rows.count >= 2, let top = rows.filter({ $0.0 != "." && $0.0 != "total" }).max(by: { $0.1 < $1.1 }) else { return nil }
        return ListingFacts(entries: rows.count, folders: 0, largest: (top.0, top.2), newest: nil)
    }

    /// Bytes for a size such as `5000000` or `4.8M`.
    static func bytes(_ size: String) -> Double? {
        let units: [Character: Double] = ["B": 1, "K": 0x1p10, "M": 0x1p20, "G": 0x1p30, "T": 0x1p40, "P": 0x1p50]
        if let last = size.last, let unit = units[last] { return Double(size.dropLast()).map { $0 * unit } }
        return Double(size)
    }

    /// `bytes` the way Finder writes sizes, e.g. "4.8 MB".
    static func human(_ bytes: Double) -> String {
        let units = ["bytes", "KB", "MB", "GB", "TB"]
        var value = bytes
        var index = 0
        while value >= 1024, index < units.count - 1 {
            value /= 1024
            index += 1
        }
        return index == 0 ? "\(Int(value)) bytes" : String(format: "%.1f %@", value, units[index])
    }
}
