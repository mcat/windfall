import Foundation
import WindfallApp
import WindfallCapture
import WindfallKit

/// Finds the output `wf ?` explains: what `windfall shell` captured for the
/// last command, or what was piped in.
enum LastOutput {
    /// Where the output came from.
    enum Source: Sendable, Equatable {
        /// windfall shell captured it.
        case captured(CaptureEntry)
        /// It was piped into windfall.
        case piped(String)
        /// windfall ran the command again after asking. `timedOut` says it was
        /// stopped at the time limit; `cut`, that its output was too long.
        case rerun(command: String, output: String, status: Int32?, cut: Bool, timedOut: Bool)
    }

    /// The captured entry for the shell's last command.
    ///
    /// The newest entry of the session must be the command zsh reports as the
    /// last one (`WINDFALL_LAST_COMMAND`, with the same exit status), so a
    /// stale or foreign capture is never explained. windfall's own answers
    /// (`wf ?`, `wf "why did it fail"`, a cancelled `wf` request) are then
    /// skipped back over, so asking twice explains the same command. An entry
    /// from another terminal's session also needs the same folder.
    static func captured(environment: [String: String], cwd: String) -> CaptureEntry? {
        guard let last = environment["WINDFALL_LAST_COMMAND"], !last.isEmpty,
              let found = CaptureStore(environment: environment).lookup(),
              let newest = found.entries.last else { return nil }
        let status = environment["WINDFALL_LAST_STATUS"].flatMap { Int32($0.trimmingCharacters(in: .whitespaces)) }
        guard normalized(newest.command) == normalized(SecretRedaction.redact(last)),
              status == nil || newest.status == nil || newest.status == status else { return nil }
        guard let entry = found.entries.last(where: { !isWindfallAnswer($0) }) else { return nil }
        if !found.isCurrentSession, entry.cwd != CaptureEntry.unknownFolder, entry.cwd != cwd { return nil }
        return entry
    }

    static func normalized(_ command: String) -> String {
        command.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// True for an entry whose output is windfall talking, not a command's
    /// output: an answer, an explanation, `forget`, `shell`, or a request the
    /// user cancelled (exit 130).
    static func isWindfallAnswer(_ entry: CaptureEntry) -> Bool {
        guard let words = windfallArguments(entry.command) else { return false }
        if entry.status == 130 { return true }
        switch UnderstandingRoute.classify(words) {
        case .shell, .forget, .answer, .explain: return true
        case .notOurs: return false
        }
    }

    /// The arguments of a command line that runs windfall (`wf`, `windfall`,
    /// a path to it, after `noglob` or `command`), or nil for any other command.
    static func windfallArguments(_ line: String) -> [String]? {
        guard var words = RerunAllowlist.words(line.trimmingCharacters(in: .whitespaces)) else { return nil }
        while let first = words.first, ["noglob", "command", "builtin", "nocorrect"].contains(first) { words.removeFirst() }
        guard let program = words.first else { return nil }
        let name = program.hasPrefix("\\") ? String(program.dropFirst()) : program
        guard name == "wf" || name == "windfall" || name.hasSuffix("/windfall") else { return nil }
        return Array(words.dropFirst())
    }

    /// Text piped into windfall, plain and redacted, or nil when stdin is a terminal.
    static func piped() -> String? {
        guard Output.stdinHasData, let raw = ContextCollector.readPipedStdin() else { return nil }
        let text = SecretRedaction.redact(OutputCleaner.clean(Array(raw.utf8)))
        return text.isEmpty ? nil : text
    }
}
