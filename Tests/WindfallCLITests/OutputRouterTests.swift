import Testing
@testable import WindfallCLI

/// The router decides without a model whether a request is about the last
/// output. Each row is a request and where it must go.
@Suite struct OutputRouterTests {
    enum Expected { case command, strong, weak }

    static let table: [(String, Expected)] = [
        // The ? prefix always means the output.
        ("?", .strong), ("? why did it fail", .strong), ("?why", .strong), ("?? what now", .strong),
        // Questions that point at the output.
        ("which of these is biggest?", .strong), ("which of these is the newest", .strong),
        ("why did it fail", .strong), ("why didn't that work", .strong), ("why was it killed", .strong),
        ("what does this error mean", .strong), ("what does EACCES mean", .strong),
        ("what happened", .strong), ("what went wrong", .strong), ("what is this", .strong),
        ("what's that", .strong), ("is that normal?", .strong), ("how do I fix this", .strong),
        ("how do I undo that", .strong), ("explain the output", .strong), ("explain this", .strong),
        ("summarize it", .strong), ("tl;dr", .strong), ("what does the above mean", .strong),
        ("what's the biggest one", .strong), ("which one is the oldest", .strong),
        ("how many of them are directories", .strong), ("explain the error above", .strong),
        ("translate this to english", .strong), ("is it running?", .strong),
        // Actions on the output: used only when there is output to read.
        ("kill it", .weak), ("delete them", .weak), ("undo that", .weak), ("fix it", .weak),
        ("fix this", .weak), ("open the first one", .weak), ("sort them by size", .weak),
        ("make it executable", .weak), ("copy these to /tmp", .weak), ("rerun that with sudo", .weak),
        // New commands, even with "this", "that" or "?".
        ("find files over 100mb in my home folder", .command), ("list big files", .command),
        ("what's using port 3000?", .command), ("which process is listening on port 3000", .command),
        ("compress this folder", .command), ("count lines in this file", .command),
        ("show files changed this week", .command), ("find files that are larger than 1gb", .command),
        ("list branches that are merged", .command), ("delete the files that match *.tmp", .command),
        ("why is my disk full", .command), ("is it possible to undo a commit", .command),
        ("show me everything above 100mb", .command), ("undo my last commit but keep the changes", .command),
        ("git status", .command), ("how do I list hidden files", .command), ("tail the log", .command),
        ("what is my ip address", .command), ("push this branch", .command), ("zip this directory", .command),
    ]

    @Test(arguments: table)
    func routes(_ request: String, _ expected: Expected) {
        let route = OutputRouter.route(request)
        switch (route, expected) {
        case (.command, .command), (.output(_, .strong), .strong), (.output(_, .weak), .weak):
            break
        default:
            Issue.record("\"\(request)\" routed to \(route), expected \(expected)")
        }
    }

    @Test func questionMarkPrefixKeepsTheQuestion() {
        #expect(OutputRouter.route("? why did it fail") == .output(question: "why did it fail", strength: .strong))
        #expect(OutputRouter.route("?") == .output(question: nil, strength: .strong))
    }

    @Test func plainExplainRequestsAskWhatHappened() {
        #expect(UnderstandingRoute.classify(["why did it fail"]) == .answer(question: nil, strength: .strong))
        #expect(UnderstandingRoute.classify(["which", "of", "these", "is", "biggest?"]) == .answer(question: "which of these is biggest?", strength: .strong))
    }
}

@Suite struct UnderstandingRouteTests {
    static func classify(_ words: String...) -> UnderstandingRoute.Request { UnderstandingRoute.classify(words) }

    @Test func subcommands() {
        #expect(Self.classify("shell") == .shell(.start(login: false)))
        #expect(Self.classify("shell", "--check") == .shell(.check))
        #expect(Self.classify("shell", "check") == .shell(.check))
        #expect(Self.classify("shell", "status") == .shell(.status))
        #expect(Self.classify("shell --forget") == .shell(.forget))
        #expect(Self.classify("shell", "forget") == .shell(.forget))
        #expect(Self.classify("shell", "login") == .shell(.start(login: true)))
        #expect(Self.classify("shell", "help") == .shell(.help))
        #expect(Self.classify("shell", "--bogus") == .notOurs)
        #expect(Self.classify("shell", "scripts", "here") == .notOurs)
        #expect(Self.classify("forget") == .forget)
        #expect(Self.classify("forget", "everything") == .notOurs)
    }

    @Test func explainWithNothingOrAPronounIsTheLastOutput() {
        #expect(Self.classify("explain") == .answer(question: nil, strength: .strong))
        #expect(Self.classify("explain", "this") == .answer(question: nil, strength: .strong))
        #expect(Self.classify("explain", "the", "output") == .answer(question: nil, strength: .strong))
        #expect(Self.classify("explain", "git", "rebase", "-i") == .explain("git rebase -i"))
    }

    @Test func requestsForCommandsAreLeftToTheMainParser() {
        #expect(Self.classify("list big files") == .notOurs)
        #expect(Self.classify("doctor") == .notOurs)
    }

    @Test func flagsAndModes() throws {
        let (flags, words) = try #require(UnderstandingRoute.split(["--emit", "--", "?", "why"]))
        #expect(flags.emit)
        #expect(words == ["?", "why"])
        let (brief, explain) = try #require(UnderstandingRoute.split(["explain", "--brief"]))
        #expect(brief.options.brief)
        #expect(explain == ["explain"])
        let (_, shell) = try #require(UnderstandingRoute.split(["shell", "--check"]))
        #expect(shell == ["shell", "--check"])
        // After explain and its first word, flags belong to the command: no quotes needed.
        let (verbose, command) = try #require(UnderstandingRoute.split(["-v", "explain", "git", "rebase", "-i", "HEAD~3"]))
        #expect(verbose.options.verbose)
        #expect(command == ["explain", "git", "rebase", "-i", "HEAD~3"])
        #expect(UnderstandingRoute.classify(command) == .explain("git rebase -i HEAD~3"))
        // Flags this route does not know go to the main parser.
        #expect(UnderstandingRoute.split(["--widget", "--", "?"])?.0.widget == true)
        #expect(UnderstandingRoute.split(["--widget", "--fix"]) == nil)
        #expect(UnderstandingRoute.split(["--help"]) == nil)
        #expect(UnderstandingRoute.split(["-v"]) == nil)
    }
}
