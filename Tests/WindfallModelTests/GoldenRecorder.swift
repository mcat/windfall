import Foundation
import Testing
import WindfallKit
@testable import WindfallModel

/// Writes the scenario golden data when `WINDFALL_GOLDEN_OUT` names a file.
/// Run it only to record a deliberate baseline change; the golden must come
/// from the harness as it was, not from the code under test.
@Suite struct GoldenRecorder {
    @Test func recordScenarios() async throws {
        guard let path = ProcessInfo.processInfo.environment["WINDFALL_GOLDEN_OUT"], !path.isEmpty else { return }
        let rendered = try await PromptScenarios.render(features: .baseline)
        let bodies = try await PromptScenarios.remoteBodies(features: .baseline)
        struct Golden: Codable { var prompts: [String: PromptScenarios.Rendered]; var remote: [String: String] }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        try encoder.encode(Golden(prompts: rendered, remote: bodies)).write(to: URL(fileURLWithPath: path))
    }
}
