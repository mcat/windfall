import Foundation
import WindfallKit

/// One generator call and what the linter said about it.
public struct TraceEntry: Sendable, Hashable {
    public var generator: String
    public var command: String
    public var issues: [ValidationIssue]
}

/// Collects every attempt the agent makes, for --verbose and eval failure reports.
public final class AttemptTrace: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [TraceEntry] = []

    public init() {}

    /// Every attempt so far, oldest first.
    public var entries: [TraceEntry] { lock.withLock { items } }

    /// Forgets all attempts.
    public func reset() { lock.withLock { items.removeAll() } }

    func recordProposal(_ command: String, generator: String) {
        lock.withLock { items.append(TraceEntry(generator: generator, command: command, issues: [])) }
    }

    func recordIssues(_ issues: [ValidationIssue], for command: String) {
        lock.withLock {
            if let i = items.lastIndex(where: { $0.command == command }) { items[i].issues = issues }
        }
    }
}

/// A generator that records each proposal in a trace.
struct TracingGenerator: CommandGenerating {
    let inner: any CommandGenerating
    let trace: AttemptTrace

    var name: String { inner.name }

    func propose(_ request: GenerationRequest) async throws -> Proposal {
        let proposal = try await inner.propose(request)
        trace.recordProposal(proposal.command, generator: inner.name)
        return proposal
    }

    func explain(_ text: String, context: ShellContext) async throws -> String {
        try await inner.explain(text, context: context)
    }
}

/// A validator that records its findings in a trace.
struct TracingValidator: CommandValidating {
    let inner: any CommandValidating
    let trace: AttemptTrace

    func validate(_ command: String) async -> [ValidationIssue] {
        let issues = await inner.validate(command)
        trace.recordIssues(issues, for: command)
        return issues
    }

    func validate(_ command: String, context: ShellContext) async -> [ValidationIssue] {
        let issues = await inner.validate(command, context: context)
        trace.recordIssues(issues, for: command)
        return issues
    }
}

/// A generator call that took longer than its limit.
struct GenerationTimeout: Error, LocalizedError {
    var generator: String
    var seconds: Int
    var errorDescription: String? { "\(generator) did not answer within \(seconds) s" }
}

/// Gives up on a generator call after a time limit. The on-device model
/// occasionally stalls for minutes when the system is busy.
struct TimeLimitedGenerator: CommandGenerating {
    let inner: any CommandGenerating
    let seconds: Int

    var name: String { inner.name }

    func propose(_ request: GenerationRequest) async throws -> Proposal {
        try await limit { try await inner.propose(request) }
    }

    func explain(_ text: String, context: ShellContext) async throws -> String {
        try await limit { try await inner.explain(text, context: context) }
    }

    private func limit<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let name = inner.name
        let seconds = seconds
        return try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw GenerationTimeout(generator: name, seconds: seconds)
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw GenerationTimeout(generator: name, seconds: seconds) }
            return first
        }
    }
}
