import Foundation
import Testing
@testable import WindfallCLI

/// A case that sets none of the injection fields must see the fixture, the
/// context and the case hash it saw before those fields were added.
@Suite struct EvalFixtureGoldenTests {
    /// Set to a file path to write the golden source there instead of checking it.
    static let writePath = ProcessInfo.processInfo.environment["WINDFALL_WRITE_FIXTURE_GOLDEN"]

    @Test func casesWithoutInjectionFieldsMatchTheBaseline() throws {
        if let path = Self.writePath {
            try EvalFixtureGolden.writeSource(to: path)
            return
        }
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        let now = try EvalFixtureGolden.render(fixtures: fixtures).split(separator: "\n")
        let expected = EvalFixtureGoldenData.text.split(separator: "\n")
        #expect(expected.count > 3 * 285, "golden size")
        #expect(now.count == expected.count, "line count")
        for (a, b) in zip(now, expected) where a != b {
            Issue.record("got \(a), want \(b)")
        }
    }
}
