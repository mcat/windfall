import Foundation
import Testing
@testable import WindfallCapture

@Suite struct CaptureRecorderTests {
    static let esc = "\u{1B}"
    static let bel = "\u{07}"

    static func command(_ line: String, output: String, status: Int32) -> String {
        "\(esc)]6973;windfall;cmd;\(Data(line.utf8).base64EncodedString())\(bel)\(esc)]133;C\(bel)"
            + output + "\(esc)]133;D;\(status)\(bel)\(esc)]133;A\(bel)% "
    }

    final class Box: @unchecked Sendable { var items: [PendingCapture] = [] }

    @Test func collectsOutputBetweenStartAndEnd() {
        let box = Box()
        let recorder = CaptureRecorder { box.items.append($0) }
        recorder.consume(Array(("\(Self.esc)]133;D;0\(Self.bel)\(Self.esc)]133;A\(Self.bel)% " + Self.command("ls", output: "a\r\nb\r\n", status: 0)).utf8))
        #expect(box.items.count == 1)
        let entry = box.items[0].entry()
        #expect(entry.command == "ls")
        #expect(entry.output == "a\nb")
        #expect(entry.status == 0)
    }

    @Test func anEndWithoutStartIsIgnored() {
        let box = Box()
        let recorder = CaptureRecorder { box.items.append($0) }
        recorder.consume(Array("\(Self.esc)]133;D;1\(Self.bel)\(Self.esc)]133;A\(Self.bel)% ".utf8))
        #expect(box.items.isEmpty)
    }

    @Test func commandsStartingWithASpaceAreNotKept() {
        let box = Box()
        let recorder = CaptureRecorder { box.items.append($0) }
        recorder.consume(Array(Self.command(" cat .env", output: "KEY=1\r\n", status: 0).utf8))
        #expect(box.items.isEmpty)
        recorder.consume(Array(Self.command("ls", output: "x\r\n", status: 0).utf8))
        #expect(box.items.map(\.command) == ["ls"])
    }

    @Test func keepsTheFolderReportedBeforeTheCommand() {
        let box = Box()
        let recorder = CaptureRecorder { box.items.append($0) }
        recorder.consume(Array("\(Self.esc)]7;file://h/Users/me/src\(Self.bel)".utf8))
        recorder.consume(Array(Self.command("cd /tmp", output: "", status: 0).utf8))
        recorder.consume(Array("\(Self.esc)]7;file://h/tmp\(Self.bel)".utf8))
        recorder.consume(Array(Self.command("pwd", output: "/tmp\r\n", status: 0).utf8))
        #expect(box.items.map(\.cwd) == ["/Users/me/src", "/tmp"])
    }

    @Test func bigOutputIsCutKeepingHeadAndTail() {
        let box = Box()
        let recorder = CaptureRecorder(rawLimit: 4096) { box.items.append($0) }
        var output = ""
        for i in 1...20_000 { output += "line \(i)\r\n" }
        recorder.consume(Array(Self.command("seq", output: output, status: 0).utf8))
        let entry = box.items[0].entry()
        #expect(entry.truncated)
        #expect(entry.bytes == output.utf8.count)
        #expect(entry.output.hasPrefix("line 1\nline 2\n"))
        #expect(entry.output.hasSuffix("line 20000"))
        #expect(entry.output.contains("[... output cut ...]"))
        #expect(entry.output.utf8.count <= CaptureEntry.maxOutputBytes)
    }

    @Test func cleanedOutputIsCappedAt64KB() {
        var raw = RawOutput()
        var text = ""
        for i in 1...30_000 { text += "row \(i)\n" }
        raw.append(Array(text.utf8))
        let entry = PendingCapture(command: "x", status: 0, startedAt: Date(), endedAt: Date(), cwd: nil, raw: raw).entry()
        #expect(entry.truncated)
        #expect(entry.output.utf8.count <= CaptureEntry.maxOutputBytes)
        #expect(entry.output.hasPrefix("row 1\n"))
        #expect(entry.output.hasSuffix("row 30000"))
        #expect(entry.output.contains("lines cut ...]"))
        #expect(entry.cwd == CaptureEntry.unknownFolder)
    }
}

@Suite struct HeadTailTests {
    @Test func shortTextIsUnchanged() {
        #expect(HeadTailText.cap("a\nb", maxBytes: 100) == ("a\nb", false))
    }

    @Test func keepsWholeLinesFromBothEnds() {
        let text = (1...100).map { "line \($0)" }.joined(separator: "\n")
        let (capped, cut) = HeadTailText.cap(text, maxBytes: 200)
        #expect(cut)
        #expect(capped.utf8.count <= 200)
        #expect(capped.hasPrefix("line 1\n"))
        #expect(capped.hasSuffix("line 100"))
        let lines = capped.split(separator: "\n")
        let marker = lines.first { $0.hasPrefix("[...") }
        let kept = lines.count - 1
        #expect(marker == "[... \(100 - kept) lines cut ...]")
    }

