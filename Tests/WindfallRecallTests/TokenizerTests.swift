import Testing
@testable import WindfallRecall

@Suite struct TokenizerTests {
    @Test func splitsNumbersFromUnits() {
        #expect(Tokenizer.words("files over 100MB") == ["files", "over", "100", "mb"])
        #expect(Tokenizer.terms("port 3000") == ["port", "3000"])
    }

    @Test func dropsStopwordsAndSingleLetters() {
        #expect(Tokenizer.terms("show me all of the files in a folder") == ["show", "fil", "folder"])
        #expect(Tokenizer.commandTerms("ls -l -a") == ["ls"])
    }

    @Test(arguments: [
        ("larger", "large"), ("bigger", "big"), ("files", "file"), ("processes", "process"),
        ("running", "run"), ("listening", "listen"), ("listens", "listen"), ("deleted", "delete"),
        ("deleting", "delete"), ("directories", "directory"), ("committed", "commit"),
        ("compressed", "compress"), ("zipped", "zip"), ("copied", "copy"), ("changes", "change"),
        ("killing", "kill"), ("settings", "setting"), ("caches", "cache"), ("used", "use"),
    ])
    func stemsAgree(_ pair: (String, String)) {
        #expect(Stemmer.stem(pair.0) == Stemmer.stem(pair.1))
    }

    @Test func keepsWordsThatOnlyLookInflected() {
        #expect(Stemmer.stem("status") == "status")
        #expect(Stemmer.stem("macos") == "macos")
        #expect(Stemmer.stem("string") == "string")
        #expect(Stemmer.stem("process") == "process")
    }

    @Test func phrasesBecomeConcepts() {
        #expect(Tokenizer.terms("how many files").contains("count"))
    }

    @Test func synonymTableIsSubstantial() {
        #expect(Synonyms.groupCount >= 80)
        #expect(Synonyms.related(to: Stemmer.stem("delete")).contains("rm"))
        #expect(Synonyms.related(to: Stemmer.stem("huge")).contains(Stemmer.stem("large")))
        #expect(!Synonyms.related(to: "git").contains("git"))
    }
}
