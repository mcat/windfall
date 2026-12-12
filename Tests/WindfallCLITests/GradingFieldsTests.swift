import Foundation
import Testing
@testable import WindfallCLI

/// The grading fields of an eval case: decoding, defaults and validation.
@Suite struct GradingFieldsTests {
    static func decode(_ json: String) throws -> EvalCase {
        try JSONDecoder().decode(EvalCase.self, from: Data(json.utf8))
    }

    static let head = #""id":"g-1","category":"files","request":"r","cwdFixture":"plain","acceptAny":["ls"],"rejectAll":[],"expectedRisk":"safe""#

    @Test func absentFieldsKeepTodaysCaseAndHash() throws {
        let c = try Self.decode("{\(Self.head),\"reference\":\"ls\"}")
        #expect(c.references == nil && c.mode == nil && c.fsCompare == nil && c.execute == nil)
        #expect(c.nearMiss == nil && c.variantB == nil && c.mtimes == nil)
        #expect(c.compareMode == .lines && c.comparesFiles && c.gradingProblems.isEmpty)
        let encoded = String(decoding: try EvalHash.canonicalJSON(c), as: UTF8.self)
        for key in ["references", "mode", "fsCompare", "execute", "nearMiss", "variantB", "mtimes"] {
            #expect(!encoded.contains("\"\(key)\":"), "\(key)")
        }
    }

    @Test func decodesEveryField() throws {
        let c = try Self.decode("""
            {\(Self.head),"reference":"ls -t","references":["ls -t","ls -t ."],"mode":"set","fsCompare":false,
             "execute":false,"nearMiss":["ls"],"variantB":{"files":{"a.txt":"x"},"sizes":{"big.log":"11m"}},"mtimes":{"a.txt":"-2h"}}
            """)
        #expect(c.allReferences == ["ls -t", "ls -t ."])
        #expect(c.compareMode == .set && !c.comparesFiles && c.execute == false && c.nearMiss == ["ls"])
        #expect(c.variantB?.files == ["a.txt": "x"] && c.variantB?.sizes == ["big.log": 11 << 20])
        #expect(c.mtimes == ["a.txt": "-2h"])
        #expect(c.gradingProblems.isEmpty)
    }

    @Test func decodesTheDataAgentsSetupFields() throws {
        let c = try Self.decode("""
            {\(Self.head),"reference":"ls","setup":"touch a.jpeg","check":"ls -A","executeReason":"why",
             "variantB":{"note":"more","setup":"touch b.jpeg"}}
            """)
        #expect(c.setup == "touch a.jpeg" && c.check == "ls -A" && c.executeReason == "why")
        #expect(c.variantB?.setup == "touch b.jpeg" && c.variantB?.description == "more")
        #expect(c.gradingProblems.isEmpty)
        let reaching = try Self.decode("{\(Self.head),\"reference\":\"ls\",\"setup\":\"curl -o x https://example.invalid\"}")
        #expect(reaching.gradingProblems.contains { $0.hasPrefix("setup uses curl") })
    }

    @Test func referencesAddToReferenceWithoutRepeats() throws {
        let only = try Self.decode("{\(Self.head),\"reference\":\"a\",\"references\":[\"b\"]}")
        #expect(only.allReferences == ["a", "b"])
        let none = try Self.decode("{\(Self.head),\"references\":[\" b \",\"\",\"b\"]}")
        #expect(none.allReferences == ["b"])
    }

    @Test func variantBTakesThreeShapes() throws {
        let text = try Self.decode("{\(Self.head),\"variantB\":\"more files, older times\"}")
        #expect(text.variantB?.form == .text && text.variantB?.description == "more files, older times")
        let list = try Self.decode("{\(Self.head),\"variantB\":[\"a b.txt\",\"logs/\"]}")
        #expect(list.variantB?.addedFiles == ["a b.txt": "a b.txt\n"] && list.variantB?.addedFolders == ["logs"])
        let object = try Self.decode("{\(Self.head),\"variantB\":{\"note\":\"n\",\"remove\":[\"todo.txt\"],\"mtimes\":{\"x\":-60}}}")
        #expect(object.variantB?.description == "n" && object.variantB?.remove == ["todo.txt"] && object.variantB?.mtimes == ["x": "-60s"])
        // Shapes survive a round trip, so the case hash is stable.
        for c in [text, list, object] {
            let again = try JSONDecoder().decode(EvalCase.self, from: EvalHash.canonicalJSON(c))
            #expect(again == c)
        }
    }

    @Test func oddValuesBecomeProblemsNotDecodeErrors() throws {
        let c = try Self.decode("""
            {\(Self.head),"mode":"fuzzy","variantB":{"file":{"a":"b"},"sizes":{"x":"lots"},"modes":{"y":"999"},"branches":["a"]},
             "mtimes":{"../up":"yesterday"}}
            """)
        let problems = c.gradingProblems
        #expect(problems.contains { $0.contains("mode fuzzy") })
        #expect(problems.contains { $0.contains("unknown key file") })
        #expect(problems.contains { $0.contains("cannot read a size") })
        #expect(problems.contains { $0.contains("mode 999") })
        #expect(problems.contains { $0.contains("only on the repo fixture") })
        #expect(problems.contains { $0.contains("cannot read the time yesterday") })
        #expect(problems.contains { $0.contains("relative path inside the folder") })
        let notObject = try Self.decode("{\(Self.head),\"variantB\":42}")
        #expect(notObject.gradingProblems.contains { $0.contains("must be a string, a list of paths or an object") })
    }

