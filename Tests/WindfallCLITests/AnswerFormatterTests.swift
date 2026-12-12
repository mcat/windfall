import Testing
@testable import WindfallCLI

@Suite struct AnswerFormatterTests {
    static let commands: Set<String> = ["du", "ls", "npm", "git"]
    static func parse(_ text: String) -> AnswerFormatter.Answer {
        AnswerFormatter.parse(text) { commands.contains($0) }
    }

    @Test func pullsOutTheNextCommand() {
        let answer = Self.parse("Listed 12 files.\nbig.log is the largest.\nNext: du -sh big.log")
        #expect(answer.lines == ["Listed 12 files.", "big.log is the largest."])
        #expect(answer.next == "du -sh big.log")
        #expect(answer.nextAdvice == nil)
    }

    @Test func acceptsBackticksAndADollarSign() {
        #expect(Self.parse("x\nNext: run `npm install express` to add it").next == "npm install express")
        #expect(Self.parse("x\nNext: $ git status").next == "git status")
        #expect(Self.parse("x\n- Next step: ls -la.").next == "ls -la")
        #expect(Self.parse("x\n`git status`").next == "git status")
    }

    @Test func adviceIsNotACommand() {
        let answer = Self.parse("The network is down.\nNext: Check the cable")
        #expect(answer.next == nil)
        #expect(answer.nextAdvice == "Check the cable")
        #expect(Self.parse("x\nNext: unknowncmd --flag").next == nil)
    }

    @Test func fitWrapsAndCapsLines() {
        let long = String(repeating: "word ", count: 40).trimmingCharacters(in: .whitespaces)
        let lines = AnswerFormatter.fit([long, "second", "third"], width: 40, maxLines: 4)
        #expect(lines.count == 4)
        #expect(lines.allSatisfy { $0.count <= 39 })
        #expect(lines.last?.hasSuffix("…") == true)
        #expect(AnswerFormatter.fit(["a", "b"], width: 80, maxLines: 6) == ["a", "b"])
    }

    @Test func clipKeepsOneLine() {
        #expect(AnswerFormatter.clip(String(repeating: "x", count: 100), width: 50).count == 49)
        #expect(AnswerFormatter.clip("short", width: 50) == "short")
    }

    @Test func namesCommandKnowsBuiltinsAndPath() {
        #expect(AnswerFormatter.namesCommand("cd"))
        #expect(AnswerFormatter.namesCommand("ls"))
        #expect(!AnswerFormatter.namesCommand("Check"))
        #expect(!AnswerFormatter.namesCommand("no-such-tool-xyz"))
    }
}
