import Foundation
import Synchronization
import Testing
@testable import WindfallModel

@Suite struct PromptBudgetTests {
    @Test("Budget follows the context window", arguments: [
        (4096, 2800),   // AFM 3 Core: unchanged from the tuned budget
        (8192, 6896),   // AFM 3 Core Advanced
        (32768, 31472), // a larger window, should one ever appear
    ])
    func followsWindow(contextSize: Int, expected: Int) {
        #expect(PromptBudget.forContextSize(contextSize) == expected)
    }

    @Test("A window too small to use falls back to 4096", arguments: [0, -1, 1, 2048, 4095])
    func fallsBack(contextSize: Int) {
        #expect(PromptBudget.forContextSize(contextSize) == 2800)
    }

    @Test func generatorReadsTheWindowOnEveryCall() {
        // contextSize reads 0 during a cold start, then the real value.
        let window = Mutex(0)
        let generator = OnDeviceGenerator(counter: CharacterCounter(), contextSize: { window.withLock { $0 } })
        #expect(generator.currentBuilder().budget == 2800)
        window.withLock { $0 = 8192 }
        #expect(generator.currentBuilder().budget == 6896)
    }

    @Test func fixedBudgetIgnoresTheWindow() {
        let generator = OnDeviceGenerator(budget: 1000, counter: CharacterCounter(), contextSize: { 8192 })
        #expect(generator.currentBuilder().budget == 1000)
    }

    @Test func otherBuilderSettingsSurvive() {
        var generator = OnDeviceGenerator(counter: CharacterCounter(), contextSize: { 8192 })
        generator.builder.maxExamples = 2
        let current = generator.currentBuilder()
        #expect(current.maxExamples == 2)
        #expect(current.budget == 6896)
    }
}
