import Testing
@testable import WindfallCLI

@Suite struct ArgumentParserTests {
    func parse(_ args: [String]) throws -> ParsedArguments { try ArgumentParser.parse(args) }

    @Test func requestWordsAreJoined() throws {
        let parsed = try parse(["find", "big", "files"])
        #expect(parsed.command == .propose(request: "find big files", widget: false))
    }

    @Test func widgetTakesTextAfterDashes() throws {
        let parsed = try parse(["--widget", "--", "explain --help output"])
        #expect(parsed.command == .propose(request: "explain --help output", widget: true))
    }

    @Test func widgetWithoutRequestIsAnError() {
        #expect(throws: ArgumentError.self) { try ArgumentParser.parse(["--widget", "--"]) }
    }

    @Test func subcommandWordBehindDashesIsARequest() throws {
        let parsed = try parse(["--", "explain", "this"])
        #expect(parsed.command == .propose(request: "explain this", widget: false))
    }

    @Test func explainWithAndWithoutText() throws {
        #expect(try parse(["explain", "git", "reset", "--", "--soft"]).command == .explain(text: "git reset --soft"))
        #expect(try parse(["explain"]).command == .explain(text: nil))
    }

    @Test func initZshOnly() throws {
        #expect(try parse(["init", "zsh"]).command == .initShell("zsh"))
        #expect(throws: ArgumentError.self) { try ArgumentParser.parse(["init", "bash"]) }
        #expect(throws: ArgumentError.self) { try ArgumentParser.parse(["init"]) }
    }

    @Test func evalOptions() throws {
        let parsed = try parse(["eval", "--limit", "5", "--category", "git", "--json", "--file", "x.jsonl", "--remote"])
        #expect(parsed.command == .eval(EvalOptions(file: "x.jsonl", limit: 5, category: "git", json: true)))
        #expect(parsed.options.forceRemote)
        #expect(throws: ArgumentError.self) { try ArgumentParser.parse(["eval", "--limit", "zero"]) }
        #expect(throws: ArgumentError.self) { try ArgumentParser.parse(["eval", "--limit"]) }
    }

    @Test func newEvalFlags() throws {
        let parsed = try parse(["eval", "--split", "test", "--slice", "novel", "--config", "c.json", "--trace", "t.jsonl",
                                "--max-p90", "3", "--perturb", "3", "--label", "k0"])
        guard case .eval(let o) = parsed.command else { Issue.record("not eval"); return }
        #expect(o.split == "test" && o.slice == "novel" && o.config == "c.json" && o.trace == "t.jsonl")
        #expect(o.maxP90 == 3 && o.perturb == 3 && o.label == "k0" && o.cache == nil)
        #expect(o.file == nil)
        guard case .eval(let cached) = try parse(["eval", "--cache", "dir"]).command else { Issue.record("not eval"); return }
        #expect(cached.cache == "dir")

        guard case .eval(let bare) = try parse(["eval", "--cache", "--limit", "2"]).command else { Issue.record("not eval"); return }
        #expect(bare.cache == "" && bare.limit == 2)
        guard case .eval(let last) = try parse(["eval", "--cache"]).command else { Issue.record("not eval"); return }
        #expect(last.cache == "")
        guard case .eval(let before) = try parse(["--cache", "eval"]).command else { Issue.record("not eval"); return }
        #expect(before.cache == "")
        guard case .eval(let compare) = try parse(["eval", "--compare", "a.json", "b.json", "--json"]).command else { Issue.record("not eval"); return }
        #expect(compare.compare == ["a.json", "b.json"] && compare.json && !compare.allowSubset)
        guard case .eval(let subset) = try parse(["eval", "--compare", "a.json", "b.json", "--allow-subset"]).command else { Issue.record("not eval"); return }
        #expect(subset.allowSubset)

        #expect(throws: ArgumentError.self) { try ArgumentParser.parse(["eval", "--split", "train"]) }
        #expect(throws: ArgumentError.self) { try ArgumentParser.parse(["eval", "--perturb", "0"]) }
        #expect(throws: ArgumentError.self) { try ArgumentParser.parse(["eval", "--max-p90", "-1"]) }
        #expect(throws: ArgumentError.self) { try ArgumentParser.parse(["eval", "--compare", "a.json"]) }
        // The latency gate cannot judge replayed answers.
        #expect(throws: ArgumentError.self) { try ArgumentParser.parse(["eval", "--cache", "--max-p90", "3"]) }
    }

