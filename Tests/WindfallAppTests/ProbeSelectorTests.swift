import Foundation
import Testing
import WindfallKit
@testable import WindfallApp

/// The deterministic request-side selector of
/// Evals/experiments/probe-step.md. Every request here is synthetic.
@Suite struct ProbeSelectorTests {
    private func pick(_ text: String, _ context: ShellContext = sampleContext()) -> Probe? {
        ProbeSelector.select(text, context: context)
    }

    @Test func allowlistRowsAreDistinctAndFixed() {
        let ids = ProbeCatalog.all.map(\.id)
        #expect(ids == ["listing", "file-tree", "git-status", "git-diff", "disk-usage", "folder-size", "folder-sizes"])
        #expect(Set(ids).count == ids.count)
        #expect(ProbeCatalog.gitStatus.requiresGit)
        #expect(ProbeCatalog.gitDiff.requiresGit)
        #expect(!ProbeCatalog.listing.requiresGit)
    }

    @Test func listingClass() {
        #expect(pick("which file in this folder is newest?")?.id == "listing")
        #expect(pick("list the files here")?.id == "listing")
        #expect(pick("count the files by extension")?.id == "listing")
        #expect(pick("show hidden files")?.id == "listing")
        #expect(pick("what is in this directory?")?.id == "listing")
    }

    @Test func recursiveFileClass() {
        #expect(pick("list every file in each subfolder")?.id == "file-tree")
        #expect(pick("find files recursively")?.id == "file-tree")
        #expect(pick("which files under this folder changed today?")?.id == "file-tree")
    }

    @Test func gitClasses() {
        #expect(pick("which files have uncommitted changes?")?.id == "git-status")
        #expect(pick("what branch is this repository on?")?.id == "git-status")
        #expect(pick("show the staged files")?.id == "git-status")
        #expect(pick("show a diff summary of my changes")?.id == "git-diff")
        #expect(pick("how many lines were added and removed in this git branch?")?.id == "git-diff")
    }

    @Test func diskAndFolderClasses() {
        #expect(pick("how much free space is on this disk?")?.id == "disk-usage")
        #expect(pick("show the volume capacity")?.id == "disk-usage")
        #expect(pick("how big is this folder?")?.id == "folder-size")
        #expect(pick("what is the total size of this project?")?.id == "folder-size")
        #expect(pick("what is the size of each subfolder?")?.id == "folder-sizes")
        #expect(pick("which folder is largest here?")?.id == "folder-sizes")
        // A size phrase about files is a listing, not a folder-size probe.
        #expect(pick("which are the largest files in this folder?")?.id == "listing")
    }

    @Test func noMatch() {
        #expect(pick("make me a sandwich") == nil)
        #expect(pick("how much free memory is left?") == nil)
        #expect(pick("explain what a shell is") == nil)
    }

    @Test func requestGateRejectsPipedInputAndFixExcerpts() {
        var piped = sampleContext()
        piped.stdinExcerpt = "some data"
        piped.stdinIsPiped = true
        #expect(pick("which file is newest?", piped) == nil)
        var fix = sampleContext()
        fix.stdinExcerpt = "zsh: no such file"
        fix.lastCommand = "ls -la"
        #expect(pick("which file is newest?", fix) == nil)
    }

    @Test func requestGateRejectsCompoundAndOutsidePaths() {
        #expect(pick("list files; rm -rf /") == nil)
        #expect(pick("list files | wc -l") == nil)
        #expect(pick("list files && echo done") == nil)
        #expect(pick("list files > out.txt") == nil)
        #expect(pick("list files $(date)") == nil)
        #expect(pick("list files in /etc") == nil)
        #expect(pick("list files in ~/Documents") == nil)
        #expect(pick("list files in ../other") == nil)
        #expect(pick("show files from https://example.com") == nil)
    }

    @Test func requestGateRejectsWriteIntent() {
        #expect(pick("delete the largest file") == nil)
        #expect(pick("remove old files") == nil)
        #expect(pick("sudo list files") == nil)
        #expect(pick("move the biggest file here") == nil)
        #expect(pick("copy files to the folder") == nil)
        #expect(pick("git commit my changes") == nil)
        #expect(pick("git push the branch") == nil)
        #expect(pick("make a commit with these files") == nil)
    }

    @Test func emptyAndLongRequests() {
        #expect(pick("   ") == nil)
        #expect(pick(String(repeating: "file ", count: 80)) == nil)
    }
}