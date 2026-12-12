import Foundation
import Testing
@testable import WindfallCLI

@Suite struct OptimizeCommandTests {
    @Test func parsesRequiredPathsAndDefaults() throws {
        let options = try OptimizeOptions.parse([
            "--config", "base.json", "--work-dir", "work",
        ])
        #expect(options.configPath == "base.json")
        #expect(options.workDirectory == "work")
        #expect(options.evalBinary == ".build/release/windfall")
        #expect(options.population == 4)
        #expect(options.generations == 5)
        #expect(options.minibatch == 16)
        #expect(!options.live)
        #expect(!options.help)
    }

    @Test func parsesOverridesAndLive() throws {
        let options = try OptimizeOptions.parse([
            "--config", "/tmp/base.json",
            "--work-dir", "/tmp/work",
            "--eval-binary", "/tmp/windfall",
            "--population", "2",
            "--generations", "3",
            "--minibatch", "8",
            "--live",
        ])
        #expect(options.evalBinary == "/tmp/windfall")
        #expect(options.population == 2)
        #expect(options.generations == 3)
        #expect(options.minibatch == 8)
        #expect(options.live)
    }

    @Test func rejectsMissingAndUnknownArguments() {
        #expect(throws: OptimizerError.self) {
            try OptimizeOptions.parse(["--work-dir", "work"])
        }
        #expect(throws: OptimizerError.self) {
            try OptimizeOptions.parse(["--config", "base.json"])
        }
        #expect(throws: OptimizerError.self) {
            try OptimizeOptions.parse(["--config", "base.json", "--work-dir", "work", "--bogus"])
        }
        #expect(throws: OptimizerError.self) {
            try OptimizeOptions.parse([
                "--config", "base.json", "--work-dir", "work", "--population", "0",
            ])
        }
    }

    @Test func helpNeedsNoPaths() throws {
        let options = try OptimizeOptions.parse(["--help"])
        #expect(options.help)
        #expect(OptimizeOptions.usage.contains("--grader") == false)
        #expect(OptimizeOptions.usage.contains("--live"))
    }
}