import Foundation
import Testing
import WindfallKit
@testable import WindfallModel

/// One token per character, so budgets are easy to reason about.
struct CharacterCounter: TokenCounting {
    func tokenCount(_ text: String) async throws -> Int { text.count }
}

private func context(listing: [String] = [], stdin: String? = nil) -> ShellContext {
    ShellContext(
        cwd: "/Users/me/app", shell: "zsh", osVersion: "27.0",
        gitBranch: "main", gitDirty: true, dirListing: listing,
        lastCommand: "npm start", lastExitStatus: 1, stdinExcerpt: stdin
    )
}

private let examples = [
    Recipe(request: "show which process uses port 8080", command: "lsof -nP -iTCP:8080 -sTCP:LISTEN", risk: .safe),
    Recipe(request: "kill the process on port 8080", command: "kill $(lsof -t -iTCP:8080 -sTCP:LISTEN)", risk: .destructive),
    Recipe(request: "list open network ports", command: "lsof -nP -iTCP -sTCP:LISTEN", risk: .safe),
]

@Suite struct PromptBuilderTests {
    @Test func includesRoleContextAndExamplesInRankOrder() async throws {
        let builder = PromptBuilder(counter: CharacterCounter(), budget: 100_000)
        let request = GenerationRequest(request: "what is on port 3000", context: context(listing: ["package.json", "src"]), examples: examples)
        let p = try await builder.commandPrompt(for: request)

        #expect(p.instructions.contains("ONE zsh command"))
        #expect(p.instructions.contains("BSD userland"))
        #expect(p.instructions.contains("sudo"))
        #expect(p.instructions.contains("cwd: /Users/me/app"))
        #expect(p.instructions.contains("git: branch main, uncommitted changes"))
        #expect(p.instructions.contains("files here: package.json, src"))
        #expect(p.instructions.contains("last command: npm start (exit 1)"))
        #expect(p.prompt == "request: what is on port 3000")
        #expect(p.examplesUsed == examples)

        let positions = examples.map { p.instructions.range(of: "command: \($0.command)")!.lowerBound }
        #expect(positions == positions.sorted())
        #expect(p.instructions.contains("request: show which process uses port 8080\ncommand: lsof -nP -iTCP:8080 -sTCP:LISTEN"))
    }

    @Test func capsExamplesAndListing() async throws {
        let builder = PromptBuilder(counter: CharacterCounter(), budget: 100_000, maxListing: 2, maxExamples: 2)
        let request = GenerationRequest(request: "x", context: context(listing: ["a", "b", "c", "d"]), examples: examples)
        let p = try await builder.commandPrompt(for: request)
        #expect(p.examplesUsed == Array(examples.prefix(2)))
        #expect(p.listingCount == 2)
        #expect(p.instructions.contains("files here: a, b\n") || p.instructions.contains("files here: a, b"))
        #expect(!p.instructions.contains(", c"))
    }

    @Test func feedbackIncludesPreviousCommandMessagesAndHints() async throws {
        let builder = PromptBuilder(counter: CharacterCounter(), budget: 100_000)
        let request = GenerationRequest(
            request: "folder sizes here",
            context: context(),
            feedback: [
                ValidationIssue(severity: .error, message: "--max-depth is a GNU flag.", fixHint: "use du -d 1 on macOS"),
                ValidationIssue(severity: .warning, message: "Output is unsorted."),
            ],
            previousCommand: "du -h --max-depth=1"
        )
        let p = try await builder.commandPrompt(for: request)
        #expect(p.prompt.hasPrefix("request: folder sizes here"))
        #expect(p.prompt.contains("Your previous command was: du -h --max-depth=1"))
        #expect(p.prompt.contains("- --max-depth is a GNU flag. Fix: use du -d 1 on macOS"))
        #expect(p.prompt.contains("- Output is unsorted."))
        #expect(p.prompt.hasSuffix("Write a corrected command."))
    }

    @Test func noFeedbackSectionOnFirstAttempt() async throws {
        let p = try await PromptBuilder(counter: CharacterCounter(), budget: 100_000)
            .commandPrompt(for: GenerationRequest(request: "hi", context: context()))
        #expect(!p.prompt.contains("previous"))
        #expect(!p.instructions.contains("Examples:"))
    }

