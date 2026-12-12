import Foundation
import Testing
import WindfallKit
@testable import WindfallApp

/// The shortcut's value check over the bundled library, read from the source
/// tree. On 2026-11-22 it turned away 47 of the 422 recipes, 30 of them not safe.
@Suite struct ShortcutLibraryTests {
    static func library() throws -> [Recipe] {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appending(path: "../../Sources/WindfallRecall/Recipes").standardized
        return try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".json") }.sorted()
            .flatMap { try JSONDecoder().decode([Recipe].self, from: Data(contentsOf: folder.appending(path: $0))) }
    }

    static func recipe(for request: String) throws -> Recipe {
        try #require(try library().first { Agent.sameRequest(request, $0.request) }, "\(request)")
    }

    /// The recipes the review found answering with invented values.
    @Test(arguments: [
        "change the message of my last commit",
        "add a forgotten file to the last commit without changing the message",
        "this app is damaged and can't be opened, remove the quarantine flag",
        "POST some JSON to an API endpoint",
        "stash my changes for now",
    ])
    func reviewExamplesAreTurnedAway(request: String) throws {
        let recipe = try Self.recipe(for: request)
        #expect(!Agent.answersAsIs(recipe, request: request), "\(recipe.command)")
    }

    /// The 8 dev requests the shortcut answered in the experiment's shortcut
    /// run still pass the check, so the check does not change that run.
    @Test(arguments: [
        "eject the usb drive called BACKUP", "list mounted volumes", "empty the trash",
        "kill whatever is running on port 3000", "is postgres running", "kill all node processes",
        "replace foo with bar in config.yml", "show hidden files in finder",
    ])
    func shortcutRunAnswersAreKept(request: String) throws {
        let recipe = try Self.recipe(for: request)
        #expect(Agent.answersAsIs(recipe, request: request), "\(RecipeValues.missing(from: request, in: recipe.command))")
    }
}
