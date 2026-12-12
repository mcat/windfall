import Foundation
import Testing
import WindfallKit
@testable import WindfallRecall

/// The confidence signal's tokenizer must stay aligned with retrieval's word
/// boundaries and stopwords, while deliberately doing no stemming.
@Suite struct QueryTermCoverageTests {
    @Test func stopwordsMatchTheRetriever() {
        #expect(QueryTermCoverage.stopwords == Tokenizer.stopwords)
    }

    @Test func wordBoundariesMatchTheRetriever() {
        let samples = [
            "find files bigger than 100MB in my home folder",
            "what's on port 8080?",
            "delete all .DS_Store files recursively!",
            "show 10 largest files, newest first",
        ]
        for sample in samples {
            #expect(QueryTermCoverage.words(sample) == Tokenizer.words(sample))
        }
    }

    @Test func termsDropStopwordsAndSingleLettersWithoutStemming() {
        #expect(QueryTermCoverage.terms("the files are sorted") == ["files", "are", "sorted"].filter { !QueryTermCoverage.stopwords.contains($0) })
        #expect(QueryTermCoverage.terms("deleting deleted deletes") == ["deleting", "deleted", "deletes"])
    }
}