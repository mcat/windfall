import Foundation
import Testing
import WindfallApp
@testable import WindfallCLI

/// The zsh script behind `wf` and Ctrl-G, run in a throwaway zsh with a
/// temporary HOME and ZDOTDIR. No rc files are read (`zsh -f`).
@Suite struct ShellScriptFlowTests {
    static let script = ShellScriptTests.repoRoot.appending(path: "shell/windfall.zsh").path

    /// Runs `body` in `zsh -f` after sourcing the script. Returns stdout, stderr and status.
    static func zsh(_ body: String, environment extra: [String: String] = [:]) throws -> (out: String, err: String, status: Int32) {
        let home = FileManager.default.temporaryDirectory.appending(path: "wf-zsh-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-f", "-c", "source \(script)\n" + body]
        var environment = ["HOME": home.path, "ZDOTDIR": home.path, "TMPDIR": home.path + "/", "PATH": "/usr/bin:/bin",
                           "WINDFALL_HOME": home.appending(path: "wf").path, "WINDFALL_BIN": "/usr/bin/false"]
        environment.merge(extra) { $1 }
        process.environment = environment
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (String(decoding: outData, as: UTF8.self), String(decoding: errData, as: UTF8.self), process.terminationStatus)
    }

    @Test func theScriptParses() throws {
        let check = Process()
        check.executableURL = URL(fileURLWithPath: "/bin/zsh")
        check.arguments = ["-n", Self.script]
        try check.run()
        check.waitUntilExit()
        #expect(check.terminationStatus == 0)
    }

    @Test func sourcingIsSilentWithoutATerminal() throws {
        let run = try Self.zsh("print -r -- ok")
        #expect(run.out == "ok\n")
        #expect(run.err.isEmpty)
    }

    @Test func marksAppearOnlyInsideWindfallShell() throws {
        let body = "_windfall_preexec 'ls -la'; (exit 3); _windfall_precmd"
        let outside = try Self.zsh(body)
        #expect(!outside.out.contains("\u{1B}"))

        let inside = try Self.zsh(body, environment: ["WINDFALL_PTY": "1"])
        let encoded = Data("ls -la".utf8).base64EncodedString()
        #expect(inside.out.hasPrefix("\u{1B}]6973;windfall;cmd;\(encoded)\u{07}\u{1B}]133;C\u{07}"))
        #expect(inside.out.contains("\u{1B}]133;D;3\u{07}"))
        #expect(inside.out.hasSuffix("\u{1B}]133;A\u{07}"))
        #expect(inside.out.contains("\u{1B}]7;file://"))
    }

    @Test func windfallsOwnCallsAreNotMarkedOrRemembered() throws {
        let run = try Self.zsh(
            "_windfall_preexec 'wf ?'; _windfall_precmd; print -r -- \"last=${WINDFALL_LAST_COMMAND-none}\"",
            environment: ["WINDFALL_PTY": "1"])
        #expect(!run.out.contains("133;C"))
        #expect(!run.out.contains("133;D"))
        #expect(run.out.contains("last=none"))
    }

    @Test func precmdExportsTheLastCommandAndKeepsTheStatus() throws {
        let run = try Self.zsh("_windfall_preexec 'make test'; (exit 2); _windfall_precmd; print -r -- \"$? $WINDFALL_LAST_COMMAND $WINDFALL_LAST_STATUS\"")
        #expect(run.out.hasSuffix("2 make test 2\n"))
        // Kept shell-local (+x): child processes other than windfall do not inherit it.
        let child = try Self.zsh("export WINDFALL_LAST_COMMAND=leaked; source \(Self.script); _windfall_preexec 'make test'; (exit 2); _windfall_precmd; _windfall_preexec '/usr/bin/printenv'; /usr/bin/printenv WINDFALL_LAST_COMMAND || print -r -- unexported")
        #expect(child.out.hasSuffix("unexported\n"))
        // A simple direct windfall call gets it for that command alone, and precmd unexports it again.
        let direct = try Self.zsh("""
            _windfall_preexec 'make test'; (exit 2); _windfall_precmd
            _windfall_preexec 'noglob windfall "?"'
            /usr/bin/printenv WINDFALL_LAST_COMMAND
            _windfall_precmd
            /usr/bin/printenv WINDFALL_LAST_COMMAND || print -r -- unexported-again
            """)
        #expect(direct.out.hasSuffix("make test\nunexported-again\n"))
        // A pipeline with windfall does not export it to the other stages.
        let piped = try Self.zsh("""
            _windfall_preexec 'make test'; (exit 2); _windfall_precmd
            _windfall_preexec 'windfall "?" | cat'
            /usr/bin/printenv WINDFALL_LAST_COMMAND || print -r -- not-piped
            """)
        #expect(piped.out.hasSuffix("not-piped\n"))
    }

