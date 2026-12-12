import Foundation
import Testing
import WindfallKit
import WindfallRecall
import WindfallRisk
@testable import WindfallCLI

/// Checks the bundled recipe library against the classifier and linter. A recipe is
/// copied by the model almost verbatim, so a wrong label or a broken command spreads.
@Suite struct RecipeLibraryTests {
    static let recipes: [Recipe] = {
        guard let dir = RecipeStore.bundledDirectory else { return [] }
        return RecipeStore.loadDirectory(dir, warn: { Issue.record(Comment(rawValue: $0)) })
    }()

    /// Recipes whose label is right but which the classifier can't judge from the text.
    static let knownDisagreements: Set<String> = [
        // JXA that only reads free space; osascript in general stays caution.
        "osascript -l JavaScript",
    ]

    @Test func libraryLoads() {
        #expect(RecipeStore.bundledDirectory != nil)
        #expect(Self.recipes.count > 400)
    }

    @Test func labelsMatchTheClassifier() {
        let classifier = RiskClassifier()
        for recipe in Self.recipes where !Self.knownDisagreements.contains(where: recipe.command.hasPrefix) {
            let level = classifier.assess(recipe.command).level
            #expect(level == recipe.risk, "\(recipe.request): \(recipe.command) is labelled \(recipe.risk), classifier says \(level)")
        }
    }

    @Test func commandsHaveNoLintErrors() async {
        // Existence is not checked: some recipes use Homebrew tools that may not be installed.
        let linter = CommandLinter(checksSyntax: false, checksExistence: false)
        for recipe in Self.recipes {
            let errors = await linter.validate(recipe.command).filter { $0.severity == .error }
            #expect(errors.isEmpty, "\(recipe.command): \(errors.map { $0.message })")
        }
    }

    @Test func everyCommandAppearsOnce() {
        var seen: [String: String] = [:]
        for recipe in Self.recipes {
            if let other = seen[recipe.commandKey] {
                Issue.record("\(recipe.command) is used by both \"\(other)\" and \"\(recipe.request)\"")
            }
            seen[recipe.commandKey] = recipe.request
        }
    }

    @Test func noPlaceholderValuesThatGetCopied() {
        for recipe in Self.recipes {
            #expect(!recipe.command.contains("you@example.com"), "\(recipe.command)")
            // sha256("test"), a placeholder that always prints FAILED.
            #expect(!recipe.command.contains("9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08"))
        }
    }

    @Test func destructiveHistoryIsDroppedOnLoad() {
        let store = RecipeStore(bundled: [], personal: [
            Recipe(request: "push my branch", command: "git push --force origin main", risk: .caution),
            Recipe(request: "show my changes", command: "git diff", risk: .safe),
            Recipe(request: "clean up", command: "rm -rf ~/project", risk: .destructive),
        ])
        let filtered = Composition.withSafeHistory(store)
        #expect(filtered.personal.map(\.command) == ["git diff"])
    }
}
