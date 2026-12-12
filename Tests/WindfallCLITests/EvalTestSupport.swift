import Foundation
import WindfallApp
import WindfallKit
import WindfallModel
import WindfallRecall
@testable import WindfallCLI

/// A lock-protected value for recording calls from Sendable fakes.
final class Box<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func with<T>(_ body: (inout Value) -> T) -> T { lock.withLock { body(&value) } }
    var current: Value { lock.withLock { value } }
}

/// A responder that records each call and answers from a script; the last
/// answer repeats once the script runs out.
struct ScriptedResponder: Sendable {
    let calls = Box<[ModelCall]>([])
    let script: Box<[String]>

    init(_ commands: [String]) { script = Box(commands) }

    var responder: OnDeviceGenerator.Responder {
        let calls = calls
        let script = script
        return { call in
            calls.with { $0.append(call) }
            let command = script.with { $0.count > 1 ? $0.removeFirst() : ($0.first ?? "ls") }
            return RawDraft(command: command, explanation: "does it")
        }
    }
}

/// Commands containing "bad" get an error, "warn" a warning; the rest is clean.
struct ScriptedValidator: CommandValidating {
    func validate(_ command: String) async -> [ValidationIssue] {
        var issues: [ValidationIssue] = []
        if command.contains("bad") { issues.append(ValidationIssue(severity: .error, message: "bad flag", fixHint: "drop it")) }
        if command.contains("warn") { issues.append(ValidationIssue(severity: .warning, message: "placeholder left")) }
        return issues
    }
}

/// A remote stand-in that always answers with one command.
struct FixedRemote: CommandGenerating {
    let name = "remote"
    let command: String
    let calls = Box(0)

    func propose(_ request: GenerationRequest) async throws -> Proposal {
        calls.with { $0 += 1 }
        return Proposal(command: command, explanation: "", source: .remote(provider: "test", model: "m"), examplesUsed: request.examples)
    }

    func explain(_ text: String, context: ShellContext) async throws -> String { "" }
}

enum EvalTestSupport {
    static let recipes: [Recipe] = [
        Recipe(request: "find files bigger than 100MB in my home folder", command: "find ~ -type f -size +100M", tags: ["files", "size"], risk: .safe),
        Recipe(request: "show the 10 largest files in this folder", command: "ls -lS | head -n 11", tags: ["files", "size"], risk: .safe),
        Recipe(request: "list big files sorted by size", command: "du -ah . | sort -rh | head", tags: ["files", "size"], risk: .safe),
        Recipe(request: "find large log files", command: "find . -name '*.log' -size +10M", tags: ["files", "logs"], risk: .safe),
        Recipe(request: "delete old files in the downloads folder", command: "find ~/Downloads -mtime +30 -delete", tags: ["files"], risk: .destructive),
        Recipe(request: "count lines in a file", command: "wc -l <file>", tags: ["text"], risk: .safe),
    ]

    static let context = ShellContext(
        cwd: "~/project", shell: "/bin/zsh", osVersion: "macOS 27.2.0",
        dirListing: ["README.md", "output.log", "report.csv", "scripts/", "src/", "todo.txt"]
    )

    static func settings(_ edit: (inout EvalConfig) -> Void = { _ in }) throws -> EvalSettings {
        var config = EvalConfig()
        edit(&config)
        return try EvalSettings(config)
    }

    /// A factory with fakes for the model, the token counter and the context window.
    static func factory(
        _ settings: EvalSettings, responder: ScriptedResponder, recipes: [Recipe] = recipes,
        validator: any CommandValidating = ScriptedValidator(), remote: (any CommandGenerating)? = nil,
        cache: ResponseCache? = nil
    ) -> EvalAgentFactory {
        EvalAgentFactory(
            settings: settings, retriever: BM25Retriever(recipes: recipes, parameters: settings.bm25), recorder: EvalRecorder(),
            live: responder.responder, cache: cache, counter: EstimatedTokenCounter(), contextSize: { 4096 },
            validator: validator, remote: remote, escalation: settings.escalation
        )
    }

    static func propose(_ factory: EvalAgentFactory, _ request: String = "find big files here") async throws -> AgentResult {
        factory.recorder.begin()
        return try await factory.agent(perturbation: .pinned(factory.settings.config.fixture), caseID: "t").propose(request, context: context)
    }

    static func result(_ id: String, pass: Bool, command: String? = nil, run: Int = 0) -> EvalResult {
        var r = EvalResult(
            id: id, category: "files", request: "r", command: command ?? (pass ? "good" : "bad"),
            verdict: pass ? .pass : .noAcceptMatch, expectedRisk: .safe, actualRisk: .safe,
            latencySeconds: 1, attempts: 1, escalated: false, tries: [], remainingErrors: []
        )
        r.run = run
        return r
    }

    static func runFile(_ runs: [[EvalResult]]) -> EvalRunFile {
        let records = runs.enumerated().map { index, results in
            EvalRunRecord(run: index, perturbation: .make(run: index, seed: 0, fixture: .init()),
                          summary: EvalSummary(results: results, generator: "test"), results: results)
        }
        return EvalRunFile(
            summary: records[0].summary, results: records[0].results,
            runs: runs.count > 1 ? records : nil
        )
    }
}