    @Test func noHintWithoutAnInteractiveTerminal() throws {
        let run = try Self.zsh("_windfall_preexec 'false'; (exit 1); _windfall_precmd")
        #expect(!run.err.contains("wf: exit"))
    }

    @Test func wfIsAFunctionBehindANoglobAlias() throws {
        let run = try Self.zsh("whence -w wf; alias wf; functions wf >/dev/null && print -r -- function")
        #expect(run.out.contains("wf: alias"))
        #expect(run.out.contains("wf='noglob wf'"))
        #expect(run.out.contains("function"))
    }

    @Test func aUserWfIsLeftAlone() throws {
        let user = Process()
        user.executableURL = URL(fileURLWithPath: "/bin/zsh")
        user.arguments = ["-f", "-c", "wf() { print -r -- mine }; source \(Self.script); wf"]
        user.environment = ["PATH": "/usr/bin:/bin", "HOME": FileManager.default.temporaryDirectory.path]
        let out = Pipe()
        user.standardOutput = out
        try user.run()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        user.waitUntilExit()
        #expect(text == "mine\n")
    }

    /// The statuses the function handles are the ones EmitAction uses.
    @Test func theFunctionUsesEmitActionStatuses() {
        let text = ShellScript.zsh
        #expect(text.contains("(\(EmitAction.editStatus))"))
        #expect(text.contains("(\(EmitAction.promptStatus)) print -rz"))
        #expect(text.contains("--emit --edited --unchanged --"))
        #expect(text.contains("--widget --fix"))
        #expect(text.contains("explain --brief"))
        #expect(text.contains("call_status == \(UnderstandingRoute.widgetQuestionStatus)"))
        #expect(text.contains("prewarm </dev/null >/dev/null 2>&1 &"))
    }

