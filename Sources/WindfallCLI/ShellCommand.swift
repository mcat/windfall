import Foundation
import WindfallCapture

/// `windfall shell`: runs your zsh inside windfall so `wf ?` can read what
/// your commands printed. Opt-in; see `help` for the .zshrc lines.
enum ShellCommand {
    enum Action: Sendable, Equatable {
        /// Start the shell. `login` makes it a login shell.
        case start(login: Bool)
        /// Exit 0 when `windfall shell` can start here, else print why and exit 1.
        case check
        /// Delete every captured output.
        case forget
        /// Say whether this terminal runs inside windfall shell and what is kept.
        case status
        case help
    }

    static let subwords: Set<String> = ["status", "check", "forget", "login", "help"]
    static let usage = "usage: windfall shell [status | check | forget | login | help]"

    static func parse(_ words: [String]) throws -> Action {
        switch words {
        case []: return .start(login: false)
        case ["--login"], ["-l"], ["login"]: return .start(login: true)
        case ["--check"], ["check"]: return .check
        case ["--forget"], ["forget"]: return .forget
        case ["--status"], ["status"]: return .status
        case ["--help"], ["-h"], ["help"]: return .help
        default: throw ArgumentError(usage)
        }
    }

    static func run(_ action: Action, environment: [String: String] = ProcessInfo.processInfo.environment) -> Int32 {
        switch action {
        case .start(let login):
            guard ShellLauncher.interactive else {
                Output.err("windfall shell: needs a terminal. Run it at a prompt, or see windfall shell --help.\n")
                return 1
            }
            return ShellLauncher.run(environment: environment, login: login)
        case .check:
            if let problem = ShellLauncher.problem(environment: environment, interactive: ShellLauncher.interactive) {
                Output.err("windfall shell: \(problem)\n")
                return 1
            }
            return 0
        case .forget:
            return forget(environment: environment)
        case .status:
            Output.out(status(environment: environment))
            return 0
        case .help:
            Output.out(help)
            return 0
        }
    }

    static func forget(environment: [String: String]) -> Int32 {
        let store = CaptureStore(environment: environment)
        do {
            let count = try store.forget()
            Output.out(count == 0 ? "Nothing to forget.\n" : "Forgot \(count) captured \(count == 1 ? "output" : "outputs").\n")
            return 0
        } catch {
            Output.err("windfall: could not delete \(store.root.path): \(error.localizedDescription)\n")
            return 1
        }
    }

    static func status(environment: [String: String]) -> String {
        let store = CaptureStore(environment: environment)
        let folder = (store.root.path as NSString).abbreviatingWithTildeInPath
        guard let session = store.session, !(environment[CaptureStore.insideKey] ?? "").isEmpty else {
            return "windfall shell is off in this terminal. Start it with: windfall shell\n"
        }
        let count = store.entries(of: session)?.count ?? 0
        // Nothing is kept without the zsh hooks that mark each command's output.
        let empty = count > 0 ? "" : "Nothing kept yet. If that stays so, check that ~/.zshrc has eval \"$(windfall init zsh)\".\n"
        return """
            windfall shell is on (session \(session)): \(count) of the last \(CaptureStore.maxEntries) commands kept.
            Output is redacted and kept in \(folder) until this shell exits. wf forget deletes it.

            """ + empty
    }

    static let help = """
        windfall shell: run zsh inside windfall so wf ? can read what commands printed.

        Most terminals, Warp included, give other programs no way to read what a
        command printed. windfall shell keeps it for you. It is opt-in.

        Usage:
          windfall shell             start zsh inside windfall (exit leaves it)
          windfall shell login       the same, as a login shell (also --login, -l)
          windfall shell check       exit 0 when it can start here; else say why (also --check)
          windfall shell status      is it on here, and what is kept (also --status)
          windfall shell forget      delete all captured output (also --forget, wf forget)

        Turn it on: put these lines at the top of ~/.zshrc, before anything slow.
        Keep eval "$(windfall init zsh)" further down: its hooks mark where each
        command's output starts and ends. The lines do nothing when windfall is
        missing, the terminal is not interactive, or you are already inside.

          if [[ -o interactive && -z $WINDFALL_PTY && -z $WINDFALL_NO_SHELL ]] &&
             command -v windfall >/dev/null && windfall shell --check 2>/dev/null; then
            exec windfall shell
          fi

        Turn it off: delete those lines, or open a terminal with WINDFALL_NO_SHELL=1.
        If windfall shell cannot start, you get your plain zsh instead.

        What is kept: the last \(CaptureStore.maxEntries) commands of each shell, with escape codes removed,
        secrets redacted and at most 64 KB each, readable only by you, and deleted
        when the shell exits. Commands that start with a space and windfall's own
        calls are not kept. Output goes to the model only when you ask (wf ?, a
        question, Ctrl-G), and a command it suggests still needs your approval.

        Warp: windfall passes every byte through unchanged, but it has not been
        tried with Warp's own shell integration. If blocks look wrong, try
        windfall shell --login, or turn it off.

        """
}
