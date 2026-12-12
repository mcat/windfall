import Testing
@testable import WindfallCapture

@Suite struct OutputCleanerTests {
    static func clean(_ text: String) -> String { OutputCleaner.clean(Array(text.utf8)) }

    @Test func stripsColorsAndTitles() {
        #expect(Self.clean("\u{1B}[1;31merror\u{1B}[0m: bad\r\n\u{1B}]0;title\u{07}next") == "error: bad\nnext")
    }

    @Test func carriageReturnKeepsTheLastStateOfALine() {
        #expect(Self.clean("10%\r50%\r100%\r\ndone\r\n") == "100%\ndone")
        #expect(Self.clean("downloading\r\u{1B}[Kfinished\n") == "finished")
    }

    @Test func crlfIsAPlainLineEnd() {
        #expect(Self.clean("a\r\nb\r\r\nc") == "a\nb\nc")
    }

    @Test func backspaceUndoesOverstrike() {
        // man pages: bold is X\bX, underline is _\bX.
        #expect(Self.clean("B\u{08}Bo\u{08}ol\u{08}ld\u{08}d _\u{08}u") == "Bold u")
        #expect(Self.clean("caf\u{E9}\u{08}e") == "cafe")
    }

    @Test func cursorUpDropsRedrawnLines() {
        let progress = "layer 1: 10%\nlayer 2: 10%\n\u{1B}[2A\u{1B}[2Klayer 1: done\n\u{1B}[2Klayer 2: done\n"
        #expect(Self.clean(progress) == "layer 1: done\nlayer 2: done")
    }

    @Test func alternateScreenIsReplacedByAMarker() {
        let less = "before\r\n\u{1B}[?1049h\u{1B}[Hpage one\r\npage two\u{1B}[?1049l\r\nafter\r\n"
        #expect(Self.clean(less) == "before\n\(OutputCleaner.fullScreenMarker)\nafter")
    }

    @Test func clearScreenDropsWhatWasBefore() {
        #expect(Self.clean("old\r\n\u{1B}[H\u{1B}[2Jnew\r\n") == "new")
    }

    @Test func dropsOtherControlsAndTrailingSpace() {
        #expect(Self.clean("\u{07}bell  \t\n\n\nend   \n\n") == "bell\n\n\nend")
    }

    @Test func charsetAndKeypadSequencesAreRemoved() {
        #expect(Self.clean("\u{1B}(B\u{1B}=\u{1B}>text\u{1B}7\u{1B}8") == "text")
    }

    @Test func binaryOutputBecomesAMarker() {
        var bytes: [UInt8] = []
        for i in 0..<400 { bytes.append(UInt8(0x80 + i % 0x3F)) }
        #expect(OutputCleaner.clean(bytes) == OutputCleaner.binaryMarker)
    }

    @Test func overlongLinesAreBrokenOnCharacterBoundaries() {
        let long = String(repeating: "é", count: OutputCleaner.maxLineBytes)
        let cleaned = Self.clean(long)
        #expect(!cleaned.contains("\u{FFFD}"))
        #expect(cleaned.replacingOccurrences(of: "\n", with: "") == long)
    }

    @Test func sequencesSplitAnywhereCleanTheSame() {
        let text = "\u{1B}[31mred\u{1B}[0m\r\n\u{1B}]8;;https://x.test\u{1B}\\link\u{1B}]8;;\u{1B}\\\r\n"
        let bytes = Array(text.utf8)
        for split in 0...bytes.count {
            var cleaner = OutputCleaner()
            cleaner.feed(Array(bytes[..<split]))
            cleaner.feed(Array(bytes[split...]))
            #expect(cleaner.finish() == "red\nlink")
        }
    }
}