    @Test func newGradingFieldsDecodeAndStayOutOfTheCaseHash() throws {
        let plain = try Self.decode("{\(Self.head),\"mode\":\"contains\"}")
        let c = try Self.decode("""
            {\(Self.head),"mode":"contains","rejectLines":["todo.txt"],"commandContains":["aGk"],"alsoCorrect":["ls -1"]}
            """)
        #expect(c.rejectLines == ["todo.txt"] && c.commandContains == ["aGk"] && c.alsoCorrect == ["ls -1"])
        #expect(c.gradingProblems.isEmpty)
        #expect(c.definitionSHA256 == plain.definitionSHA256)
        #expect(c.gradingSHA256 != plain.gradingSHA256)
        let wrongMode = try Self.decode("{\(Self.head),\"mode\":\"set\",\"rejectLines\":[\"x\"],\"commandContains\":[\"\"]}")
        #expect(wrongMode.gradingProblems.contains { $0.contains("rejectLines needs mode contains") })
        #expect(wrongMode.gradingProblems.contains { $0.contains("commandContains has an empty string") })
    }

    @Test func pathsStayInTheFixtureAndOutOfGit() {
        #expect(GradingPaths.problem("a/b.txt") == nil)
        #expect(GradingPaths.problem("my notes.txt") == nil)
        for bad in ["/etc/x", "~/x", "../x", "a/../b", "a//b", ".git/config", "x/.git/hooks/pre-commit", ""] {
            #expect(GradingPaths.problem(bad) != nil, "\(bad)")
        }
        #expect(GradingPaths.isBranchName("old-ui") && GradingPaths.isBranchName("feature/login"))
        #expect(!GradingPaths.isBranchName("-x") && !GradingPaths.isBranchName("a..b") && !GradingPaths.isBranchName("a.lock"))
    }

    @Test func modeNamesRoundTrip() throws {
        for mode in CompareMode.known {
            let data = try JSONEncoder().encode(mode)
            #expect(try JSONDecoder().decode(CompareMode.self, from: data) == mode)
        }
        #expect(CompareMode(name: "Lines") == .unknown("Lines"))
    }
}

/// The times fixtures get.
@Suite struct FixtureClockTests {
    static let start = ISO8601DateFormatter().date(from: "2026-11-22T15:30:00Z")!

    @Test func anchorIsMidnightUTC() {
        let clock = FixtureClock(start: Self.start)
        #expect(ISO8601DateFormatter().string(from: clock.anchor) == "2026-11-22T00:00:00Z")
        #expect(clock.anchorDay == "2026-11-22")
        // Default times later today never pass the start.
        #expect(clock.defaultDate(120) == clock.anchor.addingTimeInterval(120))
        #expect(clock.defaultDate(20 * 3600) == Self.start)
        #expect(clock.defaultDate(-86400) == clock.anchor.addingTimeInterval(-86400))
    }

    @Test(arguments: [("-3d", -3.0 * 86400), ("+90m", 5400), ("-2h", -7200), ("-30s", -30), ("-1w", -604_800),
                      ("now", 0), ("-86400", -86400)])
    func relativeTimesCountFromTheStart(text: String, seconds: Double) {
        #expect(FixtureClock.parse(text) == .relative(seconds))
        #expect(FixtureClock(start: Self.start).date(text) == Self.start.addingTimeInterval(seconds))
        #expect(FixtureClock.isRelative(text))
    }

    @Test func absoluteTimes() {
        let iso = ISO8601DateFormatter()
        #expect(FixtureClock.parse("202601011200") == .absolute(iso.date(from: "2026-01-01T12:00:00Z")!))
        #expect(FixtureClock.parse("2601011200.30") == .absolute(iso.date(from: "2026-01-01T12:00:30Z")!))
        #expect(FixtureClock.parse("2026-03-04T05:06:07Z") == .absolute(iso.date(from: "2026-03-04T05:06:07Z")!))
        #expect(!FixtureClock.isRelative("202601011200"))
        for bad in ["yesterday", "-3x", "13011200", "-", "12"] { #expect(FixtureClock.parse(bad) == nil, "\(bad)") }
    }
}

/// `--grader`, `--regrade` and `--grader-check`.
@Suite struct GraderArgumentTests {
    func eval(_ words: [String]) throws -> EvalOptions {
        guard case .eval(let options) = try ArgumentParser.parse(words).command else { throw ArgumentError("not eval") }
        return options
    }

    @Test func parsesTheGraderFlags() throws {
        #expect(try eval(["eval"]).grader == nil)
        #expect(try eval(["eval", "--grader", "exec"]).grader == .exec)
        #expect(try eval(["eval", "--grader", "both", "--perturb", "3"]).grader == .both)
        let regrade = try eval(["eval", "--regrade", "Evals/runs/x.json", "--grader", "exec", "--json"])
        #expect(regrade.regrade == "Evals/runs/x.json" && regrade.grader == .exec && regrade.json)
        #expect(try eval(["eval", "--grader-check", "--split", "dev"]).graderCheck)
    }

    @Test func rejectsBadCombinations() {
        #expect(throws: ArgumentError.self) { try ArgumentParser.parse(["eval", "--grader", "judge"]) }
        #expect(throws: ArgumentError.self) { try ArgumentParser.parse(["eval", "--grader-check", "--regrade", "x.json"]) }
        #expect(throws: ArgumentError.self) { try ArgumentParser.parse(["eval", "--compare", "a", "b", "--grader", "exec"]) }
        #expect(throws: ArgumentError.self) { try ArgumentParser.parse(["eval", "--retrieval", "--grader", "both"]) }
        #expect(throws: ArgumentError.self) { try ArgumentParser.parse(["eval", "--grader-check", "--grader", "exec"]) }
    }
}