    @Test func oneHugeLineKeepsCharacters() {
        let (capped, cut) = HeadTailText.cap(String(repeating: "ü", count: 1000), maxBytes: 300)
        #expect(cut)
        #expect(capped.utf8.count <= 300)
        #expect(!capped.contains("\u{FFFD}"))
    }

    @Test func rawOutputKeepsTheEnds() {
        var raw = RawOutput(limit: 4)
        raw.append(Array("abcdefghijklmnop".utf8))
        raw.append(Array("qrstuvwxyz".utf8))
        #expect(raw.head == Array("abcd".utf8))
        #expect(raw.tail == Array("wxyz".utf8))
        #expect(raw.total == 26)
        #expect(raw.cut)
    }
}

/// Inside windfall shell, only marks that carry the session's token count:
/// marks in a command's output (a replayed recording, a remote shell) are output.
@Suite struct MarkTokenTests {
    static let esc = "\u{1B}"
    static let bel = "\u{07}"
    static let token = "0123abcd"

    /// The marks windfall.zsh writes for one command, with `tag` after each.
    static func command(_ line: String, output: String, status: Int32, tag: String = ";wf=\(token)") -> String {
        "\(esc)]6973;windfall;cmd;\(Data(line.utf8).base64EncodedString())\(tag)\(bel)\(esc)]133;C\(tag)\(bel)"
            + output + "\(esc)]133;D;\(status)\(tag)\(bel)\(esc)]133;A\(tag)\(bel)% "
    }

    final class Box: @unchecked Sendable { var items: [PendingCapture] = [] }

    @Test func marksWithTheTokenAreRead() {
        #expect(ShellMark.parse(payload: Array("133;C;wf=\(Self.token)".utf8), token: Self.token) == .commandStart)
        #expect(ShellMark.parse(payload: Array("133;D;2;wf=\(Self.token)".utf8), token: Self.token) == .commandEnd(status: 2))
        #expect(ShellMark.parse(payload: Array("133;A;wf=\(Self.token)".utf8), token: Self.token) == .promptStart)
        let line = "6973;windfall;cmd;\(Data("ls -la".utf8).base64EncodedString());wf=\(Self.token)"
        #expect(ShellMark.parse(payload: Array(line.utf8), token: Self.token) == .commandLine("ls -la"))
        // Without a token to check, the field is dropped.
        #expect(ShellMark.parse(payload: Array("133;D;0;wf=x".utf8)) == .commandEnd(status: 0))
    }

    @Test func marksWithoutTheTokenAreOutput() {
        for payload in ["133;C", "133;D;0", "133;A", "133;C;wf=other", "6973;windfall;cmd;bHM="] {
            #expect(ShellMark.parse(payload: Array(payload.utf8), token: Self.token) == nil, "\(payload)")
        }
        var parser = MarkParser(token: Self.token)
        let forged = "\(Self.esc)]133;C\(Self.bel)x\(Self.esc)]133;D;0\(Self.bel)"
        #expect(parser.feed(Array(forged.utf8)) == [.output(Array(forged.utf8))])
    }

    @Test func forgedMarksInOutputNeitherSplitNorFloodTheCapture() {
        let box = Box()
        let recorder = CaptureRecorder(token: Self.token) { box.items.append($0) }
        let forged = String(repeating: "\(Self.esc)]133;C\(Self.bel)line\r\n\(Self.esc)]133;D;0\(Self.bel)", count: 2000)
        recorder.consume(Array(Self.command("cat recording.txt", output: forged + "real end\r\n", status: 0).utf8))
        #expect(box.items.count == 1)
        #expect(box.items.first?.command == "cat recording.txt")
        #expect(box.items.first?.entry().output.hasSuffix("real end") == true)
    }

    @Test func aFolderReportedWhileACommandRunsIsIgnored() {
        let box = Box()
        let recorder = CaptureRecorder(token: Self.token) { box.items.append($0) }
        recorder.consume(Array("\(Self.esc)]7;file://h/Users/me/src\(Self.bel)".utf8))
        // ssh to a host whose shell reports its own folder.
        recorder.consume(Array(Self.command("ssh box", output: "\(Self.esc)]7;file://box/root\(Self.bel)hi\r\n", status: 0).utf8))
        #expect(box.items.map(\.cwd) == ["/Users/me/src"])
    }

    @Test func theShellGetsTheToken() {
        let env = ShellLauncher.childEnvironment(["PATH": "/bin"], session: "1-a", token: Self.token)
        #expect(env[ShellLauncher.tokenKey] == Self.token)
        #expect(ShellMark.newToken().count == 32)
        #expect(ShellMark.newToken() != ShellMark.newToken())
    }
}
