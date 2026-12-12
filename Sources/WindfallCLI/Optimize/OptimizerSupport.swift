import Foundation
import WindfallModel
import WindfallRecall

/// Errors the optimizer reports before it runs anything live.
public enum OptimizerError: Error, LocalizedError, Equatable, Sendable {
    case message(String)
    case budgetExhausted

    public var errorDescription: String? {
        switch self {
        case .message(let text): return text
        case .budgetExhausted: return "the optimizer's case-evaluation budget is exhausted"
        }
    }
}

/// The four text components GEPA may edit. Each maps to one EvalConfig file key.
public enum OptimizerComponent: String, Codable, Sendable, CaseIterable {
    case prompt
    case exampleTemplate
    case retryTemplate
    case synonyms

    /// The file name inside a candidate directory.
    public var fileName: String {
        switch self {
        case .prompt: return "prompt.txt"
        case .exampleTemplate: return "example-template.txt"
        case .retryTemplate: return "retry-template.txt"
        case .synonyms: return "synonyms.json"
        }
    }
}

/// The four externalized text components of one candidate.
public struct OptimizerTextComponents: Codable, Sendable, Hashable {
    public var prompt: String
    public var exampleTemplate: String
    public var retryTemplate: String
    public var synonyms: SynonymTable

    public init(prompt: String, exampleTemplate: String, retryTemplate: String, synonyms: SynonymTable) {
        self.prompt = prompt
        self.exampleTemplate = exampleTemplate
        self.retryTemplate = retryTemplate
        self.synonyms = synonyms
    }

    /// Canonical JSON for the synonym table, the same bytes the candidate file holds.
    public static func synonymText(_ table: SynonymTable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(table), as: UTF8.self)
    }

    public func text(for component: OptimizerComponent) throws -> String {
        switch component {
        case .prompt: return prompt
        case .exampleTemplate: return exampleTemplate
        case .retryTemplate: return retryTemplate
        case .synonyms: return try Self.synonymText(synonyms)
        }
    }

    public mutating func set(_ text: String, for component: OptimizerComponent) throws {
        switch component {
        case .prompt: prompt = text
        case .exampleTemplate: exampleTemplate = text
        case .retryTemplate: retryTemplate = text
        case .synonyms:
            let table: SynonymTable
            do {
                table = try JSONDecoder().decode(SynonymTable.self, from: Data(text.utf8))
            } catch {
                throw OptimizerError.message("synonym edit is not a synonym table: \(error.localizedDescription)")
            }
            guard !(table.phrases.isEmpty && table.groups.isEmpty) else {
                throw OptimizerError.message("synonym edit leaves the table empty")
            }
            synonyms = table
        }
    }

    public func allTexts() throws -> [String] {
        [prompt, exampleTemplate, retryTemplate, try Self.synonymText(synonyms)]
    }
}

/// One candidate: its exported files, its config and its lineage.
public struct OptimizerCandidate: Sendable, Hashable {
    public var id: String
    public var generation: Int
    public var parentID: String?
    public var directory: URL
    public var configURL: URL
    public var components: OptimizerTextComponents
}