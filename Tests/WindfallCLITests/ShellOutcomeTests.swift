import Foundation
import Testing
@testable import WindfallCLI

/// The zsh side of the outcome log: precmd reads the marker once per prompt,
/// and reports a command windfall left in the prompt to `windfall outcomes
/// record` in the background, unless the line that ran is private or windfall's own.
@Suite struct ShellOutcomeTests {
    /// A stand-in windfall that writes its arguments, and the stdin of a
    /// `--changed` report, to $HOME/calls.
    static let setup = """
        print -r -- '#!/bin/sh' > $HOME/fakebin
        print -r -- 'case " $* " in *" --changed "*) printf "%s|stdin:%s\\n" "$*" "$(cat)" >> "$HOME/calls" ;; *) printf "%s\\n" "$*" >> "$HOME/calls" ;; esac' >> $HOME/fakebin
        chmod +x $HOME/fakebin
        WINDFALL_BIN=$HOME/fakebin
        mkdir -p $WINDFALL_HOME
        calls() { local i; for i in {1..50}; do [[ -s $HOME/calls ]] && break; sleep 0.1; done; sleep 0.2; cat $HOME/calls 2>/dev/null; }

        """

    static let id = "0123456789abcdef"

    @Test func precmdReadsTheMarker() throws {
        let run = try ShellScriptFlowTests.zsh(Self.setup + """
            _windfall_precmd; print -r -- "off=$_windfall_outcomes_on"
            : > $WINDFALL_HOME/outcomes-on
            _windfall_precmd; print -r -- "on=$_windfall_outcomes_on"
            rm $WINDFALL_HOME/outcomes-on
            _windfall_precmd; print -r -- "off=$_windfall_outcomes_on"
            """)
        #expect(run.out == "off=0\non=1\noff=0\n")
    }

    @Test func aTildeHomeIsExpanded() throws {
        let run = try ShellScriptFlowTests.zsh(Self.setup + """
            mkdir -p $HOME/wfh && : > $HOME/wfh/outcomes-on
            WINDFALL_HOME='~/wfh'
            _windfall_precmd; print -r -- "on=$_windfall_outcomes_on"
            """)
        #expect(run.out == "on=1\n")
    }

    /// wf placed the command: the wf line's own prompt waits, the next line is reported with its status.
    @Test func aCommandLeftInThePromptIsReportedOnce() throws {
        let run = try ShellScriptFlowTests.zsh(Self.setup + """
            : > $WINDFALL_HOME/outcomes-on
            _windfall_precmd
            _windfall_preexec 'wf list files'
            _windfall_outcome_wait \(Self.id) 'ls -la' placed
            _windfall_precmd
            _windfall_preexec 'ls -la'; (exit 3); _windfall_precmd
            _windfall_preexec 'ls'; _windfall_precmd
            calls
            """)
        #expect(run.out == "outcomes record --id \(Self.id) --exit 3\n")
    }

    /// An edit in wf's editor that replaces the command word: wf places the
    /// edited command, and that line, or an edit of it in the prompt, runs and
    /// is reported as a changed line, not as a cancel.
    @Test(arguments: [("print OUT_E2", "print OUT_E2"), ("print OUT_E2 more", "print OUT_E2 more")])
    func theCommandWfPlacedAfterAnEditRuns(line: String, sent: String) throws {
        let run = try ShellScriptFlowTests.zsh(Self.setup + """
            : > $WINDFALL_HOME/outcomes-on
            _windfall_precmd
            _windfall_preexec 'wf print the marker'
            _windfall_outcome_wait \(Self.id) 'echo OUT_E' placed 'print OUT_E2'
            _windfall_precmd
            _windfall_preexec '\(line)'; _windfall_precmd
            calls
            """)
        #expect(run.out == "outcomes record --id \(Self.id) --exit 0 --changed|stdin:\(sent)\n")
    }

    @Test func aChangedLineGoesOnStdin() throws {
        let run = try ShellScriptFlowTests.zsh(Self.setup + """
            : > $WINDFALL_HOME/outcomes-on
            _windfall_precmd
            _windfall_outcome_wait \(Self.id) 'ls -la' waiting
            _windfall_preexec 'ls -la | head'; _windfall_precmd
            calls
            """)
        #expect(run.out == "outcomes record --id \(Self.id) --exit 0 --changed|stdin:ls -la | head\n")
    }

