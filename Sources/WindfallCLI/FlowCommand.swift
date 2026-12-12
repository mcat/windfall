import Foundation
import WindfallModel

/// The modes behind the zsh `wf` function and the Ctrl-G widget.
///
/// They exist so the shell, not windfall, can run an approved command: in the
/// current shell, where `cd`, `export`, aliases and functions work and the
/// command lands in shell history.
public enum FlowCommand: Sendable, Equatable {
    /// `windfall --emit -- request`: shows the panel on the terminal and prints
    /// only the approved command on stdout. The exit status says what the shell
    /// does with it, see `EmitAction`.
    case emit(request: String)
    /// `windfall --emit --edited [--unchanged | --proposed ORIGINAL] -- command`:
    /// checks a command the user edited in the shell, with the same exit
    /// statuses as `emit`. `unchanged` says the user accepted it as proposed;
    /// `proposed` is the command windfall showed before the edit.
    case edited(command: String, unchanged: Bool, proposed: String? = nil)
    /// `windfall --widget --fix` or `windfall --emit --fix`: proposes a fix for
    /// the last command, which failed.
    case fix(widget: Bool)
    /// `windfall --learn COMMAND -- request`: saves a command the shell ran with
    /// exit 0 to personal history, as `windfall "request"` does after its own runs.
    case learn(request: String, command: String)
    /// `windfall prewarm`: loads the model so the next request does not start cold.
    case prewarm

    /// False for the modes that never reach a generator.
    var callsModel: Bool {
        switch self {
        case .emit, .fix, .prewarm: true
        case .edited, .learn: false
        }
    }

    /// Runs the command and returns the exit status. `environment` holds the
    /// zsh integration's variables and names the windfall home.
    func run(options: GlobalOptions, local: LocalModel?, environment: [String: String] = ProcessInfo.processInfo.environment) async -> Int32 {
        switch self {
        case .emit(let request):
            return await ProposeCommand.run(request: request, mode: .emit, options: options, local: local, environment: environment)
        case .edited(let command, let unchanged, let proposed):
            return await EditedCommand.run(command: command, unchanged: unchanged, proposed: proposed, options: options, environment: environment)
        case .fix(let widget):
            return await FixCommand.run(mode: widget ? .widget : .emit, options: options, local: local, environment: environment)
        case .learn(let request, let command):
            return LearnCommand.run(request: request, command: command, options: options, environment: environment)
        case .prewarm:
            return await PrewarmCommand.run(local: local, environment: environment)
        }
    }
}

/// The flow flags seen while parsing, turned into a `FlowCommand` at the end.
struct FlowFlags {
    var emit = false
    var edited = false
    var unchanged = false
    var proposed: String?
    var fix = false
    var learn: String?

    /// The flow command these flags ask for, or nil when none was given.
    /// Throws for combinations that make no sense.
    func command(words: [String], widget: Bool) throws -> FlowCommand? {
        let text = words.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if let learn {
            guard !emit, !widget, !fix, !edited else { throw ArgumentError("--learn does not combine with --emit, --widget or --fix") }
            guard !learn.trimmingCharacters(in: .whitespaces).isEmpty else { throw ArgumentError("--learn needs a command") }
            guard !text.isEmpty else { throw ArgumentError("--learn needs the request after --") }
            return .learn(request: text, command: learn)
        }
        if unchanged, !edited { throw ArgumentError("--unchanged goes with --edited") }
        if proposed != nil, !edited || unchanged { throw ArgumentError("--proposed goes with --edited, not with --unchanged") }
        if edited, !emit { throw ArgumentError("--edited goes with --emit") }
        if emit, widget { throw ArgumentError("use --emit or --widget, not both") }
        if fix {
            guard emit || widget else { throw ArgumentError("--fix goes with --widget or --emit") }
            guard !edited else { throw ArgumentError("--fix does not combine with --edited") }
            guard text.isEmpty else { throw ArgumentError("--fix takes no request: it fixes your last command") }
            return .fix(widget: widget)
        }
        if edited {
            guard !text.isEmpty else { throw ArgumentError("--edited needs the command after --") }
            return .edited(command: text, unchanged: unchanged, proposed: proposed)
        }
        if emit {
            guard !text.isEmpty else { throw ArgumentError("type a request first") }
            return .emit(request: text)
        }
        return nil
    }
}
