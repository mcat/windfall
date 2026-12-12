import Foundation

/// The `{"command", "explanation"}` answer a remote model returns.
public struct CommandAnswer: Codable, Sendable, Hashable {
    public var command: String
    public var explanation: String

    public init(command: String, explanation: String) {
        self.command = command
        self.explanation = explanation
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        command = try c.decode(String.self, forKey: .command)
        explanation = try c.decodeIfPresent(String.self, forKey: .explanation) ?? ""
    }
}

/// Forgiving parsing for model output that should be JSON but often is not quite.
public enum LenientJSON {
    /// Parses a command answer from raw model text: strips code fences, finds the
    /// first JSON object that has a `command` string, and decodes it.
    public static func commandAnswer(from text: String) throws -> CommandAnswer {
        let cleaned = stripCodeFences(text)
        var searchStart = cleaned.startIndex
        while let object = firstObject(in: cleaned, from: searchStart) {
            if let data = String(cleaned[object]).data(using: .utf8),
               let answer = try? JSONDecoder().decode(CommandAnswer.self, from: data) {
                return answer
            }
            searchStart = cleaned.index(after: object.lowerBound)
        }
        throw WindfallModelError.malformedResponse("no JSON object with a command in: \(text.prefix(120))")
    }

    /// Removes a surrounding Markdown code fence (```json ... ```), if any.
    public static func stripCodeFences(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let open = trimmed.range(of: "```") else { return trimmed }
        let afterOpen = trimmed[open.upperBound...]
        // Skip a language tag on the opening line.
        let bodyStart = afterOpen.firstIndex(where: \.isNewline).map { afterOpen.index(after: $0) } ?? afterOpen.startIndex
        let body = trimmed[bodyStart...]
        let end = body.range(of: "```")?.lowerBound ?? body.endIndex
        return String(body[..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The range of the first balanced `{...}` at or after `start`, respecting strings and escapes.
    static func firstObject(in text: String, from start: String.Index) -> Range<String.Index>? {
        guard let open = text[start...].firstIndex(of: "{") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var i = open
        while i < text.endIndex {
            let ch = text[i]
            if inString {
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inString = false }
            } else if ch == "\"" {
                inString = true
            } else if ch == "{" {
                depth += 1
            } else if ch == "}" {
                depth -= 1
                if depth == 0 { return open..<text.index(after: i) }
            }
            i = text.index(after: i)
        }
        return nil
    }
}
