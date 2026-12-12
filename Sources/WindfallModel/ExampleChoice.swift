import Foundation
import FoundationModels

/// Roadmap item 21, `HarnessFeatures.exampleChoice` (pre-registered in
/// Evals/experiments/example-choice.md): the model names the example its
/// command adapts before it writes the command.
///
/// With the switch on, an on-device command proposal whose prompt shows n
/// examples, n at least 1, labels them "Example 1:" to "Example n:"
/// (`PromptText.exampleLabel`) and asks for `schema(count: n)`: the
/// `CommandDraft` schema with `basedOnExample` before `command`. Its allowed
/// values are exactly "1" to "n" and "none". The label format, the guide and
/// the allowed values are fixed by the pre-registration.
///
/// The choice changes nothing else: the command is used as generated, and
/// lint, retry, risk and approval never read it. The eval records it in the
/// trace and the case result.
public enum ExampleChoice {
    /// The property's name, first in the schema.
    public static let property = "basedOnExample"
    /// The property's guide.
    public static let guide = "The number of the example the command adapts, or none."
    /// The value for a command that adapts no example.
    public static let none = "none"

    /// `CommandDraft`'s guides, the same text as its `@Guide` attributes.
    /// `commandSchema(choices: nil)` with these encodes exactly as
    /// `CommandDraft.generationSchema` does, which a test checks.
    static let commandGuide = "One zsh command line for macOS. No prose, no backticks, no leading $."
    static let explanationGuide = "One short sentence saying what the command does."

    /// The allowed values for a prompt with `count` labelled examples:
    /// "1" to "count", then "none". Empty when `count` is 0, since such a
    /// prompt asks for no choice.
    public static func values(count: Int) -> [String] {
        guard count > 0 else { return [] }
        return (1...count).map(String.init) + [none]
    }

    /// The schema for a prompt with `count` labelled examples, `count` at least 1.
    static func schema(count: Int) -> GenerationSchema {
        commandSchema(choices: values(count: count))
    }

    /// The `CommandDraft` schema, with `basedOnExample` first when `choices`
    /// is given. Built like the `@Generable` macro builds it, so the title is
    /// "CommandDraft" and `command` and `explanation` keep their guides.
    static func commandSchema(choices: [String]?) -> GenerationSchema {
        var properties: [GenerationSchema.Property] = []
        if let choices {
            properties.append(GenerationSchema.Property(name: property, description: guide, type: String.self, guides: [.anyOf(choices)]))
        }
        properties.append(GenerationSchema.Property(name: "command", description: commandGuide, type: String.self))
        properties.append(GenerationSchema.Property(name: "explanation", description: explanationGuide, type: String.self))
        return GenerationSchema(type: CommandDraft.self, properties: properties)
    }

    /// The JSON form of `schema(count:)`, encoded as
    /// `OnDeviceGenerator.commandSchemaJSON` encodes the usual one, for cache
    /// keys and run fingerprints.
    public static func schemaJSON(count: Int) -> String {
        json(schema(count: count))
    }

    static func json(_ schema: GenerationSchema) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(schema) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    /// The draft in content generated with `schema(count:)`. A command or
    /// explanation that cannot be read throws, as it does for `CommandDraft`.
    /// A choice that cannot be read as a string (missing, null, a number)
    /// leaves `basedOnExample` nil and keeps the command, which is used as
    /// generated. A string is kept as it came, even one outside the allowed values.
    static func draft(from content: GeneratedContent) throws -> RawDraft {
        RawDraft(
            command: try content.value(String.self, forProperty: "command"),
            explanation: try content.value(String.self, forProperty: "explanation"),
            basedOnExample: try? content.value(String.self, forProperty: property)
        )
    }
}