    /// A private line, and a log that is off: no report.
    @Test(arguments: [
        "_windfall_preexec ' ls -la'; _windfall_precmd",
        "rm $WINDFALL_HOME/outcomes-on; _windfall_preexec 'ls -la'; _windfall_precmd",
        "rm $WINDFALL_HOME/outcomes-on; _windfall_precmd",
    ])
    func noReport(lines: String) throws {
        let run = try ShellScriptFlowTests.zsh(Self.setup + """
            : > $WINDFALL_HOME/outcomes-on
            _windfall_precmd
            _windfall_outcome_wait \(Self.id) 'ls -la' waiting
            \(lines)
            sleep 0.5; cat $HOME/calls 2>/dev/null; print -r -- "state=[$_windfall_outcome_state]"
            """)
        #expect(run.out == "state=[]\n")
    }

    /// A command left in the prompt that does not run is a cancel, and the
    /// line run instead is not sent: nothing ran (Ctrl-C, an empty line), a
    /// line that calls windfall, a buffer that was emptied or came from
    /// history (zle sets _windfall_outcome_replaced), a line with another command word.
    @Test(arguments: [
        "_windfall_precmd",
        "_windfall_preexec 'wf something else'; _windfall_precmd",
        "_windfall_outcome_replaced=1; _windfall_preexec 'ls -la /tmp'; _windfall_precmd",
        "_windfall_preexec 'echo notes-for-the-dentist'; _windfall_precmd",
    ])
    func aCommandThatDoesNotRunIsACancel(lines: String) throws {
        let run = try ShellScriptFlowTests.zsh(Self.setup + """
            : > $WINDFALL_HOME/outcomes-on
            _windfall_precmd
            _windfall_outcome_wait \(Self.id) 'ls -la' waiting
            \(lines)
            calls; print -r -- "state=[$_windfall_outcome_state]"
            """)
        #expect(run.out == "outcomes record --id \(Self.id) --cancelled\nstate=[]\n")
    }

    /// A line with a `--no-history` word stays out of the log as a private
    /// line does: an edit of the proposal that pipes into or calls windfall
    /// with the flag is not sent, and a `wf --no-history` line in its place
    /// does not cancel it, so the log does not show when that request was made.
    @Test(arguments: [
        "ls -la | wf --no-history summarize the secret",
        "ls -la && wf --no-history show the secret",
        "ls -la | windfall --no-history summarize the secret",
        "ls -la \"$(wf --no-history pick a folder)\"",
        "wf --no-history run the second request",
        "windfall --no-history run the second request",
        "wf --no-history 'show what'\\''s here'",
    ])
    func aNoHistoryLineIsNotReported(line: String) throws {
        let run = try ShellScriptFlowTests.zsh(Self.setup + """
            : > $WINDFALL_HOME/outcomes-on
            _windfall_precmd
            _windfall_outcome_wait \(Self.id) 'ls -la' waiting
            _windfall_preexec \(ShellScriptReviewTests.quoted(line)); _windfall_precmd
            sleep 0.5; cat $HOME/calls 2>/dev/null; print -r -- "state=[$_windfall_outcome_state]"
            """)
        #expect(run.out == "state=[]\n")
    }

    /// Only a word that is the flag counts: a line that names something like
    /// it is an edit as before.
    @Test func aLineThatOnlyLooksLikeTheFlagIsReported() throws {
        let run = try ShellScriptFlowTests.zsh(Self.setup + """
            : > $WINDFALL_HOME/outcomes-on
            _windfall_precmd
            _windfall_outcome_wait \(Self.id) 'ls -la' waiting
            _windfall_preexec 'ls -la ./--no-history-notes'; _windfall_precmd
            calls
            """)
        #expect(run.out == "outcomes record --id \(Self.id) --exit 0 --changed|stdin:ls -la ./--no-history-notes\n")
    }

    /// Ctrl-G cancels a command left in the prompt before windfall starts,
    /// except on a private line, which leaves it as the private line run in
    /// its place does.
    @Test(arguments: [(" list the secret files", false), ("list the files", true)])
    func ctrlGCancelsTheWaitingCommandUnlessPrivate(buffer: String, cancels: Bool) throws {
        let run = try ShellScriptFlowTests.zsh(Self.setup + """
            : > $WINDFALL_HOME/outcomes-on
            _windfall_precmd
            _windfall_outcome_wait \(Self.id) 'ls -la' waiting
            zle() { : }
            CONTEXT=start BUFFER=\(ShellScriptReviewTests.quoted(buffer))
            windfall-widget
            calls; print -r -- "state=[$_windfall_outcome_state]"
            """)
        let cancel = cancels ? "outcomes record --id \(Self.id) --cancelled\n" : ""
        #expect(run.out == cancel + "--widget -- \(buffer)\nstate=[]\n")
    }

