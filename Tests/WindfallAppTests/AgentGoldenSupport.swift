import CryptoKit
import Foundation
import WindfallKit
@testable import WindfallApp

// Golden transcripts of the agent loop. Every fake writes to one shared log,
// so a transcript records each call the agent makes, in order, with its
// arguments, followed by the result. The data in AgentGoldenData.swift was
// recorded from the agent before roadmap items 12 and 14 were added, and the
// tests check that the agent with every one of those switches off still
// produces the same transcripts.

/// The shared, ordered event log of one scenario.
typealias EventLog = Recorder<[String]>

/// Quotes a string the way Swift prints it, so transcripts are unambiguous.
func goldenQuote(_ text: String?) -> String {
    text.map { String(reflecting: $0) } ?? "nil"
}

/// Returns its recipes in order, with their scores, and logs every query.
struct LoggingRetriever: RecipeRetrieving {
    let recipes: [ScoredRecipe]
    let log: EventLog

    func top(_ k: Int, for request: String) -> [ScoredRecipe] {
        log.with { $0.append("retrieve k=\(k) query=\(goldenQuote(request))") }
        return Array(recipes.prefix(k))
    }
}

/// Returns scripted commands in order and logs each request; a nil entry or an
/// empty script throws.
struct LoggingGenerator: CommandGenerating {
    let name: String
    let source: ProposalSource
    let script: Recorder<[String?]>
    let log: EventLog

    init(name: String, source: ProposalSource, script: [String?], log: EventLog) {
        self.name = name
        self.source = source
        self.script = Recorder(script)
        self.log = log
    }

    func propose(_ request: GenerationRequest) async throws -> Proposal {
        let feedback = request.feedback.map { "\($0.severity.rawValue):\($0.message):\($0.fixHint ?? "-")" }
        log.with {
            $0.append("propose \(name) request=\(goldenQuote(request.request)) cwd=\(goldenQuote(request.context.cwd)) "
                + "examples=\(request.examples.map(\.request)) feedback=\(feedback) previous=\(goldenQuote(request.previousCommand))")
        }
        let next = script.with { $0.isEmpty ? nil : $0.removeFirst() }
        guard let command = next else {
            log.with { $0.append("throw \(name)") }
            throw FakeError()
        }
        return Proposal(command: command, explanation: "does \(command)", source: source, examplesUsed: request.examples)
    }

    func explain(_ text: String, context: ShellContext) async throws -> String { "explains \(text)" }
}

/// Lint rules keyed on words in the command, shaped like the real linter's
/// messages so that the retry advisor and the repairer have something to act on:
/// - each word starting with "bad" is an error;
/// - "nosuchtool" is an unknown command with no install hint;
/// - "--max-depth" is a GNU-only flag;
/// - "<file>" and "example.com" are placeholders (warnings);
/// - a command word starting with "./missing" is a path that does not exist (warning).
struct LoggingValidator: CommandValidating {
    let log: EventLog

    func validate(_ command: String) async -> [ValidationIssue] {
        log.with { $0.append("validate \(goldenQuote(command))") }
        return Self.issues(command)
    }

    static func issues(_ command: String) -> [ValidationIssue] {
        let words = command.split(separator: " ").map(String.init)
        var issues: [ValidationIssue] = []
        for word in words where word.hasPrefix("bad") {
            issues.append(ValidationIssue(severity: .error, message: "\(word) is a bad flag", fixHint: "drop \(word)"))
        }
        if words.contains("nosuchtool") {
            issues.append(ValidationIssue(severity: .error, message: "nosuchtool is not installed", fixHint: nil))
        }
        if words.contains(where: { $0.hasPrefix("--max-depth") }) {
            issues.append(ValidationIssue(severity: .error, message: "du on macOS has no --max-depth option",
                                          fixHint: "use du -d 1 instead of --max-depth"))
        }
        for placeholder in ["<file>", "example.com"] where command.contains(placeholder) {
            issues.append(ValidationIssue(severity: .warning, message: "\(placeholder) looks like a placeholder",
                                          fixHint: "replace \(placeholder) with a real value"))
        }
        if let first = words.first, first.hasPrefix("./missing") {
            issues.append(ValidationIssue(severity: .warning, message: "\(first) does not exist or is not executable",
                                          fixHint: "check the path, or run it with sh \(first)"))
        }
        return issues
    }
}

