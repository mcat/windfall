import Foundation
import Testing
@testable import WindfallCapture

/// zsh's PROMPT_SP output lands before the end mark; it must not hide the last line.
@Suite struct PromptFillerTests {
    static let mark = "\u{1B}[1m\u{1B}[7m%\u{1B}[27m\u{1B}[1m\u{1B}[0m"
    static func filler(columns: Int = 80, mark: String = PromptFillerTests.mark, width: Int = 1) -> String {
        mark + String(repeating: " ", count: columns - width - 1) + "\r" + String(repeating: " ", count: width) + "\r"
    }

    @Test func keepsALastLineWithoutNewline() {
        let raw = Array(("no newline at end" + Self.filler()).utf8)
        #expect(OutputCleaner.clean(PromptFiller.strip(raw)) == "no newline at end")
    }

    @Test func removesTheFillerAfterANewline() {
        let raw = Array(("hi\r\n" + Self.filler()).utf8)
        #expect(PromptFiller.strip(raw) == Array("hi\r\n".utf8))
    }

    @Test func handlesACustomOrEmptyMark() {
        #expect(PromptFiller.strip(Array(("x" + Self.filler(mark: "<<", width: 2)).utf8)) == Array("x".utf8))
        #expect(PromptFiller.strip(Array(("x" + Self.filler(mark: "", width: 0)).utf8)) == Array("x".utf8))
        #expect(PromptFiller.strip(Array(("x" + Self.filler(mark: "⏎", width: 1)).utf8)) == Array("x".utf8))
    }

    @Test func leavesOtherOutputAlone() {
        for text in ["plain\r\n", "progress 10%\r", "a\rb\r", "   \r", ""] {
            #expect(PromptFiller.strip(Array(text.utf8)) == Array(text.utf8), "\(text.debugDescription)")
        }
    }

    @Test func recorderKeepsTheLastLine() {
        final class Box: @unchecked Sendable { var entry: CaptureEntry? }
        let box = Box()
        let recorder = CaptureRecorder { box.entry = $0.entry() }
        let esc = "\u{1B}", bel = "\u{07}"
        recorder.consume(Array("\(esc)]133;C\(bel)partial line\(Self.filler())\(esc)]133;D;0\(bel)".utf8))
        #expect(box.entry?.output == "partial line")
    }

    @Test func aSecondStartRestartsTheOutput() {
        final class Box: @unchecked Sendable { var items: [PendingCapture] = [] }
        let box = Box()
        let recorder = CaptureRecorder { box.items.append($0) }
        let esc = "\u{1B}", bel = "\u{07}"
        let cmd = { (line: String) in "\(esc)]6973;windfall;cmd;\(Data(line.utf8).base64EncodedString())\(bel)" }
        recorder.consume(Array("\(cmd("wf list files"))\(esc)]133;C\(bel)panel text\r\n\(cmd("ls -1"))\(esc)]133;C\(bel)a\r\nb\r\n\(esc)]133;D;0\(bel)".utf8))
        #expect(box.items.count == 1)
        #expect(box.items.first?.command == "ls -1")
        #expect(box.items.first?.entry().output == "a\nb")
    }
}
