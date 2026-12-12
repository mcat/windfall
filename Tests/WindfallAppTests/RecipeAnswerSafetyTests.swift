import Testing
import WindfallKit
@testable import WindfallApp

/// Review fixes for roadmap item 12. The fallback recipe was saved for another
/// request, so approval treats it like the command with errors it replaced;
/// the shortcut is not used for a recipe whose command has example values the
/// request never gave.
@Suite struct RecipeAnswerSafetyTests {
    let classifier = FakeClassifier()
    let runner = FakeRunner(status: 0)

    /// The rank-1 recipe matched one word of the request, as "renew my dhcp
    /// lease" matched "force push my rebased branch ... with lease".
    func fallbackResult() async throws -> AgentResult {
        let recipes = [Recipe(request: "delete the build folder", command: "rm -r build", risk: .destructive)]
        let agent = Agent(retriever: FakeRetriever(recipes: recipes), primary: FakeGenerator(commands: ["x bad", "y bad"]),
                          validator: FakeValidator(), classifier: classifier, escalation: .never,
                          features: features(\.rankOneFallback))
        return try await agent.propose("renew my build lease", context: sampleContext())
    }

    func flow() -> ApprovalFlow {
        ApprovalFlow(classifier: classifier, runner: runner, decide: { _, _ in .confirm })
    }

    @Test func fallbackIsMarked() async throws {
        let out = try await fallbackResult()
        #expect(out.proposal.command == "rm -r build")
        #expect(out.isFallback)
        #expect(!out.hasErrors)
        #expect(!result("ls").isFallback)
        var shortcut = result("ls")
        shortcut.proposal.source = .recipe(reason: Agent.exactMatchReason)
        #expect(!shortcut.isFallback)
    }

