import Foundation
import WindfallApp
import WindfallCapture
import WindfallKit
import WindfallModel

/// `windfall --widget --fix` (Ctrl-G on an empty prompt after a failure) and
/// `windfall --emit --fix`: proposes a fix for the last command.
///
/// The agent gets the failed command, its exit status and, when windfall shell
/// captured it, the command's output as context. The fix goes through the same
/// lint, risk check and approval as any proposal.
enum FixCommand {
    /// `environment` holds the failed command and its status, as the zsh
    /// integration exports them, and names the windfall home.
    static func run(
        mode: ProposeCommand.Mode, options: GlobalOptions, local: LocalModel?,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) async -> Int32 {
        guard let command = environment["WINDFALL_LAST_COMMAND"], !command.isEmpty else {
            return report("no last command to fix. Load the zsh integration: eval \"$(windfall init zsh)\"", mode: mode)
        }
        let status = environment["WINDFALL_LAST_STATUS"].flatMap { Int32($0.trimmingCharacters(in: .whitespaces)) } ?? 1
        if let reason = FixRequest.notAFailure(status) {
            return report(reason, mode: mode)
        }

        let outcome = OutcomeDraft.start(.fix, options: options, environment: environment)
        let output = CapturedOutput.latest(for: command, status: status, environment: environment)
        let context = ProposeCommand.collectContext(piped: nil, output: FixRequest.excerpt(output))
        let request = FixRequest.request(command: command, status: status)
        let proposed: ProposeCommand.Proposed
        do {
            proposed = try await ProposeCommand.propose(request, context: context, mode: mode, options: options, local: local,
                                                        environment: environment)
        } catch {
            outcome?.recordFailure(request: request, decision: .error)
            return ProposeCommand.fail(error, mode: mode)
        }
        let result = proposed.result
        guard !FixRequest.isSame(result.proposal.command, as: command) else {
            outcome?.recordFailure(request: request, decision: .none, result: result, source: proposed.source)
            return report("no fix found for exit \(status). wf ? explains what went wrong", mode: mode)
        }

        let ui = TerminalUI(surface: mode == .emit ? .terminal : .standardError)
        let note = FixRequest.note(failed: command, status: status, result: result, width: TerminalSize.columns())
        ui.compactNote = { _ in note }
        if mode == .emit { ui.notice(note) }
        return ProposeCommand.approve(result, request: request, context: context, mode: mode, piped: nil, options: options, ui: ui,
                                      outcome: outcome, source: proposed.source, environment: environment)
    }

    /// Writes a message the way each mode shows errors and returns 1.
    private static func report(_ message: String, mode: ProposeCommand.Mode) -> Int32 {
        Output.err((mode == .widget ? "" : "windfall: ") + message + "\n")
        return 1
    }
}

/// The output of a command, as `windfall shell` captured it.
enum CapturedOutput {
    /// The output of the newest captured run of `command` that exited with
    /// `status`: in this shell's session, else in the session written last.
    /// Nil outside `windfall shell` or when nothing matches. Stored commands
    /// are redacted, so the lookup compares redacted text.
    static func latest(for command: String, status: Int32, environment: [String: String]) -> String? {
        guard let found = CaptureStore(environment: environment).lookup() else { return nil }
        let wanted = SecretRedaction.redact(command).trimmingCharacters(in: .whitespacesAndNewlines)
        let entry = found.entries.last { entry in
            entry.command.trimmingCharacters(in: .whitespacesAndNewlines) == wanted && (entry.status == nil || entry.status == status)
        }
        guard let output = entry?.output, !output.isEmpty else { return nil }
        return output
    }
}
