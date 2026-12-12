import Darwin
import Foundation
import WindfallKit

/// Starts the user's zsh inside `windfall shell`, or the plain zsh when that
/// cannot work, so a new terminal always gets a shell.
public enum ShellLauncher {
    /// Set to 1 to keep `windfall shell` off. The plain-shell fallback sets
    /// it too, so a .zshrc that starts `windfall shell` cannot loop.
    public static let offKey = "WINDFALL_NO_SHELL"

    /// The user's zsh: `$SHELL` when it is a zsh, else /bin/zsh.
    public static func shellPath(environment: [String: String]) -> String {
        if let shell = environment["SHELL"], (shell as NSString).lastPathComponent.hasPrefix("zsh"), access(shell, X_OK) == 0 {
            return shell
        }
        return "/bin/zsh"
    }

    /// Why `windfall shell` should not start here, or nil when it can.
    /// - Parameter interactive: whether stdin and stdout are terminals.
    public static func problem(environment: [String: String], interactive: Bool) -> String? {
        if !(environment[offKey] ?? "").isEmpty { return "turned off by \(offKey)" }
        if !(environment[CaptureStore.insideKey] ?? "").isEmpty { return "already inside windfall shell" }
        guard interactive else { return "not a terminal" }
        if environment["TERM"] == "dumb" { return "TERM is dumb" }
        if environment["INSIDE_EMACS"] != nil { return "inside Emacs" }
        let shell = shellPath(environment: environment)
        guard access(shell, X_OK) == 0 else { return "no zsh at \(shell)" }
        let master = posix_openpt(O_RDWR | O_NOCTTY)
        guard master >= 0 else { return "cannot open a pseudo-terminal" }
        close(master)
        do {
            try CaptureStore(root: CaptureStore.rootURL(environment: environment), session: nil).prepareRoot()
        } catch {
            return error.localizedDescription
        }
        return nil
    }

    /// True when stdin and stdout are both terminals.
    public static var interactive: Bool { isatty(STDIN_FILENO) != 0 && isatty(STDOUT_FILENO) != 0 }

    /// The variable that gives the shell the session's mark token, see `ShellMark`.
    public static let tokenKey = "WINDFALL_PTY_TOKEN"

    /// The shell's environment: the caller's, with the session and its mark
    /// token set, the last-command variables of the outer shell removed, and
    /// SHLVL lowered by one, because windfall takes the place of the shell
    /// that started it.
    public static func childEnvironment(_ environment: [String: String], session: String, token: String) -> [String: String] {
        var env = environment
        env[CaptureStore.insideKey] = "1"
        env[CaptureStore.sessionKey] = session
        env[tokenKey] = token
        env[offKey] = nil
        env["WINDFALL_LAST_COMMAND"] = nil
        env["WINDFALL_LAST_STATUS"] = nil
        if let level = env["SHLVL"].flatMap({ Int($0) }), level > 0 { env["SHLVL"] = String(level - 1) }
        return env
    }

    /// Replaces windfall with the plain shell. Used when `windfall shell`
    /// cannot start, so the terminal still gets a working shell.
    public static func execPlainShell(environment: [String: String], login: Bool, note: String?) -> Never {
        if let note { FileHandle.standardError.write(Data("windfall shell: \(note). Starting plain zsh.\n".utf8)) }
        var env = environment
        env[offKey] = "1"
        let shell = shellPath(environment: environment)
        let name = (login ? "-" : "") + (shell as NSString).lastPathComponent
        let argv = CStringArray([name])
        let envp = CStringArray(env.map { "\($0.key)=\($0.value)" }.sorted())
        execve(shell, argv.pointers, envp.pointers)
        FileHandle.standardError.write(Data("windfall shell: cannot start \(shell): \(String(cString: strerror(errno)))\n".utf8))
        exit(127)
    }

    /// Runs a whole `windfall shell` session and returns its exit status.
    /// On any failure before the shell is running, it does not return: it
    /// starts the plain shell in windfall's place.
    public static func run(environment: [String: String], login: Bool) -> Int32 {
        if let problem = problem(environment: environment, interactive: interactive) {
            if problem == "already inside windfall shell" {
                FileHandle.standardError.write(Data("windfall shell: already on in this terminal\n".utf8))
                return 0
            }
            execPlainShell(environment: environment, login: login, note: problem)
        }
        let session = CaptureStore.newSessionName()
        let store = CaptureStore(root: CaptureStore.rootURL(environment: environment), session: session)
        store.pruneStaleSessions()
        guard let writer = CaptureWriter(store: store), let folder = store.sessionDirectory else {
            execPlainShell(environment: environment, login: login, note: "no session")
        }
        do {
            // capture/ first, by the store's rules, so the session folder never makes it with the default mode.
            try store.prepareRoot()
            try PrivateFiles.makeFolder(folder)
        } catch {
            execPlainShell(environment: environment, login: login, note: error.localizedDescription)
        }
        // A crash must not leave the session's output on disk.
        TerminalMode.removeOnCrash(files: CaptureWriter.fileNames.map { folder.appendingPathComponent($0).path }, folder: folder.path)
        let token = ShellMark.newToken()

        var size = winsize()
        if ioctl(STDIN_FILENO, TIOCGWINSZ, &size) != 0 || size.ws_row == 0 || size.ws_col == 0 {
            size = winsize(ws_row: 24, ws_col: 80, ws_xpixel: 0, ws_ypixel: 0)
        }
        let shell = shellPath(environment: environment)
        let name = (login ? "-" : "") + (shell as NSString).lastPathComponent
        let child: PtyChild
        do {
            child = try PtyChild.spawn(
                path: shell, arguments: [name], environment: childEnvironment(environment, session: session, token: token),
                mode: TerminalMode.current(STDIN_FILENO), size: size
            )
        } catch {
            writer.removeSession()
            execPlainShell(environment: environment, login: login, note: error.description)
        }
        guard TerminalMode.enterRaw(STDIN_FILENO) else {
            kill(child.pid, SIGKILL)
            writer.removeSession()
            execPlainShell(environment: environment, login: login, note: "cannot set the terminal mode")
        }

        let recorder = CaptureRecorder(token: token) { writer.record($0) }
        let status = PtyProxy(child: child, recorder: recorder).run()
        TerminalMode.restore()
        TerminalMode.forget()
        writer.flush()
        writer.removeSession()
        return status
    }
}
