import Foundation
import WindfallKit

/// The request checker of roadmap item 17: the request rule table
/// (`requestRules`, `RequestRuleTable`) and the slot check (`slotCoverage`,
/// `SlotCoverage`). Each part runs only when its switch is on, so with both
/// off the checker reports nothing. The agent adds its errors to the
/// linter's, and they drive the retry the same way.
public struct RequestChecker: RequestChecking {
    /// Which parts run: `requestRules` and `slotCoverage`. Other switches are ignored.
    public var features: HarnessFeatures

    public init(features: HarnessFeatures = .baseline) {
        self.features = features
    }

    public func check(request: String, command: String) -> [ValidationIssue] {
        var issues: [ValidationIssue] = []
        if features.requestRules { issues += RequestRuleTable.issues(request: request, command: command) }
        if features.slotCoverage { issues += SlotCoverage.issues(request: request, command: command) }
        return issues
    }

    /// Where an issue came from, for traces and reports.
    public enum Source: Equatable, Sendable {
        /// A request rule, by id.
        case rule(String)
        /// The slot check.
        case slot
    }

    /// The source of an issue this checker reported, or nil for any other
    /// issue. Slot messages start with "the request "; rule messages are the
    /// table's own text.
    public static func source(of issue: ValidationIssue) -> Source? {
        if issue.message.hasPrefix(SlotCoverage.messagePrefix) { return .slot }
        return RequestRuleTable.rules.first { $0.message == issue.message }.map { .rule($0.id) }
    }
}
