import Foundation
import Testing
@testable import WindfallCapture

@Suite struct MarkParserTests {
    static func bytes(_ text: String) -> [UInt8] { Array(text.utf8) }
    static let esc = "\u{1B}"
    static let bel = "\u{07}"

    static func commandLine(_ line: String) -> String {
        "\(esc)]6973;windfall;cmd;\(Data(line.utf8).base64EncodedString())\(bel)"
    }

    /// Feeds `text` split at every position in `splits` and returns the merged segments.
    static func parse(_ text: String, splits: [Int] = []) -> [MarkParser.Segment] {
        var parser = MarkParser()
        let all = bytes(text)
        var segments: [MarkParser.Segment] = []
        var start = 0
        for end in splits + [all.count] where end >= start {
            for segment in parser.feed(Array(all[start..<end])) {
                if case .output(let more) = segment, case .output(let previous)? = segments.last {
                    segments[segments.count - 1] = .output(previous + more)
                } else {
                    segments.append(segment)
                }
            }
            start = end
        }
        return segments
    }

    @Test func plainOutputPassesThrough() {
        #expect(Self.parse("hello\r\nworld") == [.output(Self.bytes("hello\r\nworld"))])
    }

    @Test func readsTheContractMarks() {
        let text = Self.commandLine("ls -la") + "\(Self.esc)]133;C\(Self.bel)out\r\n\(Self.esc)]133;D;2\(Self.bel)\(Self.esc)]133;A\(Self.bel)% "
        #expect(Self.parse(text) == [
            .mark(.commandLine("ls -la")),
            .mark(.commandStart),
            .output(Self.bytes("out\r\n")),
            .mark(.commandEnd(status: 2)),
            .mark(.promptStart),
            .output(Self.bytes("% ")),
        ])
    }

    @Test func marksSplitAcrossReadsAtEveryByte() {
        let text = "a\(Self.esc)]133;C\(Self.bel)b\(Self.esc)]133;D;0\(Self.esc)\\c"
        let expected: [MarkParser.Segment] = [
            .output(Self.bytes("a")), .mark(.commandStart), .output(Self.bytes("b")), .mark(.commandEnd(status: 0)), .output(Self.bytes("c")),
        ]
        for split in 0...Self.bytes(text).count {
            #expect(Self.parse(text, splits: [split]) == expected, "split at \(split)")
        }
        // One byte per read.
        #expect(Self.parse(text, splits: Array(1..<Self.bytes(text).count)) == expected)
    }

    @Test func stringTerminatorAndBellBothEndAMark() {
        #expect(Self.parse("\(Self.esc)]133;A\(Self.esc)\\") == [.mark(.promptStart)])
        #expect(Self.parse("\(Self.esc)]133;D\(Self.bel)") == [.mark(.commandEnd(status: nil))])
    }

    @Test func anEscapeInsideAnOSCEndsItAndStartsTheNext() {
        // The first OSC is cut short by the second one, as terminals do.
        let text = "\(Self.esc)]133;C\(Self.esc)]133;D;1\(Self.bel)"
        #expect(Self.parse(text) == [.mark(.commandStart), .mark(.commandEnd(status: 1))])
    }

    @Test func otherSequencesStayInTheOutput() {
        let colored = "\(Self.esc)[31mred\(Self.esc)[0m"
        let title = "\(Self.esc)]0;my title\(Self.bel)"
        let bracketed = "\(Self.esc)[?2004h"
        #expect(Self.parse(colored + title + bracketed) == [.output(Self.bytes(colored + title + bracketed))])
    }

    @Test func doubleEscapeIsOutput() {
        let text = "\(Self.esc)\(Self.esc)]133;C\(Self.bel)x"
        #expect(Self.parse(text) == [.output([0x1B]), .mark(.commandStart), .output(Self.bytes("x"))])
    }

    @Test func cancelAbortsASequence() {
        let text = "\(Self.esc)]133;C\u{18}after"
        #expect(Self.parse(text) == [.output(Self.bytes(text))])
    }

    @Test func anOverlongOSCIsOutputAndNotBuffered() {
        let body = String(repeating: "x", count: MarkParser.maxPayload + 10)
        let text = "\(Self.esc)]1337;File=\(body)\(Self.bel)\(Self.esc)]133;C\(Self.bel)"
        let segments = Self.parse(text, splits: [100, MarkParser.maxPayload + 5])
        #expect(segments.count == 2)
        #expect(segments.first == .output(Self.bytes("\(Self.esc)]1337;File=\(body)\(Self.bel)")))
        #expect(segments.last == .mark(.commandStart))
    }

    @Test func workingDirectoryFromOSC7() {
        #expect(Self.parse("\(Self.esc)]7;file://mac.local/Users/me/My%20Code\(Self.bel)") == [.mark(.workingDirectory("/Users/me/My Code"))])
    }

    @Test func commandLineWithNewlinesAndUnicode() {
        let line = "for f in *.txt; do\n  echo \"$f\" ✓\ndone"
        #expect(Self.parse(Self.commandLine(line)) == [.mark(.commandLine(line))])
    }

    @Test func badBase64IsNotAMark() {
        let text = "\(Self.esc)]6973;windfall;cmd;***\(Self.bel)"
        #expect(Self.parse(text) == [.output(Self.bytes(text))])
    }

    @Test func otherSemanticMarksAreOutput() {
        let text = "\(Self.esc)]133;B\(Self.bel)"
        #expect(Self.parse(text) == [.output(Self.bytes(text))])
    }
}
