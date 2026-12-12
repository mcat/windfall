import Foundation
import WindfallKit
@testable import WindfallApp

/// A tiny lock-protected box for recording calls from Sendable fakes.
final class Recorder<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func with<T>(_ body: (inout Value) -> T) -> T { lock.withLock { body(&value) } }
    var current: Value { lock.withLock { value } }
}

struct FakeRetriever: RecipeRetrieving {
    let recipes: [Recipe]
    let askedK = Recorder<[Int]>([])

    func top(_ k: Int, for request: String) -> [ScoredRecipe] {
        askedK.with { $0.append(k) }
        return recipes.prefix(k).map { ScoredRecipe(recipe: $0, score: 1) }
    }
}

struct FakeError: Error, LocalizedError {
    var errorDescription: String? { "boom" }
}

/// Returns scripted commands in order; a nil entry throws.
struct FakeGenerator: CommandGenerating {
    let name: String
    let source: ProposalSource
    let script: Recorder<[String?]>
    let requests = Recorder<[GenerationRequest]>([])
    let explanation: String?

    init(name: String = "on-device", source: ProposalSource = .onDevice, commands: [String?], explanation: String? = "it lists files") {
        self.name = name
        self.source = source
        self.script = Recorder(commands)
        self.explanation = explanation
    }

    var calls: Int { requests.current.count }

    func propose(_ request: GenerationRequest) async throws -> Proposal {
        requests.with { $0.append(request) }
        let next = script.with { $0.isEmpty ? nil : $0.removeFirst() }
        guard let command = next else { throw FakeError() }
        return Proposal(command: command, explanation: "does \(command)", source: source, examplesUsed: request.examples)
    }

    func explain(_ text: String, context: ShellContext) async throws -> String {
        guard let explanation else { throw FakeError() }
        return explanation
    }
}

/// Commands containing "bad" get an error; everything else is clean.
struct FakeValidator: CommandValidating {
    func validate(_ command: String) async -> [ValidationIssue] {
        command.contains("bad") ? [ValidationIssue(severity: .error, message: "bad flag", fixHint: "drop it")] : []
    }
}

/// "rm" is destructive, "mv" is caution, the rest is safe.
struct FakeClassifier: RiskClassifying {
    let assessed = Recorder<[String]>([])

    func assess(_ command: String) -> RiskAssessment {
        assessed.with { $0.append(command) }
        if command.hasPrefix("rm") { return RiskAssessment(level: .destructive, reasons: ["deletes files"]) }
        if command.hasPrefix("mv") { return RiskAssessment(level: .caution, reasons: ["moves files"]) }
        return RiskAssessment(level: .safe)
    }
}

struct FakeRunner: CommandRunning {
    let status: Int32
    let ran = Recorder<[String]>([])

    func run(_ command: String, cwd: String) -> Int32 {
        ran.with { $0.append(command) }
        return status
    }
}

struct FakeHistory: HistoryRecording {
    let recorded = Recorder<[String]>([])

    func record(request: String, command: String, risk: RiskLevel, context: ShellContext) throws {
        recorded.with { $0.append(command) }
    }
}

final class FakeUI: ApprovalPrompting {
    var keys: [KeyChoice]
    var edits: [String]
    var typedYes: Bool
    var copyWorks = true
    var shown: [(AgentResult, Bool)] = []
    var edited: [String] = []
    var typedPrompts: [String] = []
    var notices: [String] = []
    var keyPrompts = 0

    init(keys: [KeyChoice] = [], edits: [String] = [], typedYes: Bool = false) {
        self.keys = keys
        self.edits = edits
        self.typedYes = typedYes
    }

    func show(_ result: AgentResult, compact: Bool) { shown.append((result, compact)) }
    func showEdited(_ command: String, risk: RiskAssessment) { edited.append(command) }
    func askKey() -> KeyChoice {
        keyPrompts += 1
        return keys.isEmpty ? .cancel : keys.removeFirst()
    }
    func edit(_ command: String) -> String { edits.isEmpty ? command : edits.removeFirst() }
    func confirmTyped(_ command: String, risk: RiskAssessment) -> Bool {
        typedPrompts.append(command)
        return typedYes
    }
    func copy(_ command: String) -> Bool { copyWorks }
    func notice(_ message: String) { notices.append(message) }
}

func sampleContext() -> ShellContext {
    ShellContext(cwd: "/tmp", shell: "/bin/zsh", osVersion: "macOS 27.2.0")
}

func sampleRecipes() -> [Recipe] {
    (1...6).map { Recipe(request: "request \($0)", command: "cmd \($0)", risk: .safe) }
}

func result(_ command: String, risk: RiskAssessment = RiskAssessment(level: .safe)) -> AgentResult {
    AgentResult(
        proposal: Proposal(command: command, explanation: "", source: .onDevice),
        risk: risk, issues: [], attempts: 1, escalated: false
    )
}
