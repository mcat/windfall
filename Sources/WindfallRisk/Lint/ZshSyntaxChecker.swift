import Dispatch
import Foundation

/// Runs `/bin/zsh -f -n -c <command>` to check syntax without executing anything.
/// The command is passed as a single argument and never interpolated into another shell string.
enum ZshSyntaxChecker {
    static let zshPath = "/bin/zsh"

    /// False for a command zsh cannot be given as an argument: one with a NUL,
    /// which ends a C string. Process raises an uncaught exception for it, so
    /// it is never started; `CharacterRules` reports the NUL as an error.
    static func isCheckable(_ command: String) -> Bool {
        !command.unicodeScalars.contains("\u{0}")
    }

    /// Returns zsh's error message, or nil when the syntax is fine, zsh can't be started,
    /// the command holds a NUL (`isCheckable`), or the check takes longer than `timeout`.
    static func check(_ command: String, timeout: Duration) async -> String? {
        guard isCheckable(command) else { return nil }
        return await Task.detached(priority: .userInitiated) {
            runBlocking(command, timeout: timeout)
        }.value
    }

    private static func runBlocking(_ command: String, timeout: Duration) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: zshPath)
        process.arguments = ["-f", "-n", "-c", command]
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            return nil
        }
        let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
        if finished.wait(timeout: .now() + seconds) == .timedOut {
            process.terminate()
            return nil
        }
        guard process.terminationStatus != 0 else { return nil }
        let data = errors.fileHandleForReading.readDataToEndOfFile()
        let text = String(decoding: data, as: UTF8.self)
        return cleanMessage(text)
    }

    /// Drops the `zsh:1: ` prefix from each line.
    static func cleanMessage(_ text: String) -> String {
        let lines = text.split(separator: "\n").map { line -> String in
            let s = String(line)
            if let range = s.range(of: #"^zsh:\d+: "#, options: .regularExpression) {
                return String(s[range.upperBound...])
            }
            return s
        }
        let joined = lines.joined(separator: "; ")
        return joined.isEmpty ? "zsh reported a syntax error" : joined
    }
}
