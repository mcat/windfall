import Foundation
import Testing
import WindfallKit
import WindfallRisk
@testable import WindfallCLI

/// The validators that wrap the linter pass the request's context on, so
/// `stdinLint` (Evals/experiments/stdin-input.md) acts in normal use, in
/// `--verbose` and in the eval. Without that, the protocol's default would
/// drop the context and the rule would never run.
@Suite("Validator wrappers pass the context on")
struct StdinValidatorWrapperTests {
    static let piped = ShellContext(cwd: "~/p", shell: "/bin/zsh", osVersion: "macOS", dirListing: ["notes.txt"],
                                    stdinExcerpt: "b\na", stdinIsPiped: true)
    static let command = "sort notes.txt"

    static var linter: CommandLinter {
        var linter = CommandLinter(checksSyntax: false)
        linter.features.stdinLint = true
        return linter
    }

    static func pipedErrors(_ issues: [ValidationIssue]) -> Int {
        issues.filter { $0.severity == .error && $0.message.contains("piped in") }.count
    }

    @Test func shellNames() async {
        let wrapped = ShellNamesValidator(inner: Self.linter, names: ["ll"])
        #expect(Self.pipedErrors(await wrapped.validate(Self.command, context: Self.piped)) == 1)
        #expect(Self.pipedErrors(await wrapped.validate(Self.command)) == 0)
    }

    @Test func tracing() async {
        let trace = AttemptTrace()
        let wrapped = TracingValidator(inner: Self.linter, trace: trace)
        #expect(Self.pipedErrors(await wrapped.validate(Self.command, context: Self.piped)) == 1)
    }

    @Test func recording() async {
        let recorder = EvalRecorder()
        recorder.begin()
        let wrapped = RecordingValidator(inner: Self.linter, recorder: recorder)
        #expect(Self.pipedErrors(await wrapped.validate(Self.command, context: Self.piped)) == 1)
    }

    /// The eval hands its config's switches to the linter.
    @Test func theEvalFactoryConfiguresTheRule() async throws {
        let settings = try EvalTestSupport.settings { $0.features.stdinLint = true }
        let factory = EvalTestSupport.factory(settings, responder: ScriptedResponder(["ls"]),
                                              validator: CommandLinter(checksSyntax: false))
        #expect(Self.pipedErrors(await factory.configuredValidator.validate(Self.command, context: Self.piped)) == 1)
        let off = EvalTestSupport.factory(try EvalTestSupport.settings(), responder: ScriptedResponder(["ls"]),
                                          validator: CommandLinter(checksSyntax: false))
        #expect(Self.pipedErrors(await off.configuredValidator.validate(Self.command, context: Self.piped)) == 0)
    }
}
