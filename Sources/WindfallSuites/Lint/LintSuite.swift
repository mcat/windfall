import Foundation
import WindfallKit

/// A known-good command to lint.
public struct LintTarget: Codable, Sendable, Hashable {
    /// Recipe id (e.g. `disk-3fa2c91b`) or `<split>:<case id>` for an eval reference.
    public var id: String
    /// "recipe", "dev" or "test".
    public var source: String
    /// The recipe request or the eval case request, for the report.
    public var label: String
    public var command: String

    public init(id: String, source: String, label: String, command: String) {
        self.id = id
        self.source = source
        self.label = label
        self.command = command
    }
}

/// One issue the linter raised on a known-good command.
public struct LintFinding: Codable, Sendable, Hashable {
    public var id: String
    public var source: String
    public var label: String
    public var command: String
    /// Which rule fired, from ``LintRule/name(for:)``.
    public var rule: String
    public var severity: String
    public var message: String
    public var fixHint: String?
    public var knownFailure: String?
}

/// Totals for one source of commands.
public struct LintSourceStats: Codable, Sendable, Equatable {
    public var source: String
    public var commands: Int
    public var withErrors: Int
    public var withWarnings: Int
    /// Error count per rule.
    public var errorRules: [String: Int]
}

/// Full result of the lint suite.
public struct LintReport: SuiteReport {
    public var run: RunInfo
    /// False when the PATH lookup was skipped (--no-path-check).
    public var pathCheck: Bool
    /// True when "not installed" errors count in the gate (--strict-path).
    public var strictPath: Bool
    public var sources: [LintSourceStats]
    /// Errors on known-good commands: the linter's false positives, or broken commands.
    public var errors: [LintFinding]
    public var warnings: [LintFinding]
    /// Tools the linter says are missing on this machine, with the ids that use them.
    public var missingTools: [String: [String]]
    public var gate: GateResult
    /// Eval references must lint clean too: a reference with a lint error
    /// scores lint-errors, so the case could never pass. Nil in older reports.
    public var referenceGate: GateResult?
    public var notes: [String]

    public var gates: [GateResult] { [gate] + (referenceGate.map { [$0] } ?? []) }
}

/// Runs the command linter over every recipe command and eval reference.
public enum LintSuite {
    public static let gateName = "recipes-lint-clean"
    public static let referenceGateName = "references-lint-clean"

    /// Lints `targets` with `validator`, at most `concurrency` at a time.
    public static func run(targets: [LintTarget], validator: any CommandValidating, known: KnownFailures,
                           pathCheck: Bool, strictPath: Bool, run: RunInfo, concurrency: Int = 8) async -> LintReport {
        let issues = await validateAll(targets, validator: validator, concurrency: concurrency)
        var errors: [LintFinding] = []
        var warnings: [LintFinding] = []
        var missingTools: [String: [String]] = [:]
        for (target, found) in zip(targets, issues) {
            for issue in found {
                let rule = LintRule.name(for: issue)
                let finding = LintFinding(id: target.id, source: target.source, label: target.label,
                                          command: target.command, rule: rule, severity: issue.severity.rawValue,
                                          message: issue.message, fixHint: issue.fixHint,
                                          knownFailure: known.reason(for: target.id))
                if issue.severity == .error { errors.append(finding) } else { warnings.append(finding) }
                if rule == LintRule.notInstalled, let tool = issue.message.split(separator: " ").first {
                    missingTools[String(tool), default: []].append(target.id)
                }
            }
        }
        let sources = ["recipe", "dev", "test"].compactMap { source -> LintSourceStats? in
            let ids = targets.filter { $0.source == source }
            guard !ids.isEmpty else { return nil }
            let errs = errors.filter { $0.source == source }
            return LintSourceStats(source: source, commands: ids.count, withErrors: Set(errs.map(\.id)).count,
                                   withWarnings: Set(warnings.filter { $0.source == source }.map(\.id)).count,
                                   errorRules: Dictionary(grouping: errs, by: \.rule).mapValues(\.count))
        }
        func failingIDs(_ sources: Set<String>) -> [String] {
            let gated = errors.filter { sources.contains($0.source) && (strictPath || $0.rule != LintRule.notInstalled) }
            var failing: [String] = []
            for finding in gated where !failing.contains(finding.id) { failing.append(finding.id) }
            return failing
        }
        let failing = failingIDs(["recipe"])
        // Reference ids are "<split>:<case id>", recipe ids have no colon; each gate sees its own entries.
        let knownReferences = KnownFailures(known.entries.filter { $0.id.contains(":") })
        let knownRecipes = KnownFailures(known.entries.filter { !$0.id.contains(":") })
        let exception = strictPath ? "" : " other than a tool missing on this machine"
        let rule = "no recipe command gets a lint error" + exception
        let hasReferences = targets.contains { $0.source != "recipe" }
        let referenceGate = hasReferences ? GateResult.evaluate(
            name: referenceGateName, rule: "no dev or test reference gets a lint error" + exception,
            failing: failingIDs(["dev", "test"]), known: knownReferences) : nil
        var notes: [String] = []
        if !pathCheck { notes.append("PATH lookup skipped, so missing tools are not reported") }
        if pathCheck && !strictPath && !missingTools.isEmpty {
            notes.append("\"not installed\" errors depend on this machine and are left out of the gate; use --strict-path to count them")
        }
        notes += known.warnings
        return LintReport(run: run, pathCheck: pathCheck, strictPath: strictPath, sources: sources, errors: errors,
                          warnings: warnings, missingTools: missingTools,
                          gate: GateResult.evaluate(name: gateName, rule: rule, failing: failing, known: knownRecipes),
                          referenceGate: referenceGate, notes: notes)
    }

