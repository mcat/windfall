import Foundation
import Testing
import WindfallApp
import WindfallKit
@testable import WindfallModel
import WindfallRecall
@testable import WindfallRisk
@testable import WindfallCLI

/// Check N2 of Evals/experiments/example-choice.md: with `exampleChoice` on,
/// for every dev case and perturbed runs 0 to 2, retry prompts included,
/// each call labels its n examples "Example 1:" to "Example n:" and asks for
/// a schema whose allowed values are exactly "1" to "n" and "none", and every
/// prompt fits the context budget. A call with no example labels nothing and
/// asks for the usual schema.
///
/// The cases run the way the eval runs them: each case's eval context, the
/// eval's agent with Evals/experiments/configs/example-choice/on.json and
/// off.json, the bundled library and the real linter without the syntax
/// check, on a 4096-token window. A fake model answers with the highest
/// label it is offered. Each config is swept with one answer and with a
/// first answer that lint reports in every context, so every command
/// case-run also sends a retry prompt; and with the usual token estimate and
/// with one that counts five tokens for every three characters, so the
/// budget trims listings and examples and n is what trimming left.
///
/// With `WINDFALL_EXAMPLE_CHOICE_N2_OUT` set, `addedTokens` writes the tokens
/// the labels add to each case-run's first prompt, by the usual estimate,
/// one line per case-run with its id and numbers only. Nothing here prints a
/// request, a context, a prompt or a command; a failure names case ids only.
@Suite("Example choice: N2")
struct ExampleChoiceN2Tests {
    typealias Dump = PromptDumpTests
    static let configFolder = "Evals/experiments/configs/example-choice"
    static let runs = 3
    static let window = 4096
    static var budget: Int { PromptBudget.forContextSize(window) }
    /// Characters per token: the usual estimate, and a tight one that makes the budget trim.
    static let usual = 3.0
    static let tight = 0.6

    struct CaseRun: Hashable, Comparable, Sendable {
        var id: String
        var run: Int
        static func < (a: CaseRun, b: CaseRun) -> Bool { (a.id, a.run) < (b.id, b.run) }
        var label: String { "\(id) run \(run)" }
    }

    struct Outcome: Sendable {
        var calls: [ModelCall]
        var records: [AttemptRecord]
        var result: EvalResult
    }

    struct Sweep: Sendable {
        var outcomes: [CaseRun: Outcome] = [:]
    }

    static let sweeps = Task { try await computeSweeps() }

    static func key(_ config: String, _ script: Dump.Script, _ perToken: Double) -> String {
        "\(config) \(script.rawValue) \(perToken)"
    }

    static func computeSweeps() async throws -> [String: Sweep] {
        let cases = try Dump.devFiles.flatMap { try EvalCase.load(Dump.root.appending(path: $0)) }
        let library = RecipeStore.loadDirectory(Dump.root.appending(path: "Sources/WindfallRecall/Recipes", directoryHint: .isDirectory),
                                                warn: { _ in })
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        var settings: [String: EvalSettings] = [:]
        for name in ["off", "on"] {
            settings[name] = try EvalSettings.load(path: Dump.root.appending(path: "\(configFolder)/\(name).json").path)
        }
        return try await withThrowingTaskGroup(of: (String, Sweep).self) { group in
            for (name, setting) in settings {
                for script in Dump.Script.allCases {
                    for perToken in [usual, tight] {
                        group.addTask {
                            (key(name, script, perToken),
                             await sweep(setting, cases: cases, fixtures: fixtures, library: library, script: script, perToken: perToken))
                        }
                    }
                }
            }
            var out: [String: Sweep] = [:]
            for try await (name, sweep) in group { out[name] = sweep }
            return out
        }
    }

