import Foundation
import Testing
import WindfallKit
@testable import WindfallCLI

/// The optional run-file fields for roadmap item 27. The probe's output is
/// never part of a result or a run file.
@Suite struct ProbeRunFileTests {
    @Test func theSwitchDefaultsOffAndDecodes() throws {
        #expect(!HarnessFeatures.baseline.probeStep)
        #expect(!HarnessFeatures.production.probeStep)
        let off = try JSONDecoder().decode(HarnessFeatures.self, from: Data("{} ".utf8))
        #expect(!off.probeStep)
        let on = try JSONDecoder().decode(HarnessFeatures.self, from: Data("{\"probeStep\":true}".utf8))
        #expect(on.probeStep)
        #expect(on.enabled == ["probeStep"])
    }

    private func result(_ id: String, probeID: String?, seconds: Double?) -> EvalResult {
        var result = EvalTestSupport.result(id, pass: true)
        if let probeID {
            result.probeExecuted = true
            result.probeID = probeID
            result.probeSeconds = seconds
        }
        return result
    }

    @Test func runFileRoundTripsTheProbeFields() throws {
        let results = [
            result("a", probeID: "listing", seconds: 0.1),
            result("b", probeID: "git-status", seconds: 0.2),
            result("c", probeID: nil, seconds: nil),
        ]
        let summary = EvalSummary(results: results, generator: "test")
        let record = EvalRunRecord(run: 0, perturbation: .pinned(EvalConfig().fixture), summary: summary, results: results)
        let file = EvalRunFile(summary: summary, results: results, runs: [record])
        let decoded = try JSONDecoder().decode(EvalRunFile.self, from: try file.encoded())
        #expect(decoded.results[0].probeExecuted == true)
        #expect(decoded.results[0].probeID == "listing")
        #expect(decoded.results[0].probeSeconds == 0.1)
        #expect(decoded.results[1].probeID == "git-status")
        #expect(decoded.results[2].probeExecuted == nil)
        #expect(decoded.summary.probeExecutions == 2)
        #expect(decoded.summary.probeIDs == ["listing": 1, "git-status": 1])
        #expect(abs((decoded.summary.probeSeconds ?? 0) - 0.3) < 0.0001)
        #expect(decoded.runs?.first?.summary.probeExecutions == 2)
    }

    @Test func theResultCarriesNoProbeOutput() throws {
        let results = [result("a", probeID: "listing", seconds: 0.1)]
        let file = EvalRunFile(summary: EvalSummary(results: results, generator: "test"), results: results)
        let object = try #require(
            try JSONSerialization.jsonObject(with: file.encoded()) as? [String: Any]
        )
        let first = try #require((object["results"] as? [[String: Any]])?.first)
        #expect(first["probeExecuted"] as? Bool == true)
        #expect(first["probeID"] as? String == "listing")
        #expect(first["probeObservation"] == nil)
        #expect(first["stdout"] == nil)
        #expect(first["stderr"] == nil)
    }

    @Test func olderResultsWithoutTheFieldsStillDecode() throws {
        let plain = EvalTestSupport.result("old", pass: true)
        let file = EvalRunFile(summary: EvalSummary(results: [plain], generator: "test"), results: [plain])
        let encoded = try file.encoded()
        let text = String(decoding: encoded, as: UTF8.self)
        #expect(!text.contains("probeExecuted"))
        let decoded = try JSONDecoder().decode(EvalRunFile.self, from: encoded)
        #expect(decoded.results[0].probeExecuted == nil)
        #expect(decoded.summary.probeExecutions == nil)
    }

    @Test func summaryAggregatesAndReportLine() {
        let results = [
            result("a", probeID: "listing", seconds: 0.25),
            result("b", probeID: "listing", seconds: 0.75),
        ]
        let summary = EvalSummary(results: results, generator: "test")
        #expect(summary.probeExecutions == 2)
        #expect(summary.probeIDs == ["listing": 2])
        #expect(summary.probeSeconds == 1.0)
        #expect(summary.probeSecondsP50 == 0.25)
        #expect(summary.probeSecondsP90 == 0.75)
        let report = EvalReport.text(summary, results: results)
        #expect(report.contains("probes: 2 executions (listing 2), 1.00 s total (p50 0.25 s, p90 0.75 s)"))
    }
}