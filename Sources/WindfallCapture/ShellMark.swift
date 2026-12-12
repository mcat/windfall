import Foundation

/// A mark the shell writes into its output so `windfall shell` can tell
/// prompts, command lines and command output apart.
///
/// windfall.zsh writes them only when `WINDFALL_PTY` is set:
/// - preexec: the command line as `ESC ] 6973 ; windfall ; cmd ; <base64> BEL`,
///   then `ESC ] 133 ; C BEL` right before the command runs;
/// - precmd: `ESC ] 133 ; D ; <exit status> BEL`, then `ESC ] 133 ; A BEL`.
///
/// Inside `windfall shell` each of these marks ends with one more field,
/// `;wf=<token>`, where the token is a random value windfall shell gives its
/// shell in `WINDFALL_PTY_TOKEN`. Marks without it, as in a replayed terminal
/// recording, text fetched with curl or a remote shell over ssh, are output
/// like any other, so they cannot end, start or flood the capture. (A program
/// that reads its environment could forge one; it could as well write the
/// capture files, which belong to the same user.)
///
/// `ESC ] 7 ; file://host/path` (the usual way shells report their folder) is
/// read too, when the shell writes it. It carries no token.
public enum ShellMark: Sendable, Hashable {
    /// `133;A`: a prompt starts.
    case promptStart
    /// `133;C`: the command starts; what follows is its output.
    case commandStart
    /// `133;D[;status]`: the command ended with this exit status.
    case commandEnd(status: Int32?)
    /// The private `6973;windfall;cmd;<base64>` mark: the command line as typed.
    case commandLine(String)
    /// `7;file://host/path`: the shell's current folder.
    case workingDirectory(String)

    /// The private OSC number windfall uses for its own marks.
    public static let privateCode = "6973"

    /// The field that carries the session's token.
    public static let tokenPrefix = "wf="

    /// The mark an OSC payload (the bytes between `ESC ]` and the terminator)
    /// stands for, or nil when it is not one windfall reads. With a `token`,
    /// a prompt or command mark counts only when its last field is that token.
    public static func parse(payload: some Collection<UInt8>, token: String? = nil) -> ShellMark? {
        guard let text = String(bytes: payload, encoding: .utf8) else { return nil }
        if text.hasPrefix("7;") {
            return workingDirectory(fromURL: String(text.dropFirst(2)))
        }
        guard text.hasPrefix("133;") || text.hasPrefix(privateCode + ";windfall;cmd;") else { return nil }
        var fields = text.split(separator: ";", omittingEmptySubsequences: false)
        if let token {
            guard fields.count > 1, fields.last == Substring(tokenPrefix + token) else { return nil }
            fields.removeLast()
        } else if fields.first == "133" || fields.count == 5, fields.count > 2, fields.last?.hasPrefix(tokenPrefix) == true {
            fields.removeLast()
        }
        if fields.first == "133" {
            switch fields.dropFirst().first {
            case "A": return .promptStart
            case "C": return .commandStart
            case "D":
                let status = fields.dropFirst(2).first.flatMap { Int32($0) }
                return .commandEnd(status: status)
            default: return nil
            }
        }
        guard fields.count == 4,
              let data = Data(base64Encoded: String(fields[3]), options: .ignoreUnknownCharacters) else { return nil }
        return .commandLine(String(decoding: data, as: UTF8.self))
    }

    /// A new random token for one `windfall shell` session: 32 hex digits.
    public static func newToken() -> String {
        (0..<4).map { _ in String(format: "%08x", UInt32.random(in: 0...UInt32.max)) }.joined()
    }

    /// The folder in an OSC 7 value such as `file://host/Users/me/a%20b`.
    static func workingDirectory(fromURL value: String) -> ShellMark? {
        guard value.hasPrefix("file://") else { return nil }
        let rest = value.dropFirst("file://".count)
        guard let slash = rest.firstIndex(of: "/") else { return nil }
        let path = String(rest[slash...])
        return .workingDirectory(path.removingPercentEncoding ?? path)
    }
}
