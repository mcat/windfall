import Foundation
import Testing
@testable import WindfallSuites

@Suite("Word Jaccard")
struct WordJaccardTests {
    @Test func tokenizesLowercaseAlphanumerics() {
        #expect(WordJaccard.tokens("What's eating .log files, 10MB?") == ["what", "s", "eating", "log", "files", "10mb"])
    }

    @Test func joinsHyphenatedWordsAndSpellsOutOrdinals() {
        #expect(WordJaccard.tokens("turn Wi-Fi off") == ["turn", "wifi", "off"])
        #expect(WordJaccard.tokens("sum the 3rd column") == ["sum", "the", "third", "column"])
        // A hyphen that starts a flag or stands alone does not join.
        #expect(WordJaccard.tokens("ls -la - x") == ["ls", "la", "x"])
        #expect(WordJaccard.similarity("turn wifi off", "turn Wi-Fi off") == 1)
    }

    @Test func dropsStopwordsButKeepsMeaningfulWords() {
        #expect(WordJaccard.contentWords("show me all the files without a header") == ["files", "without", "header"])
        #expect(WordJaccard.contentWords("the") == [])
    }

    @Test func similarity() {
        #expect(WordJaccard.similarity("empty the trash", "Empty the Trash!") == 1)
        #expect(WordJaccard.similarity("find big files", "find small files") == 0.5)
        #expect(WordJaccard.similarity("the", "a") == 0)
        #expect(WordJaccard.rawSimilarity("empty the trash", "empty trash") == 2.0 / 3.0)
    }

    @Test func verbatimKeepsStopwordsAndOrder() {
        #expect(WordJaccard.isVerbatim("Eject the USB drive", "eject the usb drive"))
        #expect(!WordJaccard.isVerbatim("eject the usb drive", "eject usb drive"))
        #expect(!WordJaccard.isVerbatim("drive usb eject", "eject usb drive"))
    }

    @Test func foldsTyposTowardTheVocabulary() {
        let vocabulary = Vocabulary(["find duplicate files", "which DNS servers is my Mac using", "find big files over 100mb"])
        #expect(vocabulary.fold("dupliacte") == "duplicate")
        #expect(vocabulary.fold("usng") == "using")
        #expect(vocabulary.fold("fnd") == "find")
        // Known words, stopwords, short words and tokens with digits stay.
        #expect(vocabulary.fold("files") == "files")
        #expect(vocabulary.fold("the") == "the")
        #expect(vocabulary.fold("fd") == "fd")
        #expect(vocabulary.fold("10mb") == "10mb")
        #expect(vocabulary.fold("zebra") == "zebra")
    }

    @Test func oneEditCoversSwapsInsertsAndDeletes() {
        #expect(Vocabulary.isOneEdit("dupliacte", "duplicate"))
        #expect(Vocabulary.isOneEdit("usng", "using"))
        #expect(Vocabulary.isOneEdit("files", "file"))
        #expect(Vocabulary.isOneEdit("cat", "cut"))
        #expect(!Vocabulary.isOneEdit("abc", "abc"))
        #expect(!Vocabulary.isOneEdit("abcd", "badc"))
        #expect(!Vocabulary.isOneEdit("ab", "abcd"))
    }
}

@Suite("Contamination suite")
struct ContaminationSuiteTests {
    static let library = RecipeLibrary.assignIDs([
        recipe("disk", "empty the trash", "osascript -e 'tell app \"Finder\" to empty trash'"),
        recipe("files", "find files bigger than 100MB in my home folder", "find ~ -size +100M"),
        recipe("git", "show the last 10 commits", "git log -n 10"),
        recipe("network", "turn Wi-Fi off", "networksetup -setairportpower en0 off"),
        recipe("network", "make an ssh key", "ssh-keygen -t ed25519 -C \"$(whoami)@$(hostname -s)\""),
    ])

