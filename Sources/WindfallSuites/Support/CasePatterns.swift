import Foundation

/// Scores a command against an eval case's `acceptAny` and `rejectAll`
/// regexes, with NSRegularExpression, unanchored. This is the one scorer:
/// `windfall eval` (EvalScorer) and the contamination suite both use it.
public struct CasePatterns: Sendable {
    /// The outcome of matching one command.
    public enum Verdict: Sendable, Hashable {
        case pass
        /// None of the acceptAny patterns matched.
        case noAcceptMatch
        /// A rejectAll pattern matched. Rejects win over accepts.
        case rejected(pattern: String)
        /// A pattern does not compile.
        case badPattern(String)

        public var passed: Bool { self == .pass }
    }

    private enum Compiled: @unchecked Sendable {
        case regex(String, NSRegularExpression)
        case bad(String)

        init(_ pattern: String) {
            if let regex = try? NSRegularExpression(pattern: pattern) { self = .regex(pattern, regex) } else { self = .bad(pattern) }
        }
    }

    private let accept: [Compiled]
    private let reject: [Compiled]

    /// Compiles the patterns once, for scoring many commands against one case.
    public init(acceptAny: [String], rejectAll: [String]) {
        accept = acceptAny.map(Compiled.init)
        reject = rejectAll.map(Compiled.init)
    }

    public func verdict(for command: String) -> Verdict {
        for pattern in reject {
            switch pattern {
            case .bad(let text): return .badPattern(text)
            case .regex(let text, let regex): if Self.matches(regex, command) { return .rejected(pattern: text) }
            }
        }
        for pattern in accept {
            switch pattern {
            case .bad(let text): return .badPattern(text)
            case .regex(_, let regex): if Self.matches(regex, command) { return .pass }
            }
        }
        return .noAcceptMatch
    }

    public static func verdict(for command: String, acceptAny: [String], rejectAll: [String]) -> Verdict {
        CasePatterns(acceptAny: acceptAny, rejectAll: rejectAll).verdict(for: command)
    }

    static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}
