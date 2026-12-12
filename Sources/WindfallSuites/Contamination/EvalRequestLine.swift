import Foundation

/// The fields of an eval case (Evals/dev.jsonl, Evals/test.jsonl) that the
/// suites read. Decoded here instead of with WindfallCLI's EvalCase, so this
/// module does not depend on the CLI; other fields are ignored.
public struct EvalRequestLine: Codable, Sendable, Hashable {
    public var id: String
    public var request: String
    /// "dev" or "test". Missing in older files.
    public var split: String?
    /// Reporting slices such as "measure" or "in-library".
    public var slices: [String]?
    /// One known-correct command, when the case has one.
    public var reference: String?
    public var category: String?
    /// The case's patterns, for the command-level contamination check.
    public var acceptAny: [String]?
    public var rejectAll: [String]?
    /// The case kind (roadmap items 8 and 9): nil or "command" for a plain
    /// command case, "answer" for a question about output, which asks for no
    /// command and is left out of the request and slice checks.
    public var kind: String?

    public init(id: String, request: String, split: String? = nil, slices: [String]? = nil, reference: String? = nil,
                category: String? = nil, acceptAny: [String]? = nil, rejectAll: [String]? = nil, kind: String? = nil) {
        self.id = id
        self.request = request
        self.split = split
        self.slices = slices
        self.reference = reference
        self.category = category
        self.acceptAny = acceptAny
        self.rejectAll = rejectAll
        self.kind = kind
    }

    /// An answer case may leave out `request`; it then reads as its question, or "?".
    public init(from decoder: any Decoder) throws {
        enum Keys: String, CodingKey { case id, request, split, slices, reference, category, acceptAny, rejectAll, kind, question }
        let c = try decoder.container(keyedBy: Keys.self)
        let kind = try c.decodeIfPresent(String.self, forKey: .kind)
        let request: String
        if kind == Self.answerKind, !c.contains(.request) {
            request = try c.decodeIfPresent(String.self, forKey: .question) ?? "?"
        } else {
            request = try c.decode(String.self, forKey: .request)
        }
        self.init(id: try c.decode(String.self, forKey: .id), request: request,
                  split: try c.decodeIfPresent(String.self, forKey: .split),
                  slices: try c.decodeIfPresent([String].self, forKey: .slices),
                  reference: try c.decodeIfPresent(String.self, forKey: .reference),
                  category: try c.decodeIfPresent(String.self, forKey: .category),
                  acceptAny: try c.decodeIfPresent([String].self, forKey: .acceptAny),
                  rejectAll: try c.decodeIfPresent([String].self, forKey: .rejectAll), kind: kind)
    }

    public static let answerKind = "answer"

    /// True for an answer case (`kind: "answer"`).
    public var isAnswer: Bool { kind == Self.answerKind }

    /// True when the case is held out: split "test" or slice "measure".
    public var isHeldOut: Bool {
        split == "test" || (slices ?? []).contains("measure")
    }
}

/// An eval file the suites read, with the split assumed when a line has none.
public struct EvalFile: Sendable, Equatable {
    public var path: String
    /// "dev" for dev.jsonl, "test" for test.jsonl.
    public var defaultSplit: String
    public var cases: [EvalRequestLine]
    /// True for the case files roadmap items 8 and 9 add (dev-context,
    /// dev-traps, dev-synth, dev-seeded and answer.jsonl): none of their cases may be
    /// held out, and their requests must stay away from held-out requests.
    public var added: Bool

    public init(path: String, defaultSplit: String, cases: [EvalRequestLine], added: Bool = false) {
        self.path = path
        self.added = added
        self.defaultSplit = defaultSplit
        self.cases = cases.map { line in
            var copy = line
            if copy.split == nil { copy.split = defaultSplit }
            return copy
        }
    }

    /// Loads `url` when it exists; nil when it does not.
    public static func loadIfPresent(_ url: URL, display: String, defaultSplit: String, added: Bool = false) throws -> EvalFile? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return EvalFile(path: display, defaultSplit: defaultSplit,
                        cases: try JSONLines.load(EvalRequestLine.self, from: url), added: added)
    }

    /// The file without its answer cases, for checks of command requests.
    public var commandCases: EvalFile {
        var copy = self
        copy.cases = cases.filter { !$0.isAnswer }
        return copy
    }
}
