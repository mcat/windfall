import Foundation

/// The times grading fixtures are given, so `ls -t`, `find -mtime` and
/// `git log --since` give the same answer on every run of a day.
///
/// Default fixture times count from ``anchor``, 00:00 UTC of the day grading
/// started, in whole days for older files and minutes for today's. They
/// therefore stay the same all day, `find -mtime N` (which counts whole
/// days) gives the same answer at any hour, and cached reference results hold
/// until midnight UTC. The sandbox runs with TZ=UTC, so its "today" is the
/// anchor's day.
///
/// A case's own `mtimes` count from ``start``, the moment grading started,
/// as the research report asks ("touch -t relative to the run start").
/// Such a case is cached for one grading run only.
struct FixtureClock: Sendable, Hashable, Codable {
    /// When grading started.
    var start: Date
    /// 00:00 UTC of the start day.
    var anchor: Date

    init(start: Date = Date()) {
        self.start = start
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        anchor = calendar.startOfDay(for: start)
    }

    /// A parsed time from a case's `mtimes`.
    enum Spec: Sendable, Equatable {
        /// Seconds from the start of grading, negative for the past.
        case relative(Double)
        case absolute(Date)
    }

    /// Reads "-3d", "+90m", "-2h", "-30s", "-1w", "now", a `touch -t` stamp
    /// ([[CC]YY]MMDDhhmm[.SS], UTC) or an ISO 8601 time such as 2026-01-01T12:00:00Z.
    static func parse(_ text: String) -> Spec? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed == "now" { return .relative(0) }
        if let first = trimmed.first, first == "+" || first == "-", let unit = trimmed.last {
            // No unit means seconds.
            let factor = unit.isNumber ? 1.0 : ["s": 1.0, "m": 60, "h": 3600, "d": 86400, "w": 604_800][String(unit)]
            let number = unit.isNumber ? trimmed.dropFirst() : trimmed.dropFirst().dropLast()
            guard let factor, let amount = Double(number), amount >= 0 else { return nil }
            return .relative((first == "-" ? -amount : amount) * factor)
        }
        if let date = touchStamp(trimmed) { return .absolute(date) }
        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: trimmed) { return .absolute(date) }
        return nil
    }

    /// True when `text` counts from the start of grading, so results depend on the moment.
    static func isRelative(_ text: String) -> Bool {
        if case .relative = parse(text) { return true }
        return false
    }

    /// A `touch -t` stamp in UTC: MMDDhhmm (the current year), YYMMDDhhmm or CCYYMMDDhhmm, with optional .SS.
    static func touchStamp(_ text: String, now: Date = Date()) -> Date? {
        var digits = text
        var seconds = 0
        if let dot = text.firstIndex(of: ".") {
            guard let value = Int(text[text.index(after: dot)...]), text.distance(from: dot, to: text.endIndex) == 3 else { return nil }
            seconds = value
            digits = String(text[..<dot])
        }
        guard digits.allSatisfy(\.isASCII), digits.allSatisfy(\.isNumber), [8, 10, 12].contains(digits.count) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let values = stride(from: 0, to: digits.count, by: 2).map { offset -> Int in
            let start = digits.index(digits.startIndex, offsetBy: offset)
            return Int(digits[start..<digits.index(start, offsetBy: 2)])!
        }
        var parts = DateComponents()
        switch values.count {
        case 4: parts.year = calendar.component(.year, from: now)
        case 5: parts.year = values[0] >= 69 ? 1900 + values[0] : 2000 + values[0]
        default: parts.year = values[0] * 100 + values[1]
        }
        let tail = Array(values.suffix(4))
        parts.month = tail[0]
        parts.day = tail[1]
        parts.hour = tail[2]
        parts.minute = tail[3]
        parts.second = seconds
        guard (1...12).contains(tail[0]), (1...31).contains(tail[1]), tail[2] < 24, tail[3] < 60, seconds < 62 else { return nil }
        return calendar.date(from: parts)
    }

    /// The date of a case time, or nil when it cannot be read.
    func date(_ text: String) -> Date? {
        switch Self.parse(text) {
        case .relative(let seconds): start.addingTimeInterval(seconds)
        case .absolute(let date): date
        case nil: nil
        }
    }

    /// A default fixture time: `seconds` from the anchor. Times later today
    /// are held at the start, so no file is in the future.
    func defaultDate(_ seconds: Int) -> Date {
        let date = anchor.addingTimeInterval(Double(seconds))
        return seconds > 0 ? min(date, start) : date
    }

    /// The anchor's day as yyyy-MM-dd, for cache keys and reports.
    var anchorDay: String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        return formatter.string(from: anchor)
    }
}