    static func sweep(_ settings: EvalSettings, cases: [EvalCase], fixtures: EvalFixtures, library: [Recipe],
                      script: Dump.Script, perToken: Double) async -> Sweep {
        let retriever = BM25Retriever(recipes: library, parameters: settings.bm25)
        let counter = EstimatedTokenCounter(charactersPerToken: perToken)
        func factory(_ responder: @escaping OnDeviceGenerator.Responder) -> EvalAgentFactory {
            EvalAgentFactory(
                settings: settings, retriever: retriever, recorder: EvalRecorder(), live: responder,
                liveText: { _ in throw CancellationError() },
                counter: counter, contextSize: { window }, validator: CommandLinter(checksSyntax: false),
                escalation: settings.escalation
            )
        }
        let probe = EvalCaseRunner(factory: factory(ScriptedResponder(["ls"]).responder), fixtures: fixtures)
        var sweep = Sweep()
        for run in 0..<runs {
            let perturbation = EvalPerturbation.make(run: run, seed: settings.config.perturbSeed, fixture: settings.config.fixture)
            for testCase in cases {
                let context = probe.context(for: testCase, perturbation: perturbation)
                let commands = script.commands(Dump.firstFile(context.dirListing) ?? "input.txt")
                let responder = ChoosingResponder(commands.map { (command: $0, choice: "") })
                let calls = responder.calls
                let inner = responder.responder
                // The highest label offered, as the live model could answer.
                let choosing: OnDeviceGenerator.Responder = { call in
                    var draft = try await inner(call)
                    if !call.labelledExamples.isEmpty { draft.basedOnExample = String(call.labelledExamples.count) }
                    return draft
                }
                let runner = EvalCaseRunner(factory: factory(choosing), fixtures: fixtures)
                let (result, records) = await runner.run(testCase, perturbation: perturbation)
                sweep.outcomes[CaseRun(id: testCase.id, run: run)] = Outcome(calls: calls.current, records: records, result: result)
            }
        }
        return sweep
    }

    /// The label numbers in a call's instructions and prompt, in order.
    static func labels(_ call: ModelCall) -> [Int] {
        (call.instructions + "\n" + call.prompt).split(separator: "\n", omittingEmptySubsequences: false).compactMap { line in
            guard line.hasPrefix("Example "), line.hasSuffix(":") else { return nil }
            return Int(line.dropFirst("Example ".count).dropLast())
        }
    }