    @Test func fallbackNeedsATypedYesLikeTheCommandItReplaced() async throws {
        let out = try await fallbackResult()
        let refused = FakeUI(keys: [.run], typedYes: false)
        #expect(flow().handle(out, request: "renew my build lease", context: sampleContext(), mode: .direct, ui: refused) == .cancelled)
        #expect(refused.typedPrompts == ["rm -r build"])
        #expect(refused.notices == ["this command was saved for another request; check that it does what you asked"])
        #expect(runner.ran.current.isEmpty)

        let accepted = FakeUI(keys: [.run], typedYes: true)
        #expect(flow().handle(out, request: "renew my build lease", context: sampleContext(), mode: .direct, ui: accepted)
            == .ran(command: "rm -r build", status: 0))
    }

    @Test func fallbackIsNeverAutoRun() async throws {
        let out = try await fallbackResult()
        let ui = FakeUI(keys: [.cancel])
        let auto = ApprovalFlow(classifier: classifier, runner: runner, decide: { _, _ in .autoRun })
        #expect(auto.handle(out, request: "r", context: sampleContext(), mode: .direct, ui: ui) == .cancelled)
        #expect(ui.keyPrompts == 1)
        #expect(runner.ran.current.isEmpty)
    }

    @Test func widgetSaysTheFallbackIsForAnotherRequest() async throws {
        let out = try await fallbackResult()
        let ui = FakeUI()
        #expect(flow().handle(out, request: "r", context: sampleContext(), mode: .widget, ui: ui) == .emitted("rm -r build"))
        #expect(ui.notices == ["this is a saved command for another request; check it before you press Enter"])
        let compact = ProposalFormatter.compact(out)
        #expect(compact.hasPrefix("The model's command had errors, so this is the closest saved command, for \"delete the build folder\"."))
        #expect(compact.contains("destructive: deletes files"))
    }

    @Test func otherResultsKeepTheirApproval() {
        // Not a fallback and no errors: one keypress, no notice, as before.
        let ui = FakeUI(keys: [.run])
        #expect(flow().handle(result("ls"), request: "r", context: sampleContext(), mode: .direct, ui: ui) == .ran(command: "ls", status: 0))
        #expect(ui.typedPrompts.isEmpty && ui.notices.isEmpty)
        #expect(ProposalFormatter.compact(result("ls")) == "")
    }

    // MARK: exactMatchShortcut

    func shortcut(_ recipe: Recipe, request: String) async throws -> (AgentResult, Int) {
        let primary = FakeGenerator(commands: ["model answer"])
        let agent = Agent(retriever: FakeRetriever(recipes: [recipe]), primary: primary, validator: FakeValidator(),
                          classifier: classifier, escalation: .never, features: features(\.exactMatchShortcut))
        let out = try await agent.propose(request, context: sampleContext())
        return (out, primary.calls)
    }

    /// The reviewer's examples: example values the request never gave go to the model.
    @Test(arguments: [
        ("change the message of my last commit", #"git commit --amend -m "Fix login redirect loop""#),
        ("add a forgotten file to the last commit without changing the message", "git add README.md && git commit --amend --no-edit"),
        ("this app is damaged and can't be opened, remove the quarantine flag", #"xattr -dr com.apple.quarantine "/Applications/Example App.app""#),
        ("POST some JSON to an API endpoint", #"curl -X POST -H 'Content-Type: application/json' -d '{"name": "widget"}' https://api.example.com/v1/items"#),
        ("stash my changes for now", #"git stash push -m "wip login form""#),
        ("install my ssh key on a server", "ssh-copy-id -i ~/.ssh/id_ed25519.pub deploy@192.168.1.20"),
        ("zip all the pdfs in this folder", "zip invoices.zip *.pdf"),
    ])
    func recipeWithExampleValuesGoesToTheModel(request: String, command: String) async throws {
        #expect(!RecipeValues.missing(from: request, in: command).isEmpty)
        let (out, calls) = try await shortcut(Recipe(request: request, command: command, risk: .caution), request: request)
        #expect(out.proposal.command == "model answer")
        #expect(calls == 1)
    }

    /// Values the request names, fixed folders, options, numbers and code are fine.
    @Test(arguments: [
        ("eject the usb drive called BACKUP", "diskutil eject /Volumes/BACKUP"),
        ("list mounted volumes", "ls /Volumes"),
        ("empty the trash", #"osascript -e 'tell application "Finder" to empty trash'"#),
        ("kill whatever is running on port 3000", "kill $(lsof -t -iTCP:3000 -sTCP:LISTEN)"),
        ("is postgres running", "pgrep -fl postgres"),
        ("kill all node processes", "pkill -x node"),
        ("replace foo with bar in config.yml", "sed -i '' 's/foo/bar/g' config.yml"),
        ("show hidden files in finder", "defaults write com.apple.finder AppleShowAllFiles -bool true && killall Finder"),
        ("find files bigger than 1GB in my home folder", "find ~ -type f -size +1G -exec du -h {} + 2>/dev/null | sort -hr"),
        ("how much space are my caches using", "du -sh ~/Library/Caches 2>/dev/null"),
        ("show the last 10 commits", "git log --oneline -n 10"),
        ("search commit messages for timeout", #"git log -i --grep="timeout" --oneline"#),
        ("generate a new ssh key", #"ssh-keygen -t ed25519 -C "$(whoami)@$(hostname -s)""#),
    ])
    func recipeWithoutExampleValuesIsTheAnswer(request: String, command: String) async throws {
        #expect(RecipeValues.missing(from: request, in: command).isEmpty, "\(RecipeValues.missing(from: request, in: command))")
        let (out, calls) = try await shortcut(Recipe(request: request, command: command, risk: .safe), request: request)
        #expect(out.proposal.command == command)
        #expect(calls == 0)
    }

    @Test func lexerKeepsQuotesSubstitutionsAndRedirections() {
        #expect(RecipeValues.lex(#"tr '\t' ',' < data.tsv > "out file.csv" 2>&1 | wc -l"#) == [
            .word("tr", quoted: false, redirect: false), .word("\\t", quoted: true, redirect: false),
            .word(",", quoted: true, redirect: false), .word("data.tsv", quoted: false, redirect: true),
            .word("out file.csv", quoted: true, redirect: true), .word("1", quoted: false, redirect: true),
            .boundary, .word("wc", quoted: false, redirect: false), .word("-l", quoted: false, redirect: false),
        ])
        #expect(RecipeValues.withoutExpansions("gui/$(id -u)/x.${EXT}/$HOME/`date`") == "gui//x.//")
    }
}