    /// wf puts the approved command in the prompt (print -z) and in history
    /// (print -s) with -r: without it print reads backslash escapes, so
    /// `printf 'a\n'` would reach the prompt with a real line feed.
    @Test func wfPlacesTheCommandAsApproved() throws {
        let lines = ShellScript.zsh.split(separator: "\n").filter { $0.contains("\"$__wf_cmd\"") && $0.contains("print -") }
        let placing = lines.filter { $0.contains(/print -[a-z]*[zs][ ]/) }
        #expect(placing.count == 3)
        for line in placing {
            #expect(line.contains(/print -r[a-z]*[ ]/), "\(line.trimmingCharacters(in: .whitespaces))")
        }
        // What the flag changes: print -z reads escapes, print -rz keeps the text.
        let run = try Self.zsh(#"""
            c="printf 'a\n' | grep -c '\\'"
            print -z -- "$c"; read -rz a; print -rz -- "$c"; read -rz b
            [[ $a == "$c" ]] && print escaped-same || print escaped-differs
            [[ $b == "$c" ]] && print raw-same || print raw-differs
            """#)
        #expect(run.out == "escaped-differs\nraw-same\n")
    }

    /// windfall's own subcommands bypass --emit, whose stdout is captured.
    /// `explain` goes through --emit like `wf ?`, so a suggested command runs
    /// in the shell; windfall keeps its text off stdout there.
    @Test func subcommandsBypassEmit() throws {
        let line = try #require(ShellScript.zsh.split(separator: "\n").first { $0.contains("(init|doctor|") })
        for name in ArgumentParser.subcommands.subtracting(["explain"]).union(["suite"]) {
            #expect(line.contains("|\(name)|") || line.contains("(\(name)|") || line.contains("|\(name))"), "\(name) is missing from the wf function's pass-through list")
        }
        #expect(!line.contains("explain"))
    }

    /// Which `wf` lines reach windfall as they are (direct) and which go
    /// through --emit, so an approved command runs in the shell.
    @Test(arguments: [
        ("doctor", true), ("-v doctor", true), ("--help", true), ("init zsh", true), ("suite risk", true),
        ("forget", true), ("shell", true), ("shell --status", true), ("shell status", true), ("shell forget", true),
        ("forget the last commit", false), ("shell scripts in this folder", false),
        ("explain", false), ("explain ls -la", false), ("?", false), ("-- doctor", false), ("list files", false),
    ])
    func wfRoutesSubcommandsAndRequests(_ line: String, direct: Bool) throws {
        let words = line.split(separator: " ").map { "'\($0)'" }.joined(separator: " ")
        let run = try Self.zsh("_windfall_wf_direct \(words) && print direct || print emit")
        #expect(run.out == (direct ? "direct\n" : "emit\n"), "wf \(line)")
    }
}

/// The zsh script's answers to the flow review: what counts as a failure,
/// private lines, the mark token, the key bindings and the user's options.
@Suite struct ShellScriptReviewTests {
    static func zsh(_ body: String, environment: [String: String] = [:]) throws -> (out: String, err: String, status: Int32) {
        try ShellScriptFlowTests.zsh(body, environment: environment)
    }

    /// Exit statuses that are answers or job control get no hint and no fix.
    @Test(arguments: [
        ("1", "grep nomatch a.txt", false), ("1", "cat a.txt | grep nomatch", false), ("1", "diff a b", false),
        ("1", "[[ -e missing ]]", false), ("1", "test -e missing", false), ("1", "LC_ALL=C grep x y", false),
        ("146", "sleep 30", false), ("141", "yes | head -1", false), ("130", "sleep 30", false), ("0", "ls", false),
        ("2", "grep x missing.txt", true), ("1", "grep x y | wc -l", true), ("1", "make", true), ("127", "lsx", true),
        ("137", "big-job", true),
    ])
    func whatCountsAsAFailure(_ status: String, _ line: String, _ failed: Bool) throws {
        let run = try Self.zsh("_windfall_failed \(status) \(ShellScriptReviewTests.quoted(line)) && print failed || print fine")
        #expect(run.out == (failed ? "failed\n" : "fine\n"), "exit \(status) of \(line)")
    }

    static func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    @Test func aPrivateLineIsNotTheLastCommand() throws {
        let run = try Self.zsh("_windfall_preexec ' cat secret.txt'; (exit 1); _windfall_precmd; print -r -- \"last=${WINDFALL_LAST_COMMAND-none}\"")
        #expect(run.out.hasSuffix("last=none\n"))
    }

    @Test func marksCarryTheSessionToken() throws {
        let run = try Self.zsh("_windfall_preexec 'ls'; (exit 3); _windfall_precmd",
                               environment: ["WINDFALL_PTY": "1", "WINDFALL_PTY_TOKEN": "feed01"])
        let encoded = Data("ls".utf8).base64EncodedString()
        #expect(run.out.hasPrefix("\u{1B}]6973;windfall;cmd;\(encoded);wf=feed01\u{07}\u{1B}]133;C;wf=feed01\u{07}"))
        #expect(run.out.contains("\u{1B}]133;D;3;wf=feed01\u{07}"))
        #expect(run.out.hasSuffix("\u{1B}]133;A;wf=feed01\u{07}"))
    }

    @Test func theKeyIsBoundInEveryEditingModeAndStillEndsASearch() throws {
        let run = try Self.zsh("for m in emacs viins vicmd isearch; do bindkey -M $m '^G'; done; print -r -- ${widgets[accept-line]}")
        #expect(run.out == "\"^G\" windfall-widget\n\"^G\" windfall-widget\n\"^G\" windfall-widget\n\"^G\" send-break\nuser:_windfall_accept_line\n")
    }

    /// Sourcing it twice must not wrap accept-line around itself.
    @Test func sourcingTwiceWrapsAcceptLineOnce() throws {
        let run = try Self.zsh("source \(ShellScriptFlowTests.script); print -r -- ${widgets[_windfall_orig_accept_line]}")
        #expect(run.out == "builtin\n")
    }

    @Test func kshArraysKeepsEveryPrecmdHook() throws {
        let body = "setopt ksh_arrays; a() {}; b() {}; c() {}; precmd_functions=(a b c); source \(ShellScriptFlowTests.script); print -r -- ${(j:,:)precmd_functions[@]}"
        let run = try Self.zsh(body)
        #expect(run.out.hasSuffix("_windfall_precmd,a,b,c\n"))
    }

    /// Enter quotes a `wf` request the shell would read something in. A
    /// `--no-history` word anywhere in it stays windfall's flag, outside the
    /// quotes, so whether the flag works does not depend on the request's
    /// words. A request with no shell syntax, flags, subcommands and `explain`
    /// are left as typed.
    @Test(arguments: [
        ("wf show what's here --no-history", "wf --no-history 'show what'\\''s here'"),
        ("wf ? why didn't it work --no-history", "wf --no-history '? why didn'\\''t it work'"),
        ("wf ? --no-history why didn't it work", "wf --no-history '? why didn'\\''t it work'"),
        ("wf --no-history ? why didn't it work", "wf --no-history '? why didn'\\''t it work'"),
        ("wf --no-history find files > 100mb", "wf --no-history 'find files > 100mb'"),
        (" wf find --no-history files > 100mb --no-history", " wf --no-history 'find files > 100mb'"),
        ("wf find files > 100mb", "wf 'find files > 100mb'"),
        ("wf show a --no-history-ish file's size", "wf 'show a --no-history-ish file'\\''s size'"),
        ("wf show the file size --no-history", "wf show the file size --no-history"),
        ("wf --no-history", "wf --no-history"),
        ("wf --no-history -v find files > 100mb", "wf --no-history -v 'find files > 100mb'"),
        ("wf -v find files > 100mb", "wf -v 'find files > 100mb'"),
        ("wf --remote ? why didn't it work", "wf --remote '? why didn'\\''t it work'"),
        ("wf -v doctor > out.txt", "wf -v doctor > out.txt"),
        ("wf --no-history outcomes show > out.txt", "wf --no-history outcomes show > out.txt"),
        ("wf explain --no-history ls | wc -l", "wf explain --no-history ls | wc -l"),
    ])
    func enterQuotesTheRequestAndKeepsNoHistoryAFlag(_ line: String, _ buffer: String) throws {
        let run = try Self.zsh("""
            zle() { print -r -- "$BUFFER" }
            CONTEXT=start BUFFER=\(Self.quoted(line))
            _windfall_accept_line
            """)
        #expect(run.out == buffer + "\n", "\(line)")
    }

    /// A command history expansion would change runs with eval, so what runs is what was approved.
    @Test func historyCharactersKeepTheCommandOutOfThePrompt() throws {
        let run = try Self.zsh("""
            setopt bang_hist
            for c in 'ls -la' 'echo "hi!"' '^old^new' 'echo !!'; do _windfall_reads_as_typed "$c" && print typed || print eval; done
            unsetopt bang_hist; _windfall_reads_as_typed 'echo !!' && print typed
            """)
        #expect(run.out == "typed\neval\neval\neval\ntyped\n")
    }

    @Test func zshTabCompletionCompletesSubcommandsSubwordsAndFlags() throws {
        let run = try Self.zsh("""
            compadd() { shift; print -r -- "${(j:,:)@}" }
            _files() { print -r -- FILES }
            words=(wf "") CURRENT=2 _windfall_complete
            words=(wf outcomes "") CURRENT=3 _windfall_complete
            words=(wf shell "") CURRENT=3 _windfall_complete
            words=(wf suite "") CURRENT=3 _windfall_complete
            words=(wf "-") CURRENT=2 _windfall_complete
            words=(wf compress "") CURRENT=3 _windfall_complete
            """)
        let lines = run.out.split(separator: "\n").map(String.init)
        #expect(lines.contains { $0.contains("explain,shell,outcomes,doctor") })
        #expect(lines.contains("FILES"))
        #expect(lines.contains("on,off,status,show,summary,export,forget,help"))
        #expect(lines.contains("status,check,forget,login,help"))
        #expect(lines.contains("all,risk,retrieval,lint,contamination,tldr,sandbox,help"))
        #expect(lines.contains { $0.contains("--remote,--cloud,--no-history") })
    }
}
