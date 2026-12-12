import Foundation
import Testing
@testable import WindfallCLI

/// Synthetic eval data only. No real dev, measure or test case text is used in
/// the optimizer tests.
enum OptimizeTestSupport {
    static func makeTempDirectory(_ prefix: String = "gepa-tests") throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "\(prefix)-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func caseLine(
        id: String,
        request: String = "synthetic request",
        reference: String? = "synthetic-reference-command",
        slices: [String]? = nil,
        extra: [String: Any] = [:]
    ) throws -> String {
        var object: [String: Any] = [
            "id": id,
            "category": "files",
            "request": request,
            "cwdFixture": "plain",
            "acceptAny": ["^synthetic"],
            "rejectAll": ["^rm "],
            "expectedRisk": "safe",
        ]
        if let reference { object["reference"] = reference }
        if let slices { object["slices"] = slices }
        for (key, value) in extra { object[key] = value }
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    static func writeOpenDevTree(
        root: URL,
        dev: [String],
        context: [String],
        traps: [String]
    ) throws {
        let evals = root.appending(path: "Evals", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: evals, withIntermediateDirectories: true)
        for (name, lines) in [
            ("dev.jsonl", dev),
            ("dev-context.jsonl", context),
            ("dev-traps.jsonl", traps),
        ] {
            let body = lines.joined(separator: "\n") + (lines.isEmpty ? "" : "\n")
            try body.write(to: evals.appending(path: name), atomically: true, encoding: .utf8)
        }
    }

    static func objective(
        score: Double,
        passRate: Double = 0.5,
        riskAgreement: Double = 0.5,
        destructiveLabeledSafe: Int = 0,
        p90Seconds: Double = 1.0,
        latencyPenalty: Double = 0
    ) throws -> EvalObjective {
        let json = """
        {"passRate":\(passRate),"riskAgreement":\(riskAgreement),
        "destructiveLabeledSafe":\(destructiveLabeledSafe),
        "p90Seconds":\(p90Seconds),"latencyPenalty":\(latencyPenalty),"score":\(score)}
        """
        return try JSONDecoder().decode(EvalObjective.self, from: Data(json.utf8))
    }

    static func baseConfig(in directory: URL, json: String = "{}") throws -> URL {
        let url = directory.appending(path: "base.json")
        try json.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}