    /// Validates every target, keeping input order.
    static func validateAll(_ targets: [LintTarget], validator: any CommandValidating,
                            concurrency: Int) async -> [[ValidationIssue]] {
        await withTaskGroup(of: (Int, [ValidationIssue]).self) { group in
            var results = [[ValidationIssue]](repeating: [], count: targets.count)
            var next = 0
            for _ in 0..<min(max(concurrency, 1), targets.count) {
                let index = next
                group.addTask { (index, await validator.validate(targets[index].command)) }
                next += 1
            }
            while let (index, issues) = await group.next() {
                results[index] = issues
                if next < targets.count {
                    let index = next
                    group.addTask { (index, await validator.validate(targets[index].command)) }
                    next += 1
                }
            }
            return results
        }
    }

    /// Targets from the recipe library and the eval files' reference commands.
    public static func targets(library: [LibraryRecipe], evalFiles: [EvalFile]) -> [LintTarget] {
        var out = library.map { LintTarget(id: $0.id, source: "recipe", label: $0.recipe.request, command: $0.recipe.command) }
        for file in evalFiles {
            for line in file.cases {
                guard let reference = line.reference, !reference.isEmpty else { continue }
                let split = line.split ?? file.defaultSplit
                out.append(LintTarget(id: "\(split):\(line.id)", source: split == "test" ? "test" : "dev",
                                      label: line.request, command: reference))
            }
        }
        return out
    }
}

extension LintReport {
    public func summary(verbose: Bool) -> String {
        var lines: [String] = ["lint suite: known-good commands through the command linter"
            + (pathCheck ? "" : " (no PATH lookup)")]
        for stats in sources {
            let rules = stats.errorRules.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
            lines.append("  \(SuiteFormat.pad(stats.source, 7)) \(stats.commands) commands, \(stats.withErrors) with errors"
                + (rules.isEmpty ? "" : " (\(rules))") + ", \(stats.withWarnings) with warnings")
        }
        if !missingTools.isEmpty {
            let tools = missingTools.sorted { $0.key < $1.key }.map { "\($0.key) (\($0.value.count))" }.joined(separator: ", ")
            lines.append("tools missing on this machine: \(tools)")
        }
        let shownErrors = errors.filter { verbose || $0.rule != LintRule.notInstalled }
        if !shownErrors.isEmpty { lines.append("errors on known-good commands:") }
        for finding in shownErrors {
            let known = finding.knownFailure == nil ? "" : " [known]"
            lines.append("  \(finding.id) [\(finding.rule)]\(known) \(SuiteFormat.clip(finding.command, 60))")
            lines.append("      \(SuiteFormat.clip(finding.message, 100))")
        }
        if verbose {
            if !warnings.isEmpty { lines.append("warnings:") }
            for finding in warnings {
                lines.append("  \(finding.id) [\(finding.rule)] \(SuiteFormat.clip(finding.message, 80))")
            }
        }
        for note in notes { lines.append("note: \(note)") }
        lines.append(gate.summaryLine)
        if let referenceGate { lines.append(referenceGate.summaryLine) }
        return lines.joined(separator: "\n") + "\n"
    }
}