    /// The line that ran is the buffer zle accepted, not preexec's text,
    /// which hist_reduce_blanks squeezes.
    @Test func theLineThatRanComesFromTheBuffer() throws {
        let run = try ShellScriptFlowTests.zsh(Self.setup + """
            : > $WINDFALL_HOME/outcomes-on
            _windfall_precmd
            _windfall_outcome_wait \(Self.id) 'echo  a' waiting
            _windfall_zle_line='echo  a'
            _windfall_preexec 'echo a'; _windfall_precmd
            calls
            """)
        #expect(run.out == "outcomes record --id \(Self.id) --exit 0\n")
    }

    @Test func anIdIsSixteenHexDigits() throws {
        let run = try ShellScriptFlowTests.zsh(Self.setup + """
            _windfall_outcome_new_id; a=$REPLY; _windfall_outcome_new_id
            print -r -- $a $REPLY
            _windfall_outcome_wait 'not-an-id' 'ls' waiting; print -r -- "state=[$_windfall_outcome_state]"
            """)
        let ids = run.out.split(separator: "\n")[0].split(separator: " ").map(String.init)
        #expect(ids.count == 2 && ids[0] != ids[1])
        #expect(ids.allSatisfy { OutcomeLogTestsSupport.isID($0) })
        #expect(run.out.hasSuffix("state=[]\n"))
    }

    /// zsh does not reseed $RANDOM in a subshell, and $$ there is the parent's.
    @Test func idsDifferInSubshells() throws {
        let run = try ShellScriptFlowTests.zsh(Self.setup + """
            ( _windfall_outcome_new_id; print -r -- $REPLY )
            ( _windfall_outcome_new_id; print -r -- $REPLY )
            """)
        let ids = run.out.split(separator: "\n").map(String.init)
        #expect(ids.count == 2 && ids[0] != ids[1])
        #expect(ids.allSatisfy { OutcomeLogTestsSupport.isID($0) })
    }

    /// A private line exports the private mark for a `windfall "request"` it
    /// starts, whether or not the last prompt saw the log on: it may have been
    /// turned on since. The next prompt takes the mark away.
    @Test func aPrivateLineIsMarkedForWindfall() throws {
        let run = try ShellScriptFlowTests.zsh(Self.setup + """
            _windfall_preexec ' windfall list files'; print -r -- "off=[${WINDFALL_OUTCOME_ID-}]"; _windfall_precmd
            : > $WINDFALL_HOME/outcomes-on; _windfall_precmd
            _windfall_preexec ' windfall list files'; print -r -- "on=[${WINDFALL_OUTCOME_ID-}]"
            _windfall_precmd; print -r -- "after=[${WINDFALL_OUTCOME_ID-unset}]"
            _windfall_preexec 'windfall list files'; print -r -- "public=[${WINDFALL_OUTCOME_ID-unset}]"
            """)
        #expect(run.out == "off=[private]\non=[private]\nafter=[unset]\npublic=[unset]\n")
    }

    /// hist_reduce_blanks takes the leading space out of preexec's $1. The
    /// line zle accepted still makes it private: the private mark for
    /// windfall, a capture mark that keeps the space, and no last command.
    @Test func aPrivateLineIsReadFromTheBuffer() throws {
        let run = try ShellScriptFlowTests.zsh(Self.setup + """
            WINDFALL_PTY=1
            _windfall_zle_line=' echo  secret'
            _windfall_preexec 'echo secret' > $HOME/mark
            print -r -- "private=$_windfall_line_private id=${WINDFALL_OUTCOME_ID-}"
            m=$(<$HOME/mark); m=${m#*cmd;}; print -r -- "[$(print -rn -- ${m%%$'\\a'*} | base64 -D)]"
            _windfall_precmd > /dev/null; print -r -- "last=[${WINDFALL_LAST_COMMAND-}]"
            """)
        #expect(run.out == "private=1 id=private\n[ echo secret]\nlast=[]\n")
    }

    @Test func outcomesGoesToWindfallAsTyped() throws {
        let run = try ShellScriptFlowTests.zsh("""
            for words in 'outcomes' 'outcomes on' 'outcomes show --last 3' 'outcomes summary' '-v outcomes off' \\
                         'outcomes export --out drafts.jsonl' \\
                         'outcomes of the last test run' 'outcomes'\\ 'please'; do
              if _windfall_wf_direct ${(z)words}; then print -r -- "direct: $words"; else print -r -- "request: $words"; fi
            done
            """)
        #expect(run.out == """
            direct: outcomes
            direct: outcomes on
            direct: outcomes show --last 3
            direct: outcomes summary
            direct: -v outcomes off
            direct: outcomes export --out drafts.jsonl
            request: outcomes of the last test run
            request: outcomes please

            """)
    }
}

enum OutcomeLogTestsSupport {
    static func isID(_ text: String) -> Bool {
        text.count == 16 && text.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }
}