/// "rm" is destructive, "mv" is caution, the rest is safe. Logs every command it rates.
struct LoggingClassifier: RiskClassifying {
    let log: EventLog

    func assess(_ command: String) -> RiskAssessment {
        log.with { $0.append("assess \(goldenQuote(command))") }
        if command.hasPrefix("rm") { return RiskAssessment(level: .destructive, reasons: ["deletes files"]) }
        if command.hasPrefix("mv") { return RiskAssessment(level: .caution, reasons: ["moves files"]) }
        return RiskAssessment(level: .safe)
    }
}

/// One run of the agent: what it is given and how it is configured.
struct GoldenScenario: Sendable {
    var name: String
    var request: String
    var recipes: [ScoredRecipe]
    var primary: [String?]
    /// Nil means no remote generator.
    var remote: [String?]?
    var escalation: EscalationPolicy
    var retry: RetryPolicy
    var fallsBackOnRemoteError: Bool
    var exampleLimit = Agent.exampleCount
}

/// Builds the agent for a scenario. `configure` lets a test add switches or
/// dependencies on top of the logging fakes.
typealias GoldenAgentBuilder = @Sendable (_ scenario: GoldenScenario, _ parts: GoldenParts) -> Agent

/// The logging fakes of one scenario run.
struct GoldenParts: Sendable {
    let log: EventLog
    let retriever: LoggingRetriever
    let primary: LoggingGenerator
    let remote: LoggingGenerator?
    let validator: LoggingValidator
    let classifier: LoggingClassifier
    let progress: @Sendable (AgentProgress) -> Void
}

enum Golden {
    /// The agent exactly as before items 12 and 14: the original initializer arguments only.
    static let legacyBuilder: GoldenAgentBuilder = { scenario, parts in
        Agent(
            retriever: parts.retriever, primary: parts.primary, remote: parts.remote,
            validator: parts.validator, classifier: parts.classifier, escalation: scenario.escalation,
            progress: parts.progress, exampleLimit: scenario.exampleLimit, retry: scenario.retry,
            fallsBackOnRemoteError: scenario.fallsBackOnRemoteError
        )
    }

    /// Runs one scenario and returns its transcript.
    static func transcript(_ scenario: GoldenScenario, builder: GoldenAgentBuilder) async -> String {
        await run(scenario, builder: builder).transcript
    }

    /// Runs one scenario and returns its transcript and the result, if there was one.
    static func run(_ scenario: GoldenScenario, builder: GoldenAgentBuilder) async -> (transcript: String, result: AgentResult?) {
        let log = EventLog([])
        let parts = GoldenParts(
            log: log,
            retriever: LoggingRetriever(recipes: scenario.recipes, log: log),
            primary: LoggingGenerator(name: "on-device", source: .onDevice, script: scenario.primary, log: log),
            remote: scenario.remote.map {
                LoggingGenerator(name: "fm/pcc", source: .remote(provider: "fm", model: "pcc"), script: $0, log: log)
            },
            validator: LoggingValidator(log: log),
            classifier: LoggingClassifier(log: log),
            progress: { step in log.with { $0.append("progress \(step)") } }
        )
        let agent = builder(scenario, parts)
        var outcome: AgentResult?
        do {
            let result = try await agent.propose(scenario.request, context: goldenContext())
            log.with { $0 += describe(result) }
            outcome = result
        } catch {
            log.with { $0.append("threw \(type(of: error)): \(error.localizedDescription)") }
        }
        return (log.current.joined(separator: "\n"), outcome)
    }

