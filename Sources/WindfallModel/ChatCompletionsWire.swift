import Foundation

/// Request and response shapes for an OpenAI-style Chat Completions API.
enum ChatWire {
    struct Message: Codable, Sendable, Hashable {
        var role: String
        var content: String
    }

    struct Request: Encodable, Sendable {
        var model: String
        var messages: [Message]
        /// Nil omits the field, so the server default applies. The default
        /// remote profile sends 0, as before.
        var temperature: Double?
        var maxTokens: Int?
        /// Omitted unless a per-backend profile sets them.
        var topP: Double?
        var seed: UInt64?
        var responseFormat: ResponseFormat?
        /// Always false: windfall reads one JSON reply. Sent explicitly because
        /// `fm serve` streams Server-Sent Events when the field is missing,
        /// unlike OpenAI, where it defaults to false.
        var stream = false

        enum CodingKeys: String, CodingKey {
            case model, messages, temperature, stream, seed
            case maxTokens = "max_tokens"
            case topP = "top_p"
            case responseFormat = "response_format"
        }
    }

    struct ResponseFormat: Encodable, Sendable {
        var type = "json_schema"
        var jsonSchema = JSONSchemaSpec()

        enum CodingKeys: String, CodingKey {
            case type
            case jsonSchema = "json_schema"
        }
    }

    struct JSONSchemaSpec: Encodable, Sendable {
        var name = "command_proposal"
        var strict = true
        var schema = Schema()
    }

    struct Schema: Encodable, Sendable {
        struct Property: Encodable, Sendable {
            var type = "string"
            var description: String
        }

        var type = "object"
        var properties: [String: Property] = [
            "command": Property(description: "One zsh command line for macOS."),
            "explanation": Property(description: "One short sentence saying what the command does."),
        ]
        var required = ["command", "explanation"]
        var additionalProperties = false
    }

    struct Response: Decodable, Sendable {
        struct Choice: Decodable, Sendable {
            struct ReplyMessage: Decodable, Sendable {
                var content: String?
            }
            var message: ReplyMessage
        }
        var choices: [Choice]
    }
}
