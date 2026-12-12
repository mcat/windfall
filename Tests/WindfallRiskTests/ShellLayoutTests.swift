import Foundation
import Testing
@testable import WindfallRisk

/// The parser's record of where each word and redirection is in the text
/// (`CommandLayout`), which `PipedInputRepairer` edits by. It is kept apart
/// from the commands, so parsing gives the same commands as before.
@Suite("Shell layout")
struct ShellLayoutTests {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static let handWritten = [
        "sort -f < inbox.txt | head -n 2 > out.txt 2>&1",
        "< inbox.txt sort -f",
        "cat 0<inbox.txt &> all.txt",
        "grep -c 'a b' \"c d\" $'e\\tf' g\\ h",
        "[[ -f inbox.txt && a < b ]] && echo yes",
        "f() { echo hi; }; f",
        "sort -g <<END | head -n 1\n31\n4\nEND\necho done",
        "cat <<A; cat <<-'B'\na\nA\n\tb\n\tB\n",
        "sort -g <<< '31 4 17'",
        "diff <(sort a.txt) <(sort b.txt)",
        "echo \"$(ls -1 | wc -w)\" `date` ${HOME}",
        "while read -r line; do echo \"$line\"; done < inbox.txt",
        "ls >",
        "for f in *.log; do wc -w \"$f\"; done",
    ]

    /// Every recipe command of the library, and the commands above.
    static func commands() throws -> [String] {
        let folder = root.appending(path: "Sources/WindfallRecall/Recipes", directoryHint: .isDirectory)
        var out = handWritten
        for file in try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() where file.hasSuffix(".json") {
            let data = try Data(contentsOf: folder.appending(path: file))
            let recipes = try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
            out += recipes.compactMap { $0["command"] as? String }
        }
        return out
    }

    @Test func everyWordAndRedirectionIsWhereTheLayoutSays() throws {
        let commands = try Self.commands()
        #expect(commands.count > 400)
        var wrong: [String] = []
        for text in commands {
            let script = ShellParser.parse(text)
            let chars = ShellLexer.codePoints(text)
            guard script.layouts.count == script.pipelines.count else {
                wrong.append("pipelines: \(text)")
                continue
            }
            for (pipeline, layouts) in zip(script.pipelines, script.layouts) {
                guard pipeline.commands.count == layouts.count else {
                    wrong.append("commands: \(text)")
                    continue
                }
                for (command, layout) in zip(pipeline.commands, layouts) {
                    guard command.words.count == layout.words.count, command.redirections.count == layout.redirections.count else {
                        wrong.append("parts: \(text)")
                        continue
                    }
                    for (word, range) in zip(command.words, layout.words) {
                        // A word's text, lexed alone, is that word.
                        let lexed = ShellLexer.lex(String(chars[range])).tokens
                        let same = lexed == [.word(word)] || (lexed == [.redirect(word.text)] && !word.isQuoted)
                        if !same { wrong.append("word \(word.text): \(text)") }
                    }
                    for (redirection, layout) in zip(command.redirections, layout.redirections) {
                        let op = String(chars[layout.op])
                        if op != redirection.op { wrong.append("op \(op): \(text)") }
                        if let target = layout.target {
                            let lexed = ShellLexer.lex(String(chars[target])).tokens
                            if lexed.count != 1 || lexed.first.flatMap(Self.wordText) != redirection.target {
                                wrong.append("target \(redirection.target): \(text)")
                            }
                        } else if !redirection.target.isEmpty {
                            wrong.append("no target: \(text)")
                        }
                        if let body = layout.body, let expected = redirection.body, !String(chars[body]).hasPrefix(expected) {
                            wrong.append("body: \(text)")
                        }
                    }
                }
            }
        }
        #expect(wrong.isEmpty)
    }

    static func wordText(_ token: ShellToken) -> String? {
        if case .word(let word) = token { return word.text }
        return nil
    }

    @Test func hereDocumentBodiesAreWhereTheLayoutSays() throws {
        let text = "cat <<A; cat <<-'B'\na\nA\n\tb\n\tB\nnext"
        let script = ShellParser.parse(text)
        let chars = ShellLexer.codePoints(text)
        let bodies = script.layouts.flatMap { $0.flatMap(\.redirections) }.compactMap(\.body).map { String(chars[$0]) }
        #expect(bodies == ["a\nA\n", "\tb\n\tB\n"])
    }

    @Test func layoutsDoNotChangeTheCommands() {
        let script = ShellParser.parse("sort -f < inbox.txt | head")
        #expect(script.pipelines == [Pipeline(commands: [
            SimpleCommand(words: [ShellWord(text: "sort"), ShellWord(text: "-f")],
                          redirections: [Redirection(op: "<", target: "inbox.txt")]),
            SimpleCommand(words: [ShellWord(text: "head")]),
        ])])
    }
}
