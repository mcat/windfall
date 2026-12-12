import Foundation
import WindfallKit
import WindfallRecall

/// One tldr example after `tools/tldr/import_tldr.py` converted it, before the
/// filters: a request from the example's description and a command with every
/// placeholder made concrete. One JSON object per line of the candidates file.
public struct TldrCandidate: Codable, Sendable, Hashable {
    public var request: String
    public var command: String
    public var tags: [String]
    /// The page inside the tldr repository's `pages` folder, e.g. `osx/caffeinate.md`.
    public var page: String
    /// The 1-based line of the example's command in that page.
    public var line: Int

    public init(request: String, command: String, tags: [String], page: String, line: Int) {
        self.request = request
        self.command = command
        self.tags = tags
        self.page = page
        self.line = line
    }

    /// "osx/caffeinate.md:12".
    public var source: String { "\(page):\(line)" }

    /// The stored record, with the risk level the classifier gave.
    func record(risk: RiskLevel) -> TldrLibrary.Record {
        TldrLibrary.Record(request: request, command: command, tags: tags, risk: risk, page: page, line: line)
    }

    /// The key the store uses to spot repeats.
    var dedupeKey: String {
        Recipe(request: request, command: command, risk: .safe).dedupeKey
    }
}
