import Foundation
import WindfallKit
@testable import WindfallApp

// Fakes for the agent switches of roadmap items 12 and 14, next to the shared
// ones in Fakes.swift.

/// Returns fixed recipes with their scores for the first query, and the
/// recipes listed for any later query that contains one of `requery`'s keys.
struct ScoredRetriever: RecipeRetrieving {
    let recipes: [ScoredRecipe]
    var requery: [String: [Recipe]] = [:]
    let queries = Recorder<[String]>([])

    func top(_ k: Int, for request: String) -> [ScoredRecipe] {
        let isFirst = queries.with { queries in
            queries.append(request)
            return queries.count == 1
        }
        if !isFirst, let match = requery.keys.sorted().first(where: { request.contains($0) }) {
            return requery[match, default: []].prefix(k).map { ScoredRecipe(recipe: $0, score: 1) }
        }
        return Array(recipes.prefix(k))
    }
}

/// The golden rules (see `LoggingValidator.issues`) with every validated command recorded.
struct RulesValidator: CommandValidating {
    let validated = Recorder<[String]>([])

    func validate(_ command: String) async -> [ValidationIssue] {
        validated.with { $0.append(command) }
        return LoggingValidator.issues(command)
    }
}

/// Rewrites "--max-depth=1" to "-d 1", like the real BSD rewriter.
struct FakeRepairer: CommandRepairing {
    let seen = Recorder<[String]>([])

    func repair(_ command: String) -> CommandRepair {
        seen.with { $0.append(command) }
        guard command.contains("--max-depth=1") else { return CommandRepair(command: command) }
        return CommandRepair(
            command: command.replacingOccurrences(of: "--max-depth=1", with: "-d 1"),
            fixes: [AppliedFix(rule: "du --max-depth", before: "--max-depth=1", after: "-d 1")]
        )
    }
}

/// Placeholders not in the request and "./missing" paths are retryable; an
/// unknown command with no hint gets "use a built-in tool".
struct FakeAdvisor: RetryAdvising {
    func isRetryableWarning(_ issue: ValidationIssue, request: String) -> Bool {
        guard issue.severity == .warning else { return false }
        if issue.message.hasSuffix(" looks like a placeholder") {
            return !request.contains(issue.message.replacingOccurrences(of: " looks like a placeholder", with: ""))
        }
        return issue.message.hasPrefix("./missing")
    }

    func remediated(_ issue: ValidationIssue) -> ValidationIssue {
        guard issue.fixHint == nil, issue.message.hasSuffix(" is not installed") else { return issue }
        var out = issue
        out.fixHint = "use a built-in tool"
        return out
    }
}

/// Features with only the named agent switches on.
func features(_ on: WritableKeyPath<HarnessFeatures, Bool>...) -> HarnessFeatures {
    var features = HarnessFeatures.baseline
    for key in on { features[keyPath: key] = true }
    return features
}

/// Every agent switch on.
let allAgentSwitches = features(\.exactMatchShortcut, \.rankOneFallback, \.broadRetry, \.mechanicalFixes)
