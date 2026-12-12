/// What `windfall --emit` hands back to the zsh `wf` function: the approved
/// command on stdout, and what to do with it as the exit status.
///
/// windfall never runs anything in this mode. The shell does, in the current
/// shell, so `cd`, `export`, aliases and functions work and the command goes
/// into shell history. shell/windfall.zsh relies on these exact statuses.
public enum EmitAction: Sendable, Hashable {
    /// Run it with `eval` in the current shell. Exit 0, command on stdout.
    case run(String)
    /// Open it in `vared`, then check the result with `windfall --emit --edited`.
    /// Exit 10, command on stdout.
    case edit(String)
    /// Put it in the next prompt with `print -rz`, for the user to edit and run.
    /// Exit 11, command on stdout.
    case prompt(String)
    /// windfall copied it to the clipboard. Exit 0, nothing on stdout.
    case copied
    /// The user said no, or there was no terminal to ask on. Exit 130, nothing on stdout.
    case cancelled
    /// The request-side signal declined the request. Exit 0, nothing on stdout.
    case declined

    /// Exit status for `.edit`.
    public static let editStatus: Int32 = 10
    /// Exit status for `.prompt`.
    public static let promptStatus: Int32 = 11
    /// Exit status for `.cancelled`, the same as an interrupted command.
    public static let cancelStatus: Int32 = 130

    /// The process exit status for this action.
    public var exitStatus: Int32 {
        switch self {
        case .run, .copied, .declined: 0
        case .edit: Self.editStatus
        case .prompt: Self.promptStatus
        case .cancelled: Self.cancelStatus
        }
    }

    /// Exactly what goes to stdout: the command and a newline, or nothing.
    public var standardOutput: String {
        switch self {
        case .run(let command), .edit(let command), .prompt(let command): command + "\n"
        case .copied, .cancelled, .declined: ""
        }
    }
}
