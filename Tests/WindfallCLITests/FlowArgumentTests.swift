import Testing
@testable import WindfallCLI

/// `--emit`, `--edited`, `--fix`, `--learn`, `--brief` and `prewarm`.
@Suite struct FlowArgumentTests {
    func parse(_ args: [String]) throws -> ParsedArguments { try ArgumentParser.parse(args) }

    @Test func emitTakesTheWordsAsTheRequest() throws {
        #expect(try parse(["--emit", "--", "find", "big", "files"]).command == .flow(.emit(request: "find big files")))
        #expect(try parse(["--emit", "list", "files"]).command == .flow(.emit(request: "list files")))
        // Like the widget, emit never reads a subcommand: the shell function sends those directly.
        #expect(try parse(["--emit", "explain", "this"]).command == .flow(.emit(request: "explain this")))
        #expect(try parse(["--emit", "-v", "--", "x"]).options.verbose)
    }

    @Test func emitNeedsARequestAndExcludesTheWidget() {
        #expect(throws: ArgumentError("type a request first")) { try ArgumentParser.parse(["--emit", "--"]) }
        #expect(throws: ArgumentError("type a request first")) { try ArgumentParser.parse(["--emit"]) }
        #expect(throws: ArgumentError("use --emit or --widget, not both")) {
            try ArgumentParser.parse(["--emit", "--widget", "--", "x"])
        }
    }

    @Test func editedTakesTheCommandAfterDashes() throws {
        #expect(try parse(["--emit", "--edited", "--", "ls -la"]).command == .flow(.edited(command: "ls -la", unchanged: false)))
        #expect(try parse(["--emit", "--edited", "--unchanged", "--", "ls"]).command == .flow(.edited(command: "ls", unchanged: true)))
        #expect(throws: ArgumentError("--edited goes with --emit")) { try ArgumentParser.parse(["--edited", "--", "ls"]) }
        #expect(throws: ArgumentError("--unchanged goes with --edited")) { try ArgumentParser.parse(["--emit", "--unchanged", "--", "ls"]) }
        #expect(throws: ArgumentError("--edited needs the command after --")) { try ArgumentParser.parse(["--emit", "--edited", "--"]) }
    }

    @Test func fixTakesNoRequest() throws {
        #expect(try parse(["--widget", "--fix"]).command == .flow(.fix(widget: true)))
        #expect(try parse(["--emit", "--fix"]).command == .flow(.fix(widget: false)))
        #expect(throws: ArgumentError("--fix takes no request: it fixes your last command")) {
            try ArgumentParser.parse(["--widget", "--fix", "--", "something"])
        }
        #expect(throws: ArgumentError("--fix goes with --widget or --emit")) { try ArgumentParser.parse(["--fix"]) }
    }

    @Test func learnTakesTheCommandAndTheRequest() throws {
        let parsed = try parse(["--learn", "du -sh *", "--no-history", "--", "how big", "is this"])
        #expect(parsed.command == .flow(.learn(request: "how big is this", command: "du -sh *")))
        #expect(parsed.options.noHistory)
        #expect(throws: ArgumentError("--learn needs the request after --")) { try ArgumentParser.parse(["--learn", "ls"]) }
        #expect(throws: ArgumentError("--learn needs a value")) { try ArgumentParser.parse(["--learn"]) }
        #expect(throws: ArgumentError("--learn does not combine with --emit, --widget or --fix")) {
            try ArgumentParser.parse(["--emit", "--learn", "ls", "--", "list"])
        }
    }

    @Test func prewarmIsASubcommand() throws {
        #expect(try parse(["prewarm"]).command == .flow(.prewarm))
        #expect(throws: ArgumentError("prewarm takes no arguments")) { try ArgumentParser.parse(["prewarm", "now"]) }
        // Behind -- it is a request, like every subcommand word.
        #expect(try parse(["--", "prewarm"]).command == .propose(request: "prewarm", widget: false))
    }

    @Test func briefIsAnOptionForExplain() throws {
        let parsed = try parse(["explain", "--brief"])
        #expect(parsed.command == .explain(text: nil))
        #expect(parsed.options.brief)
    }

    @Test func oldModesAreUnchanged() throws {
        #expect(try parse(["--widget", "--", "list files"]).command == .propose(request: "list files", widget: true))
        #expect(try parse(["list", "files"]).command == .propose(request: "list files", widget: false))
    }

    @Test func onlyEmitFixAndPrewarmReachTheModel() {
        #expect(CLICommand.flow(.emit(request: "x")).callsModel)
        #expect(CLICommand.flow(.fix(widget: true)).callsModel)
        #expect(CLICommand.flow(.prewarm).callsModel)
        #expect(!CLICommand.flow(.edited(command: "ls", unchanged: false)).callsModel)
        #expect(!CLICommand.flow(.learn(request: "r", command: "ls")).callsModel)
    }
}