    @Test func trimsListingFirstThenExamplesThenStdin() async throws {
        let listing = (1...15).map { "file-number-\($0).txt" }
        let stdin = String(repeating: "E", count: 2000)
        let request = GenerationRequest(request: "fix it", context: context(listing: listing, stdin: stdin), examples: examples)

        let unbounded = try await PromptBuilder(counter: CharacterCounter(), budget: 100_000).commandPrompt(for: request)
        #expect(unbounded.listingCount == 15)

        // Just enough room to drop a few listing entries and nothing else.
        let slightlyOver = try await PromptBuilder(counter: CharacterCounter(), budget: unbounded.tokenCount - 40).commandPrompt(for: request)
        #expect(slightlyOver.listingCount < 15 && slightlyOver.listingCount > 0)
        #expect(slightlyOver.examplesUsed.count == 3)
        #expect(slightlyOver.stdinExcerpt == stdin)

        // Listing gone, examples cut to one, stdin intact.
        let listingChars = listing.joined(separator: ", ").count + "files here: \n".count
        let noListing = try await PromptBuilder(counter: CharacterCounter(), budget: unbounded.tokenCount - listingChars - 10).commandPrompt(for: request)
        #expect(noListing.listingCount == 0)
        #expect(noListing.examplesUsed.count < 3)
        #expect(noListing.examplesUsed.first == examples.first)
        #expect(noListing.stdinExcerpt == stdin)

        // Tight: stdin shortened with head and tail kept, best example kept.
        let tight = try await PromptBuilder(counter: CharacterCounter(), budget: 1600).commandPrompt(for: request)
        #expect(tight.tokenCount <= 1600)
        #expect(tight.listingCount == 0)
        #expect(tight.examplesUsed == [examples[0]])
        let shortened = try #require(tight.stdinExcerpt)
        #expect(shortened.count < stdin.count)
        #expect(shortened.contains("[...]"))
    }

    @Test func returnsBestEffortWhenNothingFits() async throws {
        let request = GenerationRequest(request: "x", context: context(listing: ["a"], stdin: "boom"), examples: examples)
        let p = try await PromptBuilder(counter: CharacterCounter(), budget: 10).commandPrompt(for: request)
        #expect(p.listingCount == 0)
        #expect(p.examplesUsed.isEmpty)
        #expect(p.stdinExcerpt == nil)
        #expect(p.tokenCount > 10)
    }

    @Test func explainUsesDiagnosisWhenStdinPresent() async throws {
        let builder = PromptBuilder(counter: CharacterCounter(), budget: 100_000)
        let plain = try await builder.explainPrompt(for: "tar -xzf a.tgz", context: context(listing: ["a.tgz"]))
        #expect(plain.instructions.contains("You explain zsh commands"))
        #expect(plain.prompt == "Explain this command: tar -xzf a.tgz")
        #expect(plain.listingCount == 0)

        let diag = try await builder.explainPrompt(for: "", context: context(stdin: "Error: Cannot find module 'express'"))
        #expect(diag.instructions.contains("error output"))
        #expect(diag.instructions.contains("Cannot find module 'express'"))
        #expect(diag.prompt.contains("npm start"))
    }

    @Test func headTailTruncation() {
        let text = "HEAD" + String(repeating: "x", count: 100) + "TAIL"
        let out = PromptText.truncateHeadTail(text, maxCharacters: 40)
        #expect(out.count <= 40)
        #expect(out.hasPrefix("HEAD"))
        #expect(out.hasSuffix("TAIL"))
        #expect(PromptText.truncateHeadTail("short", maxCharacters: 40) == "short")
    }

    @Test func outputCleanup() {
        #expect(OutputCleanup.command("`ls -la`") == "ls -la")
        #expect(OutputCleanup.command("$ ls -la\n") == "ls -la")
        #expect(OutputCleanup.command("```zsh\ndu -sh *\n```") == "du -sh *")
        #expect(OutputCleanup.command("sed -i '' $'s/\r$//' notes.txt") == #"sed -i '' $'s/\r$//' notes.txt"#)
        #expect(OutputCleanup.command("tr '\t' ',' < a.tsv") == #"tr '\t' ',' < a.tsv"#)
        // SmolLM3-3B's answer to dev text-009: "\b" in its JSON meant a word boundary.
        #expect(OutputCleanup.command("grep -oE '([a-z.-]+@[a-z.-]+\u{0008})' contacts.txt") == #"grep -oE '([a-z.-]+@[a-z.-]+\b)' contacts.txt"#)
        #expect(OutputCleanup.command("printf 'a\u{000C}b'") == #"printf 'a\fb'"#)
        // A decoded \n must stay two characters, so the command stays on one line.
        #expect(OutputCleanup.command("tr ',' '\n' < data.csv | head -n 1") == #"tr ',' '\n' < data.csv | head -n 1"#)
        #expect(OutputCleanup.command("printf '%s\n' *.txt").contains("\n") == false)
        let many = (1...9).map { "line \($0)" }.joined(separator: "\n\n")
        #expect(OutputCleanup.lines("## Title\n**bold** text\n" + many, max: 6).split(separator: "\n").count == 6)
        #expect(OutputCleanup.lines("## Title\n**bold** text", max: 6) == "Title\nbold text")
    }
}