    /// A global flag in front of suite must not turn the suite's words into a request.
    @Test func suiteMustComeFirst() throws {
        #expect(try parse(["suite", "risk", "-v"]).command == .suite(arguments: ["risk", "-v"]))
        #expect(throws: ArgumentError.self) { try ArgumentParser.parse(["-v", "suite", "risk"]) }
        #expect(throws: ArgumentError.self) { try ArgumentParser.parse(["--no-history", "suite", "all"]) }
        // A flag's value and words after -- are not the suite subcommand.
        guard case .eval(let labeled) = try parse(["--label", "suite", "eval"]).command else { Issue.record("not eval"); return }
        #expect(labeled.label == "suite")
        #expect(try parse(["--", "suite", "risk"]).command == .propose(request: "suite risk", widget: false))
    }

    @Test func globalFlags() throws {
        let parsed = try parse(["--cloud", "--no-history", "-v", "list", "files"])
        #expect(parsed.options == GlobalOptions(forceRemote: true, noHistory: true, verbose: true))
        #expect(parsed.command == .propose(request: "list files", widget: false))
    }

    @Test func helpVersionAndEmpty() throws {
        #expect(try parse([]).command == .help)
        #expect(try parse(["-h"]).command == .help)
        #expect(try parse(["doctor", "--help"]).command == .help)
        #expect(try parse(["eval", "--help"]).command == .helpTopic(.eval))
        #expect(try parse(["eval", "-h"]).command == .helpTopic(.eval))
        #expect(try parse(["eval", "help"]).command == .helpTopic(.eval))
        #expect(try parse(["explain", "--help"]).command == .helpTopic(.explain))
        #expect(try parse(["explain", "git", "--help"]).command == .explain(text: "git --help"))
        #expect(try parse(["--version"]).command == .version)
        #expect(try parse(["doctor"]).command == .doctor)
        #expect(Usage.short.contains("eval \"$(windfall init zsh)\""))
        #expect(Usage.text.contains("export"))
        #expect(Usage.text.contains("WINDFALL_HOME"))
        #expect(Usage.text.contains("NO_COLOR"))
    }

    @Test func shellUsageErrorsDoNotFallThroughToTheModel() throws {
        #expect(throws: ArgumentError(ShellCommand.usage)) { try ArgumentParser.parse(["shell", "--bogus"]) }
        #expect(throws: ArgumentError(ShellCommand.usage)) { try ArgumentParser.parse(["shell", "status", "now"]) }
        #expect(throws: ArgumentError.self) { try ArgumentParser.parse(["-v", "shell", "status"]) }
        #expect(try parse(["shell", "scripts", "in", "this", "folder"]).command
                == .propose(request: "shell scripts in this folder", widget: false))
    }

    @Test func emptyRequestIsAnErrorNotHelp() {
        // `wf "$var"` with an empty variable must not look like a success.
        #expect(throws: ArgumentError.self) { try ArgumentParser.parse([""]) }
        #expect(throws: ArgumentError.self) { try ArgumentParser.parse(["  ", ""]) }
    }

    @Test func unknownFlagIsAnError() {
        #expect(throws: ArgumentError.self) { try ArgumentParser.parse(["ls", "-la"]) }
        #expect(throws: ArgumentError.self) { try ArgumentParser.parse(["doctor", "now"]) }
    }

    @Test func singleDashIsAWord() throws {
        #expect(try parse(["cd", "-"]).command == .propose(request: "cd -", widget: false))
    }
}