    /// `text` without the label lines.
    static func unlabelled(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !($0.hasPrefix("Example ") && $0.hasSuffix(":") && Int($0.dropFirst(8).dropLast()) != nil) }
            .joined(separator: "\n")
    }

    /// The allowed values of the schema a call asks for, read from its JSON;
    /// nil when it asks for the usual schema.
    static func allowedValues(_ call: ModelCall) throws -> [String]? {
        if call.labelledExamples.isEmpty {
            return nil
        }
        let json = ExampleChoice.schemaJSON(count: call.labelledExamples.count)
        #expect(ResponseCache.schemaSHA256(for: call) == EvalHash.sha256(json))
        let object = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let properties = try #require(object["properties"] as? [String: [String: Any]])
        #expect(object["x-order"] as? [String] == [ExampleChoice.property, "command", "explanation"])
        return properties[ExampleChoice.property]?["enum"] as? [String]
    }

    // MARK: N2

    /// Every dev case-run of runs 0 to 2 was swept in every config, and the
    /// retried sweeps sent a retry prompt for every one of them.
    @Test func everyCaseRunAndRetryIsCovered() async throws {
        let sweeps = try await Self.sweeps.value
        for (name, sweep) in sweeps {
            #expect(sweep.outcomes.count == 160 * Self.runs, "\(name)")
            for run in 0..<Self.runs { #expect(sweep.outcomes.keys.filter { $0.run == run }.count == 160, "\(name)") }
            let expectedCalls = name.contains(" retries ") ? 2 : 1
            let short = sweep.outcomes.filter { $0.value.calls.count != expectedCalls }.keys.sorted().map(\.label)
            #expect(short.isEmpty, "\(name): \(short.count) case-runs with another number of calls: \(short.prefix(10))")
        }
    }

    /// The labels are 1 to n for the n examples the call holds, the schema's
    /// allowed values are exactly "1" to "n" and "none", and a call with no
    /// example asks for the usual schema. Off, nothing is labelled.
    @Test func theAllowedValuesMatchTheLabels() async throws {
        let sweeps = try await Self.sweeps.value
        var wrong: [String] = []
        var labelled = 0
        var empty = 0
        var counts: [Int: Int] = [:]
        for (name, sweep) in sweeps {
            let on = name.hasPrefix("on ")
            for (key, outcome) in sweep.outcomes {
                for (index, call) in outcome.calls.enumerated() {
                    let n = call.labelledExamples.count
                    let where_ = "\(name): \(key.label) call \(index + 1)"
                    if !on {
                        if n != 0 || !Self.labels(call).isEmpty { wrong.append(where_ + " labelled off") }
                        continue
                    }
                    if n != call.examplesUsed.count { wrong.append(where_ + " n is not the examples held") }
                    if Set(call.labelledExamples) != Set(call.examplesUsed) { wrong.append(where_ + " other examples") }
                    if Self.labels(call) != Array(0..<n).map({ $0 + 1 }) { wrong.append(where_ + " labels") }
                    let values = try Self.allowedValues(call)
                    if n == 0 {
                        empty += 1
                        if values != nil || ResponseCache.schemaSHA256(for: call) != ResponseCache.schemaSHA256 { wrong.append(where_ + " schema") }
                    } else {
                        labelled += 1
                        counts[n, default: 0] += 1
                        if values != (1...n).map(String.init) + ["none"] || ExampleChoice.values(count: n) != values {
                            wrong.append(where_ + " allowed values")
                        }
                    }
                }
            }
        }
        #expect(wrong.sorted().isEmpty, "\(wrong.count): \(wrong.sorted().prefix(20))")
        #expect(labelled > 0)
        #expect(empty > 0)
        // Trimming leaves fewer than four examples somewhere, so n varies.
        #expect(counts.keys.count > 1)
    }

    /// Every prompt fits the budget: with the usual estimate every call, and
    /// with the tight one every call whose off counterpart fits. The labels
    /// are the only change where trimming kept the same examples and listing.
    @Test func everyPromptFitsTheBudget() async throws {
        let sweeps = try await Self.sweeps.value
        var wrong: [String] = []
        var trimmedDifferently = 0
        var compared = 0
        for script in Dump.Script.allCases {
            for perToken in [Self.usual, Self.tight] {
                let on = try #require(sweeps[Self.key("on", script, perToken)])
                let off = try #require(sweeps[Self.key("off", script, perToken)])
                let counter = EstimatedTokenCounter(charactersPerToken: perToken)
                for (key, outcome) in on.outcomes {
                    let before = try #require(off.outcomes[key])
                    if before.calls.count != outcome.calls.count { wrong.append("\(key.label) calls"); continue }
                    for (call, plain) in zip(outcome.calls, before.calls) {
                        compared += 1
                        let counted = try await counter.tokenCount(call.instructions + "\n\n" + call.prompt)
                        if counted != call.tokenCount { wrong.append("\(key.label) count") }
                        let fits = call.tokenCount <= Self.budget
                        if perToken == Self.usual, !fits { wrong.append("\(key.label) over the budget") }
                        if plain.tokenCount <= Self.budget, !fits { wrong.append("\(key.label) over where off fits") }
                        if call.examplesUsed == plain.examplesUsed && call.listingCount == plain.listingCount {
                            if Self.unlabelled(call.instructions) != plain.instructions || Self.unlabelled(call.prompt) != plain.prompt {
                                wrong.append("\(key.label) more than labels changed")
                            }
                        } else {
                            trimmedDifferently += 1
                            if perToken == Self.usual { wrong.append("\(key.label) trimmed by the usual estimate") }
                        }
                    }
                }
            }
        }
        #expect(compared > 0)
        #expect(trimmedDifferently > 0, "the tight estimate never made the labels cost an example or a listing entry")
        #expect(wrong.sorted().isEmpty, "\(wrong.count): \(wrong.sorted().prefix(20))")
    }

    /// The trace records each attempt's choice with the labelled command it
    /// names, and the result the final attempt's; off, neither field appears.
    @Test func theTraceAndResultCarryTheChoice() async throws {
        let sweeps = try await Self.sweeps.value
        var wrong: [String] = []
        for (name, sweep) in sweeps {
            let on = name.hasPrefix("on ")
            for (key, outcome) in sweep.outcomes {
                if outcome.records.count != outcome.calls.count { wrong.append("\(name): \(key.label) records"); continue }
                for (record, call) in zip(outcome.records, outcome.calls) {
                    let n = call.labelledExamples.count
                    let choice = on && n > 0 ? String(n) : nil
                    if record.basedOnExample != choice || record.basedOnExampleCommand != choice.map({ _ in call.labelledExamples[n - 1].command }) {
                        wrong.append("\(name): \(key.label) attempt \(record.attempt)")
                    }
                }
                let final = outcome.records.first(where: \.final)
                if outcome.result.basedOnExample != final?.basedOnExample { wrong.append("\(name): \(key.label) result") }
                if !on {
                    let line = String(decoding: (try? TraceWriter.data(outcome.records)) ?? Data(), as: UTF8.self)
                    let row = String(decoding: (try? JSONEncoder().encode(outcome.result)) ?? Data(), as: UTF8.self)
                    if line.contains("basedOnExample") || row.contains("basedOnExample") { wrong.append("\(name): \(key.label) field off") }
                }
            }
        }
        #expect(wrong.sorted().isEmpty, "\(wrong.count): \(wrong.sorted().prefix(20))")
    }

    /// The tokens the labels add to each case-run's first prompt, by the
    /// usual estimate: more than none with an example, none without.
    @Test func addedTokens() async throws {
        let sweeps = try await Self.sweeps.value
        let on = try #require(sweeps[Self.key("on", .once, Self.usual)])
        let off = try #require(sweeps[Self.key("off", .once, Self.usual)])
        var lines: [String] = []
        var wrong: [String] = []
        for key in on.outcomes.keys.sorted() {
            let call = try #require(on.outcomes[key]?.calls.first)
            let plain = try #require(off.outcomes[key]?.calls.first)
            let added = call.tokenCount - plain.tokenCount
            let n = call.labelledExamples.count
            if (n > 0) != (added > 0) { wrong.append(key.label) }
            lines.append("\(key.id) run=\(key.run) n=\(n) off=\(plain.tokenCount) on=\(call.tokenCount) added=\(added)")
        }
        #expect(wrong.isEmpty, "\(wrong)")
        if let output = ProcessInfo.processInfo.environment["WINDFALL_EXAMPLE_CHOICE_N2_OUT"] {
            let report = Self.summary(sweeps) + lines
            try (report.joined(separator: "\n") + "\n").write(toFile: output, atomically: true, encoding: .utf8)
        }
    }

    /// One "#" line per on sweep: its calls, how many label examples, n by
    /// count, the largest token count on and off, calls over the budget on
    /// and off, and calls whose trimming differs from off.
    static func summary(_ sweeps: [String: Sweep]) -> [String] {
        var lines: [String] = []
        for script in Dump.Script.allCases {
            for perToken in [usual, tight] {
                guard let on = sweeps[key("on", script, perToken)], let off = sweeps[key("off", script, perToken)] else { continue }
                var calls = 0, labelled = 0, overOn = 0, overOff = 0, trimmed = 0, maxOn = 0, maxOff = 0
                var byN: [Int: Int] = [:]
                for (caseRun, outcome) in on.outcomes {
                    let plainCalls = off.outcomes[caseRun]?.calls ?? []
                    for (call, plain) in zip(outcome.calls, plainCalls) {
                        calls += 1
                        let n = call.labelledExamples.count
                        byN[n, default: 0] += 1
                        if n > 0 { labelled += 1 }
                        maxOn = max(maxOn, call.tokenCount)
                        maxOff = max(maxOff, plain.tokenCount)
                        if call.tokenCount > budget { overOn += 1 }
                        if plain.tokenCount > budget { overOff += 1 }
                        if call.examplesUsed != plain.examplesUsed || call.listingCount != plain.listingCount { trimmed += 1 }
                    }
                }
                let counts = byN.keys.sorted().map { "\($0):\(byN[$0]!)" }.joined(separator: ",")
                lines.append("# \(script.rawValue) perToken=\(perToken) case-runs=\(on.outcomes.count) calls=\(calls) labelled=\(labelled) "
                    + "n=\(counts) maxOn=\(maxOn) maxOff=\(maxOff) budget=\(budget) overOn=\(overOn) overOff=\(overOff) trimmedDifferently=\(trimmed)")
            }
        }
        return lines
    }
}
