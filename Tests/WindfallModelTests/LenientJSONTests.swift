import Testing
@testable import WindfallModel

@Suite struct LenientJSONTests {
    @Test func plainObject() throws {
        let a = try LenientJSON.commandAnswer(from: #"{"command":"ls -la","explanation":"Lists files."}"#)
        #expect(a == CommandAnswer(command: "ls -la", explanation: "Lists files."))
    }

    @Test func codeFenceWithLanguageTag() throws {
        let text = """
            ```json
            {"command": "git reset --soft HEAD~1", "explanation": "Undo the last commit, keep changes."}
            ```
            """
        #expect(try LenientJSON.commandAnswer(from: text).command == "git reset --soft HEAD~1")
    }

    @Test func proseAroundObject() throws {
        let text = #"Sure! Here you go: {"command": "lsof -i :3000", "explanation": "x"} Hope that helps."#
        #expect(try LenientJSON.commandAnswer(from: text).command == "lsof -i :3000")
    }

    @Test func bracesInsideStrings() throws {
        let text = #"{"command": "awk '{print $1}' f | sed 's/\"//g'", "explanation": "Prints {first} column."}"#
        let a = try LenientJSON.commandAnswer(from: text)
        #expect(a.command == #"awk '{print $1}' f | sed 's/"//g'"#)
        #expect(a.explanation == "Prints {first} column.")
    }

    @Test func skipsObjectsWithoutCommand() throws {
        let text = #"{"note": "thinking"} then {"command": "pwd"}"#
        let a = try LenientJSON.commandAnswer(from: text)
        #expect(a.command == "pwd")
        #expect(a.explanation == "")
    }

    @Test func nestedObjectIsSkippedToOuter() throws {
        let text = #"{"command": "echo hi", "explanation": "e", "meta": {"k": 1}}"#
        #expect(try LenientJSON.commandAnswer(from: text).command == "echo hi")
    }

    @Test func failsWithoutJSON() {
        #expect(throws: WindfallModelError.self) { try LenientJSON.commandAnswer(from: "ls -la") }
        #expect(throws: WindfallModelError.self) { try LenientJSON.commandAnswer(from: #"{"command": "unterminated"#) }
    }
}
