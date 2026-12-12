import CryptoKit
import Foundation
import Tokenizers

/// The chat template rendered for a fixed system and user message, the way
/// the Core AI executor renders every call: instructions as the system
/// message, the prompt as the user message, with the same template arguments.
///
/// Its hash goes into the stand-in's identity, so cache keys and run
/// fingerprints change when the rendered prompt changes for a reason the
/// export's files do not show, such as a template that prints today's date.
/// It also checks that the template closes the system turn.
public struct TemplateProbe: Sendable {
    static let system = "windfall-probe-system"
    static let user = "windfall-probe-user"

    /// The rendered token ids.
    public let tokens: [Int]
    /// Lowercase hex SHA-256 over the token ids.
    public let sha256: String
    /// Set when the template leaves the system turn open, see `openSystemTurnWarning`.
    public let warning: String?

    public init(tokenizer: any Tokenizer, templateContext: [String: any Sendable]?) throws {
        let messages: [Message] = [["role": "system", "content": Self.system], ["role": "user", "content": Self.user]]
        tokens = try tokenizer.applyChatTemplate(messages: messages, tools: nil, additionalContext: templateContext)
        sha256 = SHA256.hash(data: Data(tokens.map(String.init).joined(separator: ",").utf8)).hex
        let rendered = tokenizer.decode(tokens: tokens, skipSpecialTokens: false)
        warning = Self.segments(rendered).flatMap { between, after in
            func pieces(_ text: Substring) -> [Piece] {
                tokenizer.encode(text: String(text), addSpecialTokens: false).map { id in
                    let text = tokenizer.decode(tokens: [id], skipSpecialTokens: false)
                    return Piece(text: text, special: !text.isEmpty && tokenizer.decode(tokens: [id], skipSpecialTokens: true).isEmpty)
                }
            }
            return Self.openSystemTurnWarning(between: pieces(between), after: pieces(after))
        }
    }

    /// One token of the rendered text.
    struct Piece: Equatable {
        var text: String
        /// A special token such as `<|im_end|>`.
        var special: Bool
    }

    /// The text between the two probe messages and the text after the user's,
    /// or nil when the template drops either message or reorders them.
    static func segments(_ rendered: String) -> (between: Substring, after: Substring)? {
        guard let system = rendered.range(of: Self.system),
              let user = rendered.range(of: Self.user, range: system.upperBound..<rendered.endIndex) else { return nil }
        return (rendered[system.upperBound..<user.lowerBound], rendered[user.upperBound...])
    }

    /// A warning when the system turn is left open.
    ///
    /// A chat template ends each turn with a marker, such as `<|im_end|>`, and
    /// the marker right after the user message shows which one. When special
    /// tokens separate the system message from the user message, the system
    /// message had a turn of its own, and that turn must end with the same
    /// marker. SmolLM3's template, for one, writes it only when tools are
    /// passed, and windfall passes none. A template that puts the system
    /// message inside the first user turn, as Mistral's and Gemma's do, has no
    /// special token in between and is fine.
    static func openSystemTurnWarning(between: [Piece], after: [Piece]) -> String? {
        guard let marker = after.first, marker.special, between.contains(where: \.special) else { return nil }
        guard !between.contains(marker) else { return nil }
        let shown = between.map(\.text).joined().replacingOccurrences(of: "\n", with: "\\n")
        return "the chat template does not end the system turn with \(marker.text), as it ends the user turn, "
            + "so windfall's instructions run into the request (between them: \"\(shown)\"). Fix the export's tokenizer/chat_template.jinja"
    }
}