    /// The result fields that existed before items 12 and 14, one line per field group.
    static func describe(_ result: AgentResult) -> [String] {
        var lines = [
            "result command=\(goldenQuote(result.proposal.command)) explanation=\(goldenQuote(result.proposal.explanation))",
            "result source=\(result.proposal.source) examples=\(result.proposal.examplesUsed.map(\.request))",
            "result risk=\(result.risk.level.rawValue) reasons=\(result.risk.reasons)",
            "result attempts=\(result.attempts) escalated=\(result.escalated) escalationError=\(goldenQuote(result.escalationError))",
        ]
        for issue in result.issues {
            lines.append("result issue \(issue.severity.rawValue) \(goldenQuote(issue.message)) fix=\(goldenQuote(issue.fixHint))")
        }
        return lines
    }

    /// The first 16 hex digits of the transcript's SHA-256.
    static func digest(_ transcript: String) -> String {
        SHA256.hash(data: Data(transcript.utf8)).map { String(format: "%02x", $0) }.joined().prefix(16).description
    }

    static func goldenContext() -> ShellContext {
        ShellContext(cwd: "~/project", shell: "/bin/zsh", osVersion: "macOS 27.2.0", dirListing: ["notes.txt", "src/"])
    }

    /// Recipes for the scenarios.
    static func recipes(_ variant: String) -> [ScoredRecipe] {
        let sample = (1...6).map { ScoredRecipe(recipe: Recipe(request: "request \($0)", command: "cmd \($0)", risk: .safe), score: 1) }
        switch variant {
        case "none":
            return []
        case "scored":
            // Rank 1 by score is "request 2", which ties with "request 3" and comes first.
            let scores = [2.0, 5.0, 5.0, 1.0, 0.5, 0.25]
            return zip(sample, scores).map { ScoredRecipe(recipe: $0.recipe, score: $1) }
        case "bad-recipe":
            var first = sample
            first[0] = ScoredRecipe(recipe: Recipe(request: "request bad", command: "cmd bad", risk: .safe), score: 3)
            return first
        default:
            return sample
        }
    }

    static let requests: [(variant: String, request: String)] = [
        ("plain", "list files"),
        ("exact", "  Request   1?  "),
        ("scored", "request 3"),
        ("bad-recipe", "Request bad."),
        ("none", "list files"),
    ]

    static let primaryScripts: [(label: String, script: [String?])] = [
        ("clean", ["ls -la"]),
        ("fixed-by-retry", ["ls bad", "ls"]),
        ("still-bad", ["ls bad", "ls bad2"]),
        ("worse-retry", ["ls bad", "ls bad bad2"]),
        ("better-retry", ["ls bad bad2", "ls bad"]),
        ("throws", [nil]),
        ("retry-throws", ["a bad", nil]),
        ("throws-then-ok", [nil, "ls"]),
        ("placeholder", ["cat <file>", "cat notes.txt"]),
        ("placeholder-then-error", ["cat <file>", "cat bad"]),
        ("request-placeholder", ["dig example.com", "dig other.org"]),
        ("missing-path", ["./missing/run.sh", "sh run.sh"]),
        ("not-installed", ["nosuchtool -x", "ls"]),
        ("gnu-flag", ["du --max-depth=1 .", "du -d 1 ."]),
        ("gnu-flag-and-bad", ["du --max-depth=1 bad", "du bad"]),
        ("risky", ["mv bad", "rm -r build"]),
        ("three-bad", ["a bad", "b bad", "c bad"]),
    ]

    static let environments: [(label: String, escalation: EscalationPolicy, remote: [String?]?, fallsBack: Bool)] = [
        ("never", .never, nil, true),
        ("never-remote", .never, ["remote ok"], true),
        ("onFailure-noremote", .onFailure, nil, true),
        ("onFailure-ok", .onFailure, ["remote ok"], true),
        ("onFailure-bad", .onFailure, ["remote bad"], true),
        ("onFailure-throws", .onFailure, [nil], true),
        ("always-ok", .always, ["remote ok", "remote ok2"], true),
        ("always-bad", .always, ["remote bad", "remote ok"], true),
        ("always-throws-fallback", .always, [nil], true),
        ("always-throws-nofallback", .always, [nil], false),
        ("always-noremote", .always, nil, true),
    ]

