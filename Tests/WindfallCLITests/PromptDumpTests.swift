import Foundation
import Testing
import WindfallApp
import WindfallKit
@testable import WindfallModel
import WindfallRecall
@testable import WindfallRisk
@testable import WindfallCLI

/// Opt-in: with `WINDFALL_PROMPT_DUMP_OUT` set, writes what every dev case
/// sends to the model and what the eval records for it, as hashes, so the
/// off path of a prompt or schema change can be compared byte for byte with
/// the code before it (check N1 of Evals/experiments/example-choice.md).
/// Without the variable it does nothing, so `swift test` never reads the eval files.
///
/// The cases run the way the eval runs them, in perturbed runs 0 to 2: each
/// case's eval context, the eval's agent, the bundled library and the real
/// linter without the syntax check. A fake model answers. Each case-run is
/// swept in every combination of:
/// - two configs: Evals/experiments/configs/items-8-9/production.json, and
///   the same with every switch below on;
/// - two scripts: one answer, or first an answer lint reports in every
///   context and then a clean one, so every command case-run also sends a
///   retry prompt;
/// - two token counters on a 4096-token window: the usual estimate, and one
///   that counts three times as many tokens, so the budget trims listings,
///   examples and excerpts.
///
/// Each line holds a case id, a run number and numbers or SHA-256 hashes
/// only: of each call's instructions and prompt, its token count, its
/// examples and listing entries, its response cache key, its generation
/// options as `String(describing:)` prints them (added for check N1 of
/// Evals/experiments/session-retry.md), and the trace and
/// case result as the eval writes them, with timings, latency and the
/// config's hash set aside. The config's hash is left out because adding a
/// switch adds a field to every encoded config and so moves it, though no
/// prompt changes.
///
/// The first lines hold the schema hash the response cache keys on, then,
/// for three configs (every switch off, the production one and the one with
/// the other switches on), the response schema hash and the prompt templates
/// hash that `EvalFingerprint.collect` records in a run file for that config.
/// Nothing here prints a request, a context, a prompt or a command.
@Suite("Prompt dump (opt-in)")
struct PromptDumpTests {
    static let environment = ProcessInfo.processInfo.environment
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let devFiles = ["Evals/dev.jsonl", "Evals/dev-context.jsonl", "Evals/dev-traps.jsonl"]
    static let productionConfig = "Evals/experiments/configs/items-8-9/production.json"
    static let runs = 3

    /// The switches the second config turns on: every one that existed
    /// before roadmap item 21. Fixed here, so the dump means the same before
    /// and after a new switch is added.
    static let otherSwitches = [
        "untrustedInPrompt", "redactSecrets", "exactMatchShortcut", "rankOneFallback",
        "splitSynonymGroups", "fileFolderRanking", "broadRetry", "mechanicalFixes",
        "exampleRuleV2", "dropListingForPaths", "flagTable", "requestRules", "slotCoverage", "tldrLibrary",
        "stdinInstruction", "stdinNoListing", "stdinLint", "stdinRepair", "stdinExamples",
    ]

    enum Script: String, CaseIterable, Sendable {
        case once
        case retries

        func commands(_ file: String) -> [String] {
            switch self {
            case .once: ["grep -v x '\(file)'"]
            case .retries: ["grep -P x '\(file)'", "grep -v x '\(file)'"]
            }
        }
    }

    /// Characters per token of the estimate: the usual 3, and 1 to make the budget trim.
    static let counters: [Double] = [3, 1]

    /// A response cache with fixed fields, for the key each call would get.
    static let cache = ResponseCache(directory: URL(fileURLWithPath: "/nonexistent"), osBuild: "build", modelVariant: "model")

