import Testing
import WindfallKit
@testable import WindfallRecall

/// Paraphrased requests and the fixture recipe they should find.
/// `within` is the rank the recipe must reach (1 means top-1).
struct Case: Sendable, CustomTestStringConvertible {
    var query: String
    var expected: String
    var within: Int
    var testDescription: String { "\(query) -> \(expected)" }
}

let cases: [Case] = [
    Case(query: "list files larger than 100MB here", expected: "bigfiles", within: 1),
    Case(query: "which process listens on port 3000", expected: "port", within: 3),
    Case(query: "compress the logs folder", expected: "targz", within: 1),
    Case(query: "revert last git commit keep changes", expected: "softreset", within: 1),
    Case(query: "disk usage per directory", expected: "dirsizes", within: 1),
    Case(query: "huge files over 1gb", expected: "bigfiles", within: 1),
    Case(query: "how many files are in this folder", expected: "countfiles", within: 1),
    Case(query: "stop the server on port 3000", expected: "killport", within: 1),
    Case(query: "terminate every node process", expected: "killname", within: 1),
    Case(query: "what is eating my cpu", expected: "topcpu", within: 1),
    Case(query: "ram hogs", expected: "topmem", within: 1),
    Case(query: "zip up this directory", expected: "targz", within: 3),
    Case(query: "decompress archive.zip", expected: "unzip", within: 3),
    Case(query: "untar a tarball", expected: "untar", within: 1),
    Case(query: "uncommit but preserve my work", expected: "softreset", within: 1),
    Case(query: "discard local changes", expected: "discard", within: 1),
    Case(query: "make a new git branch", expected: "newbranch", within: 1),
    Case(query: "shelve my work in progress", expected: "stash", within: 3),
    Case(query: "restore stashed work", expected: "stashpop", within: 1),
    Case(query: "commit history graph", expected: "gitlog", within: 1),
    Case(query: "upload my branch to the remote", expected: "push", within: 1),
    Case(query: "find text TODO in the project", expected: "grep", within: 1),
    Case(query: "number of lines of swift code", expected: "countlines", within: 1),
    Case(query: "newest files in this dir", expected: "recent", within: 1),
    Case(query: "display dotfiles", expected: "hidden", within: 1),
    Case(query: "remove every .DS_Store", expected: "dsstore", within: 1),
    Case(query: "get my ip on the lan", expected: "localip", within: 3),
    Case(query: "what's my external internet ip", expected: "publicip", within: 3),
    Case(query: "put file contents on the clipboard", expected: "pbcopy", within: 1),
    Case(query: "fetch a file with curl", expected: "download", within: 1),
    Case(query: "give the script execute permission", expected: "chmodx", within: 1),
    Case(query: "clear dns cache", expected: "flushdns", within: 1),
    Case(query: "which wifi am I connected to", expected: "wifiname", within: 1),
    Case(query: "upgrade brew", expected: "brewup", within: 1),
    Case(query: "how much space is left on the drive", expected: "diskfree", within: 1),
]

@Suite struct RetrievalTests {
    let retriever = BM25Retriever(recipes: Fixture.recipes)

    @Test(arguments: cases)
    func paraphraseFindsRecipe(_ c: Case) {
        let hits = retriever.top(c.within, for: c.query)
        let ids = hits.map(\.recipe.id)
        #expect(ids.contains(c.expected), "got \(retriever.top(5, for: c.query).map { "\($0.recipe.id) \(String(format: "%.2f", $0.score))" })")
    }

    @Test func scoresDescendAndRespectK() {
        let hits = retriever.top(5, for: "git commit changes")
        #expect(hits.count == 5)
        #expect(zip(hits, hits.dropFirst()).allSatisfy { $0.score >= $1.score })
        #expect(retriever.top(0, for: "git").isEmpty)
    }

    @Test func noMatchReturnsEmpty() {
        #expect(retriever.top(3, for: "xyzzy plugh").isEmpty)
        #expect(retriever.top(3, for: "the of and").isEmpty)
        #expect(BM25Retriever(recipes: []).top(3, for: "git").isEmpty)
    }

    @Test func tiesAreDeterministic() {
        let a = Recipe(request: "alpha task", command: "echo a", risk: .safe)
        let b = Recipe(request: "alpha task", command: "echo b", risk: .safe, notes: "second")
        let r = BM25Retriever(recipes: [a, b])
        for _ in 0..<5 {
            let hits = r.top(2, for: "alpha")
            #expect(hits.map(\.recipe) == [a, b])
        }
    }

    @Test func oneSlotPerCommand() {
        let a = Recipe(request: "what is my ip address", command: "ipconfig getifaddr en0", risk: .safe)
        let b = Recipe(request: "my ip address on the network", command: "ipconfig  getifaddr en0", risk: .safe)
        let c = Recipe(request: "public ip address", command: "curl -s https://ifconfig.me", risk: .safe)
        let hits = BM25Retriever(recipes: [a, b, c]).top(3, for: "ip address")
        #expect(hits.count == 2)
        #expect(Set(hits.map(\.recipe.command)) == ["ipconfig getifaddr en0", "curl -s https://ifconfig.me"]
            || Set(hits.map(\.recipe.command)) == ["ipconfig  getifaddr en0", "curl -s https://ifconfig.me"])
    }

    @Test func destructivePersonalHistoryIsNeverAnExample() {
        let wipe = Recipe(request: "clean up my project folder", command: "rm -rf ~/project", risk: .destructive)
        let list = Recipe(request: "list files in my project folder", command: "ls -la", risk: .safe)
        let store = RecipeStore(bundled: [list], personal: [wipe])
        let hits = store.retriever().top(4, for: "clean up the project folder")
        #expect(!hits.contains(where: { $0.recipe.command == wipe.command }))
    }

    @Test func personalOutranksBundledAtEqualRelevance() {
        let bundled = Recipe(request: "show listening ports", command: "netstat -anv", risk: .safe)
        let mine = Recipe(request: "show listening ports", command: "netstat -an", risk: .safe)
        let r = BM25Retriever(entries: [
            StoredRecipe(recipe: bundled, origin: .bundled),
            StoredRecipe(recipe: mine, origin: .personal),
        ])
        #expect(r.top(1, for: "listening ports").first?.recipe == mine)
    }

    @Test func literalBeatsSynonym() {
        let literal = Recipe(request: "delete old logs", command: "x", risk: .safe, notes: "literal")
        let synonym = Recipe(request: "purge old logs", command: "y", risk: .safe, notes: "synonym")
        let r = BM25Retriever(recipes: [synonym, literal])
        #expect(r.top(1, for: "delete old logs").first?.recipe.id == "literal")
        #expect(r.top(2, for: "delete old logs").count == 2)
    }
}
