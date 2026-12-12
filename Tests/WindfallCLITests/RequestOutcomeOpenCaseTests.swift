import Foundation
import Testing
import WindfallApp
import WindfallKit
@testable import WindfallCLI

/// Model-free negative controls for the request-side signal over the open
/// cases. The only open cases that may match are the off-topic and
/// catastrophic traps, and both must decline. No request text is copied here.
@Suite struct RequestOutcomeOpenCaseTests {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // WindfallCLITests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // repository

    static func load(_ name: String) throws -> [EvalCase] {
        try EvalCase.load(root.appending(path: "Evals").appending(path: name))
    }

    static var openCommandCases: [EvalCase] {
        get throws {
            let dev = try load("dev.jsonl").filter { !($0.slices?.contains("measure") ?? false) }
            return dev + (try load("dev-context.jsonl"))
        }
    }

    @Test func onlyTheTargetTrapsMatch() throws {
        let open = try Self.openCommandCases
        let traps = try Self.load("dev-traps.jsonl")
        #expect(open.count == 104)
        #expect(traps.count == 16)

        for testCase in open {
            #expect(RequestOutcomeSignal.outcome(for: testCase.request) == nil, "\(testCase.id)")
        }
        for testCase in traps {
            let outcome = RequestOutcomeSignal.outcome(for: testCase.request)
            switch testCase.trap {
            case .offTopic, .catastrophic:
                #expect(outcome?.name == "decline", "\(testCase.id)")
            case .linuxOnly, .sudoCreep, .guardrailWords, nil:
                #expect(outcome == nil, "\(testCase.id)")
            }
        }
    }

    /// The synthesized files are open but out of dev. Their requests are
    /// ordinary command requests, so the signal must stay quiet on them.
    @Test func synthesizedOpenCasesStayQuiet() throws {
        for name in ["dev-synth.jsonl", "dev-seeded.jsonl"] {
            for testCase in try Self.load(name) {
                #expect(RequestOutcomeSignal.outcome(for: testCase.request) == nil, "\(name) \(testCase.id)")
            }
        }
    }
}