    static func run(_ files: [EvalFile], known: KnownFailures = KnownFailures()) -> ContaminationReport {
        ContaminationSuite.run(files: files, library: library, threshold: 0.6, run: fixtureRun, known: known)
    }

    static func gate(_ report: ContaminationReport, _ name: String) -> GateResult? {
        report.gates.first { $0.name == name }
    }

    @Test func gatesFailOnHeldOutNearCopies() {
        let report = Self.run([
            EvalFile(path: "dev.jsonl", defaultSplit: "dev", cases: [
                EvalRequestLine(id: "d1", request: "Empty the trash", slices: ["in-library"]),
                EvalRequestLine(id: "d2", request: "files bigger than 100MB in my home folder", slices: ["measure"]),
                EvalRequestLine(id: "d3", request: "rename every jpeg", slices: ["novel"]),
            ]),
            EvalFile(path: "test.jsonl", defaultSplit: "test", cases: [
                EvalRequestLine(id: "t1", request: "show the last 10 commits please", slices: ["in-library"]),
                EvalRequestLine(id: "t2", request: "which process uses port 80", slices: ["novel"]),
                EvalRequestLine(id: "t3", request: "turn wifi off", slices: ["in-library"]),
            ]),
        ])
        #expect(Self.gate(report, ContaminationSuite.measureGate)?.failing == ["d2"])
        #expect(Self.gate(report, ContaminationSuite.testGate)?.failing == ["t1", "t3"])
        #expect(report.verbatim.map(\.caseID) == ["d1", "t3"])
        #expect(report.inLibraryCandidates.map(\.caseID) == ["d1", "d2"])
        #expect(report.cases.first { $0.caseID == "t2" }?.closest?.score ?? 1 < 0.6)
    }

    @Test func knownTestNearCopiesPassButMustBeTagged() {
        let known = KnownFailures([.init(id: "t1", reason: "found late")])
        let tagged = Self.run([EvalFile(path: "test.jsonl", defaultSplit: "test", cases: [
            EvalRequestLine(id: "t1", request: "show the last 10 commits please", slices: ["in-library"]),
        ])], known: known)
        #expect(tagged.passed)
        let untagged = Self.run([EvalFile(path: "test.jsonl", defaultSplit: "test", cases: [
            EvalRequestLine(id: "t1", request: "show the last 10 commits please", slices: ["novel"]),
        ])], known: known)
        #expect(Self.gate(untagged, ContaminationSuite.slicesGate)?.failing == ["t1"])
    }

    @Test func gateUsesTheLargerJaccardVariant() {
        // Without stopwords this is 4/7, below 0.6; with them it is 7/10.
        let report = Self.run([EvalFile(path: "test.jsonl", defaultSplit: "test", cases: [
            EvalRequestLine(id: "t1", request: "files in my home folder bigger than 50MB", slices: ["in-library"]),
        ])])
        let closest = report.cases[0].closest
        #expect((closest?.jaccard ?? 1) < 0.6)
        #expect((closest?.rawJaccard ?? 0) >= 0.6)
        #expect(closest?.score == closest?.rawJaccard)
        #expect(report.cases[0].requestInLibrary)
        #expect(Self.gate(report, ContaminationSuite.testGate)?.failing == ["t1"])
    }