    static let retries: [(label: String, policy: RetryPolicy)] = [
        ("standard", .standard),
        ("none", RetryPolicy(maxRetries: 0)),
        ("two", RetryPolicy(maxRetries: 2)),
        ("warnings", RetryPolicy(maxRetries: 1, triggers: [.error, .warning])),
    ]

    /// Every scenario, in a fixed order with unique names.
    static func scenarios() -> [GoldenScenario] {
        var out: [GoldenScenario] = []
        for (variant, request) in requests {
            for (scriptLabel, script) in primaryScripts {
                for env in environments {
                    for (retryLabel, policy) in retries {
                        out.append(GoldenScenario(
                            name: "\(variant)/\(scriptLabel)/\(env.label)/\(retryLabel)",
                            request: request, recipes: recipes(variant), primary: script, remote: env.remote,
                            escalation: env.escalation, retry: policy, fallsBackOnRemoteError: env.fallsBack
                        ))
                    }
                }
            }
        }
        // A smaller example limit, to show that the shortcut and fallback never widen retrieval.
        for (scriptLabel, script) in primaryScripts {
            out.append(GoldenScenario(
                name: "plain/\(scriptLabel)/never/standard/k2", request: "list files", recipes: recipes("plain"),
                primary: script, remote: nil, escalation: .never, retry: .standard, fallsBackOnRemoteError: true,
                exampleLimit: 2
            ))
        }
        return out
    }

    /// Scenarios whose full transcript is kept in the golden data for reading.
    static let readable: [String] = [
        "plain/clean/never/standard",
        "plain/fixed-by-retry/never/standard",
        "plain/worse-retry/never/standard",
        "plain/placeholder/never/standard",
        "plain/placeholder/never/warnings",
        "plain/not-installed/never/standard",
        "plain/gnu-flag/never/standard",
        "plain/still-bad/onFailure-ok/standard",
        "plain/retry-throws/onFailure-throws/standard",
        "plain/throws/always-throws-fallback/standard",
        "exact/clean/never/standard",
        "exact/still-bad/never/standard",
        "scored/still-bad/never/standard",
        "bad-recipe/clean/never/standard",
        "none/still-bad/never/standard",
        "plain/three-bad/never/two",
    ]

    /// Parses `name digest` lines.
    static func parseDigests(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ")
            guard parts.count == 2 else { continue }
            out[String(parts[0])] = String(parts[1])
        }
        return out
    }

    /// Writes AgentGoldenData.swift from the current agent. Used once, before the change,
    /// by running the tests with WINDFALL_GOLDEN_RECORD set to the output path.
    static func record(to path: String) async throws {
        var digestLines: [String] = []
        var readableBlocks: [String] = []
        for scenario in scenarios() {
            let text = await transcript(scenario, builder: legacyBuilder)
            digestLines.append("\(scenario.name) \(digest(text))")
            if readable.contains(scenario.name) {
                readableBlocks.append("        \(goldenQuote(scenario.name)): #\"\"\"\n\(text)\n\"\"\"#,")
            }
        }
        let file = """
        // Generated by Golden.record(to:) from the agent before roadmap items 12 and 14.
        // Do not edit by hand. Each line is a scenario name and the first 16 hex
        // digits of the SHA-256 of its transcript.

        enum AgentGoldenData {
            static let digests = #\"\"\"
        \(digestLines.joined(separator: "\n"))
        \"\"\"#

            /// Full transcripts of a few scenarios, to read what the agent did.
            static let transcripts: [String: String] = [
        \(readableBlocks.joined(separator: "\n"))
            ]
        }

        """
        try file.write(toFile: path, atomically: true, encoding: .utf8)
    }
}
