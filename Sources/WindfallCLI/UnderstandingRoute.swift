import Foundation
import WindfallModel

/// The commands that help the user understand what just happened:
/// `windfall shell`, `wf forget`, `wf ?` and questions about the last output.
///
/// `WindfallCLI.main` calls `run` before the main argument parser, so these
/// work the same whether typed directly (`windfall ? why`) or sent by the zsh
/// `wf` function (`windfall --emit -- "? why"`). Anything else is left to the
/// main parser by returning nil.
enum UnderstandingRoute {
    /// What a command line asks this file for.
    enum Request: Sendable, Equatable {
        case shell(ShellCommand.Action)
        case forget
        /// A question about the last output; nil asks what happened.
        case answer(question: String?, strength: OutputRouter.Strength)
        /// `explain COMMAND`, sent as a request by the `wf` function.
        case explain(String)
        case notOurs
    }

    /// The flags this route understands in front of its words.
    struct Flags: Sendable, Equatable {
        var emit = false
        /// Sent by the Ctrl-G widget with what is typed in the prompt.
        var widget = false
        var options = GlobalOptions()
    }

    /// The widget's exit status when what is typed is a question about the
    /// last output. Nothing is printed and the model is not asked: the shell
    /// asks it with `wf`, as if typed, so the answer and any suggested command
    /// get the usual output, panel and history.
    static let widgetQuestionStatus: Int32 = 12

    /// Runs the request in `arguments`, or returns nil when it is not one of
    /// these. `environment` holds the zsh integration's variables and names
    /// the windfall home.
    static func run(
        _ arguments: [String], local: LocalModel?, environment: [String: String] = ProcessInfo.processInfo.environment
    ) async -> Int32? {
        guard let (flags, words) = split(arguments) else { return nil }
        let request = classify(words)
        // Ctrl-G sends what is typed. A question about the last output goes
        // back to the shell to ask with wf; anything else stays a command request.
        if flags.widget {
            guard !flags.emit, case .answer(_, .strong) = request else { return nil }
            return widgetQuestionStatus
        }
        switch request {
        case .notOurs:
            return nil
        case .shell(.start) where flags.emit:
            Output.err("windfall shell: start it on a line of its own: windfall shell\n")
            return 1
        case .shell(let action):
            return ShellCommand.run(action, environment: environment)
        case .forget:
            return ShellCommand.run(.forget, environment: environment)
        case .explain(let text):
            return await ExplainCommand.run(text: text, options: flags.options, local: local, environment: environment)
        case .answer(let question, let strength):
            let surface: AnswerCommand.Surface = flags.options.brief ? .brief : flags.emit ? .emit : .direct
            let request = words.joined(separator: " ")
            return await AnswerCommand.run(
                question: question, surface: surface, options: flags.options, local: local,
                fallbackRequest: strength == .weak ? request : nil, environment: environment
            )
        }
    }

    /// The flags and the words, or nil when a flag this route does not know
    /// is given (`--fix`, `--help`, eval flags and the rest). Flags may come
    /// anywhere before `--`; after `shell`, every word is the shell's own, and
    /// after `explain` and its first word, every word is the command to
    /// explain, so `wf explain ls -la` needs no quotes.
    static func split(_ arguments: [String]) -> (Flags, [String])? {
        var flags = Flags()
        var words: [String] = []
        var afterDashes = false
        for arg in arguments {
            if afterDashes || words.first == "shell" || (words.first == "explain" && words.count > 1) {
                words.append(arg)
            } else if arg == "--" {
                afterDashes = true
            } else if arg.hasPrefix("-"), arg.count > 1 {
                switch arg {
                case "--emit": flags.emit = true
                case "--widget": flags.widget = true
                case "--brief": flags.options.brief = true
                case "--remote", "--cloud": flags.options.forceRemote = true
                case "--no-history": flags.options.noHistory = true
                case "--verbose", "-v": flags.options.verbose = true
                default: return nil
                }
            } else {
                words.append(arg)
            }
        }
        return words.isEmpty ? nil : (flags, words)
    }

    /// True when the words after `explain` are about the last output rather
    /// than a command to explain: they name it or ask what happened ("this
    /// error", "why it failed", "the output above"), or point at it and do
    /// not start with a command's name. `explain ls -la` stays a command.
    static func explainsOutput(_ rest: [String], namesCommand: (String) -> Bool = AnswerFormatter.namesCommand) -> Bool {
        let words = OutputRouter.words(rest.joined(separator: " "))
        guard let first = words.first, let typed = rest.first else { return false }
        if OutputRouter.asksAboutWhatHappened(words) { return true }
        guard OutputRouter.pointsAtOutput(words) else { return false }
        // `what` and `which` are also programs; as the first word of a phrase they ask a question.
        return OutputRouter.questionWords.contains(first) || !namesCommand(typed)
    }

    /// What `words` ask for. The `wf` function may send them as one quoted
    /// string, so they are split at spaces first.
    static func classify(_ words: [String]) -> Request {
        let tokens = words.flatMap { $0.split(separator: " ").map(String.init) }
        guard let first = tokens.first else { return .notOurs }
        let rest = Array(tokens.dropFirst())
        switch first {
        case "shell":
            guard let action = try? ShellCommand.parse(rest) else { return .notOurs }
            return .shell(action)
        case "forget":
            return rest.isEmpty ? .forget : .notOurs
        case "explain":
            let text = rest.joined(separator: " ")
            // `explain`, `explain this`, `explain the output`: the last output.
            if text.isEmpty || OutputRouter.isExplainOnly(["explain"] + OutputRouter.words(text)) {
                return .answer(question: nil, strength: .strong)
            }
            return explainsOutput(rest) ? .answer(question: "explain " + text, strength: .strong) : .explain(text)
        default:
            let text = words.joined(separator: " ")
            switch OutputRouter.route(text) {
            case .command: return .notOurs
            case .output(let question, let strength):
                let plain = question.map { OutputRouter.isExplainOnly(OutputRouter.words($0)) } ?? true
                return .answer(question: plain ? nil : question, strength: strength)
            }
        }
    }
}
