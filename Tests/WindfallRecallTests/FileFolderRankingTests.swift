import Foundation
import Testing
import WindfallKit
@testable import WindfallRecall

/// Roadmap item 13, second half: file recipes above folder recipes for
/// requests about files, and the reverse.
@Suite struct FileFolderRankingTests {
    @Test(arguments: [
        ("biggest 10 files in my home dir", FileFolderKind.file),
        ("count how many files are in this dir recursivly", .file),
        ("find all .log files bigger than 10mb in this folder", .file),
        ("largest files", .file),
        ("what are the 10 biggest folders in my home directory", .folder),
        ("how big is each dir here", .folder),
        ("delete empty directories under src", .folder),
        ("folders with the most files", .folder),
        ("show the 20 largest files in this folder and its subfolders", .file),
        ("total size of my Downloads folder", .folder),
    ])
    func requestKind(_ request: String, _ kind: FileFolderKind) {
        #expect(FileFolderKind.request(request) == kind)
    }

    @Test(arguments: [
        "quit xcode", "list all files and folders", "files/folders over 1GB", "file or directory named build", "show disk usage",
        // Places, not targets.
        "compress my-app into a zip file so I can email it", "zip all the pdfs in this folder",
    ])
    func requestWithNoKind(_ request: String) {
        #expect(FileFolderKind.request(request) == nil)
    }

    @Test(arguments: [
        ("find ~ -type f -size +1G -exec du -h {} + 2>/dev/null | sort -hr", FileFolderKind?.some(.file)),
        ("find . -type f | wc -l", .file),
        ("du -d 1 -h ~ 2>/dev/null | sort -hr | head -n 10", .folder),
        ("du -h -d 1 -t 500M . | sort -h", .folder),
        ("du -hd1 .", .folder),
        ("du -sh -- */ | sort -h", .folder),
        ("ls -d -- */", .folder),
        ("for d in */; do zip -rq \"${d%/}.zip\" \"$d\"; done", .folder),
        ("find . -type d -name node_modules -prune -exec du -sh {} +", .folder),
        ("find . -type f -o -type d", nil),
        ("unzip archive.zip -d out", nil),
        ("du -sh .", nil),
    ])
    func commandKind(_ command: String, _ kind: FileFolderKind?) {
        let kinds = FileFolderKind.command(command)
        #expect((kinds.count == 1 ? kinds.first : nil) == kind, "\(kinds)")
    }

    @Test func recipeFallsBackToItsWords() {
        let folder = Recipe(request: "total size of my Downloads folder", command: "du -sh ~/Downloads", tags: ["du"], risk: .safe)
        let file = Recipe(request: "what kind of file is mystery.bin", command: "file mystery.bin", tags: ["type"], risk: .safe)
        let both = Recipe(request: "find empty files and empty folders", command: "find . -empty", tags: [], risk: .safe)
        let mixed = Recipe(request: "list the files", command: "find . -type d", tags: [], risk: .safe)
        let place = Recipe(request: "zip all the pdfs in this folder", command: "zip invoices.zip *.pdf", tags: ["pdf"], risk: .safe)
        #expect(FileFolderKind.recipe(folder) == .folder)
        #expect(FileFolderKind.recipe(file) == .file)
        #expect(FileFolderKind.recipe(both) == nil)
        #expect(FileFolderKind.recipe(mixed) == .folder, "the command decides")
        #expect(FileFolderKind.recipe(place) == nil, "a folder it works in is not what it works on")
    }

    static func retriever(_ edit: (inout BM25Retriever.Parameters) -> Void = { _ in }) -> BM25Retriever {
        var parameters = BM25Retriever.Parameters()
        edit(&parameters)
        return BM25Retriever(recipes: RetrievalGolden.library(), parameters: parameters)
    }

    /// disk-004: the folder recipe is first today and the model copies its `du -d 1`.
    @Test func diskFourWantsFiles() {
        let request = "biggest 10 files in my home dir"
        let off = Self.retriever().search(request, limit: 4)
        #expect(off.first?.entry.recipe.command.hasPrefix("du -d 1") == true)
        let on = Self.retriever { $0.fileFolderRanking = true }.search(request, limit: 4)
        #expect(on.count == 4)
        #expect(on.allSatisfy { FileFolderKind.recipe($0.entry.recipe) != .folder }, "\(on.map(\.entry.recipe.request))")
        #expect(on.first?.entry.recipe.command.contains("-type f") == true)
        #expect(on.contains { $0.entry.recipe.command.hasPrefix("find . -type f -exec du -h {} + | sort -rh | head") })
    }

    @Test func folderRequestDemotesFileRecipes() {
        let request = "show the biggest folders in my home directory"
        let on = Self.retriever { $0.fileFolderRanking = true }.search(request, limit: 4)
        #expect(on.first.map { FileFolderKind.recipe($0.entry.recipe) } == .folder)
        #expect(on.allSatisfy { FileFolderKind.recipe($0.entry.recipe) != .file }, "\(on.map(\.entry.recipe.request))")
    }

    /// processes-009: names neither kind, so the ranking leaves it alone; the split synonyms fix it.
    @Test func quitXcode() {
        let request = "quit xcode"
        let off = Self.retriever().search(request, limit: 4)
        #expect(Self.retriever { $0.fileFolderRanking = true }.search(request, limit: 4) == off)
        #expect(!off.contains { $0.entry.recipe.command.hasPrefix("osascript") })
        let split = Self.retriever { $0.splitSynonymGroups = true }.search(request, limit: 4)
        #expect(split.first?.entry.recipe.command == #"osascript -e 'quit app "Slack"'"#)
        #expect(split.filter { $0.entry.recipe.command.contains("-9") }.count < off.filter { $0.entry.recipe.command.contains("-9") }.count)
    }

    @Test func parametersFromFeatures() {
        var features = HarnessFeatures.baseline
        #expect(BM25Retriever.Parameters(features: features) == BM25Retriever.Parameters())
        features.splitSynonymGroups = true
        features.fileFolderRanking = true
        let parameters = BM25Retriever.Parameters(features: features)
        #expect(parameters.splitSynonymGroups && parameters.fileFolderRanking)
    }
}
