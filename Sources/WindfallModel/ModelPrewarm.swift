import Foundation
import FoundationModels

/// Loads the on-device model ahead of a request, so the first request in a
/// new shell does not pay for a cold start.
///
/// The model runs in a system process, so what one process loads stays loaded
/// for the next: `windfall prewarm` can run in the background and exit.
public enum ModelPrewarm {
    /// Asks the system to load the model for the command instructions, then
    /// waits for a one-token answer, which comes back only once the model is
    /// loaded. Throws `modelUnavailable` when the model can't run.
    public static func run() async throws {
        try OnDeviceGenerator.requireAvailable()
        let session = LanguageModelSession(model: .default, tools: [], instructions: PromptText.commandRole)
        session.prewarm(promptPrefix: nil)
        do {
            let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 1)
            _ = try await session.respond(to: "ok", options: options)
        } catch {
            throw WindfallModelError.from(error)
        }
    }
}
