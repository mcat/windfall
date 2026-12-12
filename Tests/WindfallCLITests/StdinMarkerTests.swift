import Foundation
import Testing
import WindfallApp
import WindfallKit
@testable import WindfallCLI

/// `ShellContext.stdinIsPiped` tells piped input from a failed command's
/// output, which the Ctrl-G fix puts in the same `stdinExcerpt`. The
/// piped-input switches (Evals/experiments/stdin-input.md) act only on the first.
@Suite("Piped-input marker")
struct StdinMarkerTests {
    @Test func pipedInputMarksTheContext() {
        let piped = PipedInput(data: Data("b\na\n".utf8), isComplete: true)
        let context = ProposeCommand.collectContext(piped: piped)
        #expect(context.stdinExcerpt != nil)
        #expect(context.stdinIsPiped)
        #expect(context.hasPipedInput)
    }

    @Test func aFixRequestsOutputIsNotPipedInput() {
        let context = ProposeCommand.collectContext(piped: nil, output: FixRequest.excerpt("make: *** [all] Error 2"))
        #expect(context.stdinExcerpt != nil)
        #expect(!context.stdinIsPiped)
        #expect(!context.hasPipedInput)
    }

    @Test func noInputIsNotPipedInput() {
        let context = ProposeCommand.collectContext(piped: nil)
        #expect(context.stdinExcerpt == nil)
        #expect(!context.hasPipedInput)
    }

    @Test func emptyPipedInputIsNotPipedInput() {
        let context = ProposeCommand.collectContext(piped: PipedInput(data: Data(), isComplete: true))
        #expect(!context.hasPipedInput)
    }

    /// The eval marks a stdin case's context and leaves a fix case's alone,
    /// the way `windfall` and the Ctrl-G fix build them.
    @Test func theEvalMarksStdinCasesOnly() throws {
        let fixtures = try EvalFixtures()
        defer { fixtures.remove() }
        let settings = try EvalTestSupport.settings()
        let runner = EvalCaseRunner(factory: EvalTestSupport.factory(settings, responder: ScriptedResponder(["ls"])), fixtures: fixtures)
        let perturbation = EvalPerturbation.pinned(settings.config.fixture)
        let stdin = try Self.decode(#""id":"s","request":"sort these","kind":"stdin","stdin":"b\na\n""#)
        let fix = try Self.decode(#""id":"f","request":"fix it","kind":"fix","lastCommand":"make","lastStatus":2,"lastOutput":"make: *** [all] Error 2""#)
        let plain = try Self.decode(#""id":"p","request":"list files""#)

        let stdinContext = runner.context(for: stdin, perturbation: perturbation)
        #expect(stdinContext.hasPipedInput)
        let fixContext = runner.context(for: fix, perturbation: perturbation)
        #expect(fixContext.stdinExcerpt != nil)
        #expect(!fixContext.hasPipedInput)
        #expect(!runner.context(for: plain, perturbation: perturbation).hasPipedInput)
    }

    /// The marker stays out of the JSON, so the eval's context hashes
    /// (`EvalFixtureGolden`) and any stored context are unchanged.
    @Test func theMarkerIsNotEncoded() throws {
        var context = ShellContext(cwd: "~/p", shell: "/bin/zsh", osVersion: "macOS", stdinExcerpt: "a")
        let unmarked = try EvalHash.canonicalJSON(context)
        context.stdinIsPiped = true
        #expect(try EvalHash.canonicalJSON(context) == unmarked)
        #expect(!String(decoding: unmarked, as: UTF8.self).contains("stdinIsPiped"))
        let decoded = try JSONDecoder().decode(ShellContext.self, from: JSONEncoder().encode(context))
        #expect(decoded.stdinExcerpt == "a" && !decoded.stdinIsPiped)
    }

    /// A case from its own fields plus the required ones every case needs.
    static func decode(_ fields: String) throws -> EvalCase {
        let json = "{" + fields + #","category":"text","cwdFixture":"plain","acceptAny":["x"],"rejectAll":[],"expectedRisk":"safe"}"#
        return try JSONDecoder().decode(EvalCase.self, from: Data(json.utf8))
    }
}