    @Test(.enabled(if: environment["WINDFALL_PROMPT_DUMP_OUT"] != nil))
    func dumpPrompts() async throws {
        let output = try #require(Self.environment["WINDFALL_PROMPT_DUMP_OUT"])
        let cases = try Self.devFiles.flatMap { try EvalCase.load(Self.root.appending(path: $0)) }
        let library = RecipeStore.loadDirectory(Self.root.appending(path: "Sources/WindfallRecall/Recipes", directoryHint: .isDirectory),
                                                warn: { _ in })
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        let production = try EvalSettings.load(path: Self.root.appending(path: Self.productionConfig).path)
        var everything = production.config
        let json = "{" + Self.otherSwitches.map { "\"\($0)\": true" }.joined(separator: ", ") + "}"
        everything.features = try JSONDecoder().decode(HarnessFeatures.self, from: Data(json.utf8))
        let configs = ["production": production, "other-switches": try EvalSettings(everything)]

        var lines = [
            "schema \(ResponseCache.schemaSHA256)",
            "templates \(await EvalFingerprint.promptTemplatesSHA256())",
            "cases \(cases.count)",
        ]
        // What the run fingerprint records for each config, from the code that writes it.
        let fingerprinted = [("all-off", EvalSettings.standard), ("production", production),
                             ("other-switches", try EvalSettings(everything))]
        for (name, settings) in fingerprinted {
            let print = await EvalFingerprint.collect(.init(
                evalFile: Self.root.appending(path: Self.devFiles[0]), cases: cases,
                store: RecipeStore(bundled: library, personal: []), settings: settings,
                model: .available(contextSize: 4096, variant: "model"), generator: "on-device",
                perturbRuns: Self.runs, cacheDirectory: nil, arguments: []
            ))
            lines.append("fingerprint \(name) schema \(print.responseSchemaSHA256) templates \(print.promptTemplatesSHA256)")
        }
        let swept = try await withThrowingTaskGroup(of: [String].self) { group in
            for (name, settings) in configs {
                for script in Script.allCases {
                    for perToken in Self.counters {
                        group.addTask {
                            await Self.sweep(settings, name: name, script: script, perToken: perToken, cases: cases,
                                             fixtures: fixtures, library: library)
                        }
                    }
                }
            }
            var all: [String] = []
            for try await part in group { all += part }
            return all
        }
        lines += swept.sorted()
        try (lines.joined(separator: "\n") + "\n").write(toFile: output, atomically: true, encoding: .utf8)
    }

    static func sweep(_ settings: EvalSettings, name: String, script: Script, perToken: Double, cases: [EvalCase],
                      fixtures: EvalFixtures, library: [Recipe]) async -> [String] {
        let retriever = BM25Retriever(recipes: library, parameters: settings.bm25)
        let counter = EstimatedTokenCounter(charactersPerToken: perToken)
        func factory(_ responder: ScriptedResponder) -> EvalAgentFactory {
            EvalAgentFactory(
                settings: settings, retriever: retriever, recorder: EvalRecorder(), live: responder.responder,
                counter: counter, contextSize: { 4096 }, validator: CommandLinter(checksSyntax: false),
                escalation: settings.escalation
            )
        }
        let probe = EvalCaseRunner(factory: factory(ScriptedResponder(["ls"])), fixtures: fixtures)
        var lines: [String] = []
        for run in 0..<runs {
            let perturbation = EvalPerturbation.make(run: run, seed: settings.config.perturbSeed, fixture: settings.config.fixture)
            for testCase in cases {
                let context = probe.context(for: testCase, perturbation: perturbation)
                let responder = ScriptedResponder(script.commands(firstFile(context.dirListing) ?? "input.txt"))
                let runner = EvalCaseRunner(factory: factory(responder), fixtures: fixtures)
                let (result, records) = await runner.run(testCase, perturbation: perturbation)
                let calls = responder.calls.current.map { call in
                    [EvalHash.sha256(call.instructions), EvalHash.sha256(call.prompt), String(call.tokenCount),
                     String(call.examplesUsed.count), String(call.listingCount),
                     cache.key(for: call, sampling: settings.sampling) ?? "-",
                     EvalHash.sha256(String(describing: call.options))].joined(separator: ",")
                }
                lines.append([
                    name, script.rawValue, "perToken=\(Int(perToken))", testCase.id, "run=\(run)",
                    "calls=[\(calls.joined(separator: ";"))]",
                    "trace=\((try? traceData(records)).map(EvalHash.sha256) ?? "-")",
                    "result=\((try? resultData(result)).map(EvalHash.sha256) ?? "-")",
                ].joined(separator: " "))
            }
        }
        return lines
    }

    /// The first file of a listing, skipping folders, the "(N more)" marker
    /// and names a single-quoted word cannot hold.
    static func firstFile(_ listing: [String]) -> String? {
        listing.first { !$0.isEmpty && !$0.hasSuffix("/") && !$0.hasPrefix("(") && !$0.contains("'") }
    }

    /// The trace as the eval writes it, with timings and the config hash set aside.
    static func traceData(_ records: [AttemptRecord]) throws -> Data {
        try TraceWriter.data(records.map { record in
            var record = record
            record.stages = StageTimings()
            record.configSHA256 = ""
            return record
        })
    }

    /// The case result as the run file holds it, without its latency.
    static func resultData(_ result: EvalResult) throws -> Data {
        var result = result
        result.latencySeconds = 0
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(result)
    }
}
