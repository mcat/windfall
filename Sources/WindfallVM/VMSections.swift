import Foundation

/// The output of a step of the VM library, by section: each section starts
/// with a line `@@wf NAME@@` and runs to the next one.
public struct VMSections: Sendable, Equatable {
    public var sections: [String: String]
    /// Text before the first section.
    public var preamble: String

    static let marker = "@@wf "

    public init(_ output: String) {
        var sections: [String: String] = [:]
        var current: String?
        var body: [Substring] = []
        var preamble: [Substring] = []
        func flush() {
            if let current { sections[current] = body.joined(separator: "\n") }
        }
        for line in output.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix(Self.marker), line.hasSuffix("@@"), line.count > Self.marker.count + 2 {
                flush()
                current = String(line.dropFirst(Self.marker.count).dropLast(2))
                body = []
            } else if current == nil {
                preamble.append(line)
            } else {
                body.append(line)
            }
        }
        flush()
        self.sections = sections
        self.preamble = preamble.joined(separator: "\n")
    }

    public subscript(_ name: String) -> String? { sections[name] }

    /// A section's text without the newline the step printed after it.
    public func text(_ name: String) -> String? {
        sections[name].map { $0.hasSuffix("\n") ? String($0.dropLast()) : $0 }
    }

    /// A section holding base64, decoded; nil when absent or not base64.
    public func data(_ name: String) -> Data? {
        guard let text = sections[name] else { return nil }
        let joined = text.split(whereSeparator: \.isWhitespace).joined()
        return Data(base64Encoded: joined)
    }

    /// True when the step got to its last line.
    public var finished: Bool { sections["ok"] != nil }
}

/// A job for a step: `KEY BASE64` lines, which `wf_job` decodes into files.
public struct VMJob: Sendable, Equatable {
    public private(set) var lines: [String] = []

    public init() {}

    /// Adds a field. Keys are upper-case letters, digits and underscores.
    public mutating func set(_ key: String, _ value: Data) {
        precondition(key.range(of: "^[A-Z0-9_]+$", options: .regularExpression) != nil, "bad job key \(key)")
        lines.append(key + " " + value.base64EncodedString())
    }

    public mutating func set(_ key: String, _ text: String) {
        set(key, Data(text.utf8))
    }

    /// Numbered fields, `PROBE_0001` and on, so the VM reads them in order.
    public mutating func setList(_ prefix: String, _ texts: [String]) {
        for (index, text) in texts.enumerated() {
            set(prefix + "_" + String(format: "%04d", index + 1), text)
        }
    }

    public var data: Data { Data((lines.joined(separator: "\n") + "\n").utf8) }
}
