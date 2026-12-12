import Foundation
import Testing
import WindfallKit
import WindfallRisk
@testable import WindfallApp
@testable import WindfallCLI

/// Regression tests for the flow review: each test names the finding it pins.
@Suite struct FlowReviewTests {
    // MARK: A pronoun with something before it to stand for is no reference to the output

    @Test(arguments: [
        "find the log files and sort them by size", "download the zip and unzip it", "commit my changes and push it",
        "make a folder called build and cd into it", "kill the server on port 3000 and restart it",
        "find large files and delete them", "create a branch and push it",
    ])
    func aPronounWithAReferentAsksForACommand(_ request: String) {
        #expect(OutputRouter.route(request) == .command, "\(request)")
    }

    @Test(arguments: ["push it", "now sort them by size", "please kill it", "can you open the first one", "rename it to notes-old.txt"])
    func aPronounAloneStillPointsAtTheOutput(_ request: String) {
        guard case .output = OutputRouter.route(request) else {
            Issue.record("\"\(request)\" should point at the output")
            return
        }
    }

    // MARK: wf explain about the output

    @Test func explainWithWordsAboutTheOutputAnswersFromIt() {
        #expect(UnderstandingRoute.classify(["explain", "this", "error"]) == .answer(question: "explain this error", strength: .strong))
        #expect(UnderstandingRoute.classify(["explain", "why", "it", "failed"]) == .answer(question: "explain why it failed", strength: .strong))
        #expect(UnderstandingRoute.classify(["explain", "the", "output", "above"]) == .answer(question: "explain the output above", strength: .strong))
        #expect(UnderstandingRoute.classify(["explain", "what", "happened"]) == .answer(question: "explain what happened", strength: .strong))
        // Commands stay commands, even when a word in them is a pronoun.
        #expect(UnderstandingRoute.classify(["explain", "ls", "-la"]) == .explain("ls -la"))
        #expect(UnderstandingRoute.classify(["explain", "git", "rebase", "-i"]) == .explain("git rebase -i"))
        #expect(!UnderstandingRoute.explainsOutput(["cat", "it"], namesCommand: { $0 == "cat" }))
        #expect(UnderstandingRoute.explainsOutput(["what", "this", "does"], namesCommand: { _ in true }))
    }

    // MARK: Quoting is a fix

    @Test func aFixThatOnlyAddsQuotesIsAFix() {
        #expect(!FixRequest.isSame("cat 'my notes.txt'", as: "cat my notes.txt"))
        #expect(!FixRequest.isSame("cd \"My Projects\"", as: "cd My Projects"))
        #expect(FixRequest.isSame("grep 'TODO' scr", as: "grep TODO scr"))
        #expect(FixRequest.isSame("cat 'open", as: "cat  'open"))
        #expect(CommandDiff.summary(from: "cat my notes.txt", to: "cat 'my notes.txt'") == "added quotes")
        #expect(CommandDiff.summary(from: "cat 'a b'", to: "cat a b") == "removed quotes")
    }

    @Test func stoppedAndInterruptedCommandsAreNoFailure() {
        #expect(FixRequest.notAFailure(146) != nil)
        #expect(FixRequest.notAFailure(130) != nil)
        #expect(FixRequest.notAFailure(141) != nil)
        #expect(FixRequest.notAFailure(1) == nil)
        #expect(FixRequest.notAFailure(127) == nil)
        #expect(FixRequest.notAFailure(137) == nil)
    }

    // MARK: The rerun question