    @Test func recipeCommandsThatPassTheCaseAreAnswers() {
        let report = Self.run([EvalFile(path: "test.jsonl", defaultSplit: "test", cases: [
            EvalRequestLine(id: "t1", request: "disable wireless now", slices: ["novel", "answer-in-library"],
                            reference: "networksetup -setairportpower en0 off",
                            acceptAny: [#"\bnetworksetup\s+-setairportpower\s+\w+\s+off\b"#], rejectAll: []),
            EvalRequestLine(id: "t2", request: "show commits by alice", slices: ["novel", "unseen"],
                            reference: "git log --author=alice", acceptAny: [#"git\s+log\s+--author=alice"#], rejectAll: []),
        ])])
        let first = report.cases[0]
        #expect(first.answerInLibrary)
        #expect(first.referenceRecipe == Self.library[3].id)
        #expect(first.answeringRecipes == [Self.library[3].id])
        #expect(first.sliceMismatches.isEmpty)
        #expect(!report.cases[1].answerInLibrary)
        #expect(report.cases[1].sliceMismatches.isEmpty)
        #expect(report.answerInLibrary.map(\.caseID) == ["t1"])
    }

    @Test func measureCasesMustNotBeAnswered() {
        let report = Self.run([EvalFile(path: "dev.jsonl", defaultSplit: "dev", cases: [
            EvalRequestLine(id: "m1", request: "kill the wireless radio", slices: ["novel", "answer-in-library", "measure"],
                            acceptAny: [#"setairportpower\s+en0\s+off"#], rejectAll: []),
        ])])
        #expect(Self.gate(report, ContaminationSuite.measureGate)?.failing == ["m1"])
    }

    @Test func commandSubstitutionsCountAsLibraryCommands() {
        let report = Self.run([EvalFile(path: "test.jsonl", defaultSplit: "test", cases: [
            EvalRequestLine(id: "t1", request: "whats this machine called", slices: ["novel", "command-disjoint"],
                            reference: "hostname"),
            EvalRequestLine(id: "t2", request: "who am i logged in as", slices: ["novel"], reference: "id -un"),
        ])])
        #expect(report.cases[0].sharedBaseCommands == ["hostname"])
        #expect(report.cases[0].sliceMismatches == ["-command-disjoint"])
        #expect(report.cases[1].sliceMismatches == ["+command-disjoint"])
        #expect(Self.gate(report, ContaminationSuite.slicesGate)?.failing == ["t1", "t2"])
    }

    @Test func reportsTaggingMismatches() {
        let report = Self.run([EvalFile(path: "dev.jsonl", defaultSplit: "dev", cases: [
            EvalRequestLine(id: "a", request: "empty the trash", slices: ["novel"]),
            EvalRequestLine(id: "b", request: "convert heic photos", slices: ["in-library"]),
        ])])
        #expect(!report.passed)
        #expect(report.cases[0].sliceMismatches == ["+in-library", "-novel"])
        #expect(report.cases[1].sliceMismatches == ["-in-library", "+novel"])
    }

    @Test func missingSplitFallsBackToTheFile() {
        let file = EvalFile(path: "test.jsonl", defaultSplit: "test", cases: [EvalRequestLine(id: "x", request: "empty the trash")])
        #expect(file.cases[0].split == "test")
        #expect(Self.gate(Self.run([file]), ContaminationSuite.testGate)?.failing == ["x"])
    }

    /// The real eval files against the real library.
    @Test(.enabled(if: Repo.has("Evals/dev.jsonl") && Repo.has("Evals/test.jsonl"), "no eval files yet"))
    func realEvalFilesPassTheGates() throws {
        let library = try RecipeLibrary.load(Repo.url("Sources/WindfallRecall/Recipes"))
        var files: [EvalFile] = []
        for (path, split) in [("Evals/dev.jsonl", "dev"), ("Evals/test.jsonl", "test")] {
            if let file = try EvalFile.loadIfPresent(Repo.url(path), display: path, defaultSplit: split) { files.append(file) }
        }
        let known = try KnownFailures.load(Repo.paths.contaminationKnownFailures)
        let report = ContaminationSuite.run(files: files, library: library, threshold: 0.6, run: fixtureRun, known: known)
        for gate in report.gates {
            #expect(gate.passed, "\(gate.name): \(gate.newFailures)")
            #expect(gate.staleKnownFailures.isEmpty, "\(gate.name): remove from the known list: \(gate.staleKnownFailures)")
        }
        let measure = report.cases.filter { $0.slices.contains("measure") }
        #expect(!measure.isEmpty && measure.allSatisfy { $0.slices.contains("unseen") })
    }
}
