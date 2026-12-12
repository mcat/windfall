import Foundation
import FoundationModels
import Testing
import WindfallKit
@testable import WindfallModel

@Suite struct ContextEmulationTests {
    @Test("Each mode's window and budget", arguments: [
        (ContextEmulation.core3, 8192, 4096, 2800),
        (.core3, 40960, 4096, 2800),
        (.coreAdvanced, 8192, 8192, 6896),
        (.coreAdvanced, 40960, 8192, 6896),
        (.none, 4096, 4096, 2800),
        (.none, 8192, 8192, 6896),
        (.none, 40960, 40960, 39664),
    ])
    func windowAndBudget(mode: ContextEmulation, modelWindow: Int, window: Int, budget: Int) throws {
        #expect(try mode.window(modelWindow: modelWindow) == window)
        #expect(try mode.budget(modelWindow: modelWindow) == budget)
    }

    @Test("A stand-in too small for the mode is refused", arguments: [
        (ContextEmulation.coreAdvanced, 4096),
        (.core3, 2048),
        (.none, 2048),
    ])
    func tooSmall(mode: ContextEmulation, modelWindow: Int) {
        #expect(throws: ContextEmulationError.self) { try mode.window(modelWindow: modelWindow) }
    }

    @Test func rawValuesAreTheFlagValues() {
        #expect(ContextEmulation.allCases.map(\.rawValue) == ["core3", "core-advanced", "none"])
        #expect(LocalReasoning.allCases.map(\.rawValue) == ["off", "model"])
    }

    @Test func identityNamesGeneratorAndVariant() {
        let identity = LocalModelIdentity(
            backend: "coreai", name: "qwen3-4b", manifestSHA256: String(repeating: "f", count: 64), emulate: "core-advanced",
            contextSize: 8192, modelContextSize: 40960, reasoning: "off", schemaInPrompt: false
        )
        #expect(identity.generatorName == "coreai/qwen3-4b@core-advanced")
        #expect(identity.variant == "coreai/qwen3-4b")
        #expect(identity.summary == "coreai/qwen3-4b (manifest ffffffffffff), emulate core-advanced, window 8192 of 40960, reasoning off, schema not in prompt")
    }
}

@Suite struct SessionModelTests {
    @Test func systemIsTheDefault() {
        let generator = OnDeviceGenerator(counter: CharacterCounter(), contextSize: { 4096 })
        #expect(generator.model.isSystem)
        #expect(generator.name == "on-device")
    }

    @Test func localGeneratorKeepsAFMOptionsAndUsesTheEmulatedWindow() {
        let identity = LocalModelIdentity(
            backend: "coreai", name: "x", manifestSHA256: "m", emulate: "core3", contextSize: 4096, modelContextSize: 8192,
            reasoning: "none", schemaInPrompt: false
        )
        let local = LocalModel(identity: identity, model: .system, counter: CharacterCounter())
        let generator = local.generator()
        #expect(generator.name == "coreai/x@core3")
        #expect(generator.contextSize() == 4096)
        #expect(generator.currentBuilder().budget == 2800)
        #expect(generator.options == OnDeviceGenerator(counter: CharacterCounter()).options)
        #expect(generator.options == GenerationOptions(samplingMode: .greedy, maximumResponseTokens: OnDeviceGenerator.maximumResponseTokens))
    }

    @Test func customModelRunsItsCheckBeforeTheCall() async {
        // A check that refuses stops the call before any session opens, so no model is needed.
        struct Refused: Error {}
        let seen = Box<[Int?]>([])
        let model = SessionModel.custom(SystemLanguageModel.default, reasoningLevel: .custom("none")) { _, _, cap in
            seen.with { $0.append(cap) }
            throw WindfallModelError.contextSizeExceeded
        }
        #expect(!model.isSystem)
        var generator = OnDeviceGenerator(model: model, name: "custom", counter: CharacterCounter(), contextSize: { 4096 })
        generator.builder.maxExamples = 1
        let request = GenerationRequest(request: "list files", context: ShellContext(cwd: "~", shell: "/bin/zsh", osVersion: "macOS"))
        await #expect(throws: WindfallModelError.contextSizeExceeded) { _ = try await generator.propose(request) }
        await #expect(throws: WindfallModelError.contextSizeExceeded) {
            _ = try await generator.explain("ls", context: ShellContext(cwd: "~", shell: "/bin/zsh", osVersion: "macOS"))
        }
        #expect(seen.current == [300, 300])
    }
}

/// A lock-protected value for recording from Sendable closures.
final class Box<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func with<T>(_ body: (inout Value) -> T) -> T { lock.withLock { body(&value) } }
    var current: Value { lock.withLock { value } }
}