    @Test func rerunKeysTellYesNoAndCancelApart() {
        #expect(Rerun.answer(forKey: UInt8(ascii: "y")) == .yes)
        #expect(Rerun.answer(forKey: UInt8(ascii: "Y")) == .yes)
        #expect(Rerun.answer(forKey: UInt8(ascii: "n")) == .no)
        #expect(Rerun.answer(forKey: 13) == .no)
        #expect(Rerun.answer(forKey: nil) == .no)
        for key: UInt8 in [3, 4, 27, UInt8(ascii: "q")] { #expect(Rerun.answer(forKey: key) == .cancel, "key \(key)") }
    }

    @Test(arguments: [
        "tail -f app.log", "tail -F app.log", "tail -fn 20 app.log", "tail --follow app.log", "docker logs -f web",
        "docker logs --follow web", "iostat 1", "vm_stat 2", "netstat -w 1", "lsof -r 2 -i",
    ])
    func commandsThatKeepRunningAreNotRerun(_ command: String) {
        #expect(!RerunAllowlist.allows(command, classifier: RiskClassifier()), "\(command)")
    }

    @Test func readersThatEndAreStillRerun() {
        for command in ["tail -n 20 app.log", "docker logs web", "iostat", "vm_stat", "netstat -an"] {
            #expect(RerunAllowlist.allows(command, classifier: RiskClassifier()), "\(command)")
        }
    }

    @Test func aTimedOutRerunSaysSo() {
        let rerun = LastOutput.Source.rerun(command: "du -sh /", output: "1G\t/a", status: nil, cut: false, timedOut: true)
        let question = AnswerCommand.makeQuestion(source: rerun, last: LastCommand(environment: [:]), subject: nil, question: nil, brief: false)
        let header = AnswerCommand.header(try! #require(question), source: rerun)
        #expect(header.hasSuffix("reran it, stopped after \(Int(Rerun.timeLimit)) s"))
    }

    @Test func aRerunEndsOnItsTimeLimit() throws {
        let root = FileManager.default.temporaryDirectory.path
        let started = Date()
        let result = try #require(Rerun.run("printf 'started\\n'; sleep 30", cwd: root, timeLimit: 0.5))
        #expect(Date().timeIntervalSince(started) < 5)
        #expect(result.timedOut && !result.cut && result.status == nil)
        #expect(result.output.contains("started"))
    }

    // MARK: The tip, the short help

    @Test func theShellTipShowsOnceADay() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "wf-tip-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let env = ["WINDFALL_HOME": home.path]
        #expect(ShellTip.due(environment: env))
        ShellTip.shown(environment: env)
        #expect(!ShellTip.due(environment: env))
        #expect(ShellTip.due(environment: env, now: Date().addingTimeInterval(ShellTip.interval + 1)))
        #expect(ShellTip.text.count < 80)
    }

    @Test func aBareWfPrintsAShortHelp() {
        let lines = Usage.short.split(separator: "\n", omittingEmptySubsequences: false)
        #expect(lines.count < 14)
        #expect(lines.allSatisfy { $0.count < 80 })
        #expect(Usage.short.contains("windfall --help for everything"))
        #expect(Usage.text.contains("windfall '?' [question]"))
    }

    // MARK: Personal history

    @Test func questionsAreNotSavedAsRequests() {
        #expect(!LearnCommand.isRequest("? why did it fail"))
        #expect(!LearnCommand.isRequest("why did it fail"))
        #expect(!LearnCommand.isRequest("kill it"))
        #expect(!LearnCommand.isRequest("explain this error"))
        #expect(LearnCommand.isRequest("find files over 100mb"))
        #expect(LearnCommand.isRequest("find the log files and sort them by size"))
    }

    // MARK: Edited commands

    @Test func theProposedCommandGoesWithEdited() throws {
        let parsed = try ArgumentParser.parse(["--emit", "--edited", "--proposed", "mv a b", "--", "mv a c"])
        #expect(parsed.command == .flow(.edited(command: "mv a c", unchanged: false, proposed: "mv a b")))
        #expect(throws: ArgumentError.self) { try ArgumentParser.parse(["--emit", "--proposed", "mv a b", "--", "x"]) }
        #expect(throws: ArgumentError.self) { try ArgumentParser.parse(["--emit", "--edited", "--unchanged", "--proposed", "a", "--", "a"]) }
    }

    // MARK: Glyphs

    @Test func glyphsFollowTheLocale() {
        #expect(Glyphs.unicode(environment: [:]))
        #expect(Glyphs.unicode(environment: ["LANG": "en_US.UTF-8"]))
        #expect(Glyphs.unicode(environment: ["LC_CTYPE": "en_GB.utf8", "LANG": "C"]))
        #expect(!Glyphs.unicode(environment: ["LANG": "C"]))
        #expect(!Glyphs.unicode(environment: ["LC_ALL": "C", "LANG": "en_US.UTF-8"]))
        #expect(!Glyphs.unicode(environment: ["LANG": "en_US.ISO8859-1"]))
        #expect(TerminalSize.fit("abcdefgh", width: 6, ellipsis: "...") == "abc...")
    }

    // MARK: The prewarm lock

    @Test func thePrewarmLockIsNeverWrittenThroughASymlink() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "wf-lock-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let victim = root.appending(path: "victim.txt")
        try "IMPORTANT".write(to: victim, atomically: true, encoding: .utf8)
        let lock = root.appending(path: "prewarm.lock").path
        try FileManager.default.createSymbolicLink(atPath: lock, withDestinationPath: victim.path)
        guard case .busy = PrewarmLock.acquire(path: lock, freshSeconds: 0) else {
            Issue.record("a symlinked lock was taken")
            return
        }
        #expect(try String(contentsOf: victim, encoding: .utf8) == "IMPORTANT")
        try FileManager.default.removeItem(atPath: lock)
        guard case .acquired(let held) = PrewarmLock.acquire(path: lock, freshSeconds: 0) else {
            Issue.record("a plain lock file was not taken")
            return
        }
        held.release()
        #expect(PrewarmLock.defaultPath.hasSuffix(".windfall/prewarm.lock") || PrewarmLock.defaultPath.hasSuffix("/prewarm.lock"))
    }
}
