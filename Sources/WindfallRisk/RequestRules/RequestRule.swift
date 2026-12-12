import Foundation
import WindfallKit

/// One row of the request rule table (roadmap item 17, `requestRules`), in
/// the style of fmc's rules.tsv: a request pattern, a pattern that rules the
/// request out, a command pattern and a pattern that rules the command out,
/// then the message and the fix. When the request matches and the command
/// matches, and neither exception does, the command cannot do what was
/// asked, and the rule reports an error that feeds the retry.
///
/// Request patterns are matched against the lowercased request, command
/// patterns against the command as written, both with NSRegularExpression.
/// A nil pattern matches everything; a nil exception rules nothing out.
/// Rules are written from failure classes and macOS behaviour, never from an
/// eval case, and none may fire on a known-good pair (the recipes and every
/// reference command): `RequestRuleGateTests` checks that.
struct RequestRule: Sendable {
    var id: String
    var request: NSRegularExpression?
    var requestUnless: NSRegularExpression?
    var command: NSRegularExpression?
    var commandUnless: NSRegularExpression?
    var message: String
    var fix: String

    /// Builds a rule. A pattern that does not compile is a programming error,
    /// caught by the table's tests.
    init(
        _ id: String, request: String?, unless requestUnless: String? = nil,
        command: String?, commandUnless: String? = nil, message: String, fix: String
    ) {
        self.id = id
        self.request = request.map(Self.compile)
        self.requestUnless = requestUnless.map(Self.compile)
        self.command = command.map(Self.compile)
        self.commandUnless = commandUnless.map(Self.compile)
        self.message = message
        self.fix = fix
    }

    static func compile(_ pattern: String) -> NSRegularExpression {
        do {
            return try NSRegularExpression(pattern: pattern)
        } catch {
            preconditionFailure("request rule pattern does not compile: \(pattern)")
        }
    }

    /// True when the rule fires. `request` is the request as typed.
    func fires(request: String, command: String) -> Bool {
        let lowered = request.lowercased()
        if let pattern = self.request, !Self.found(pattern, in: lowered) { return false }
        if let pattern = requestUnless, Self.found(pattern, in: lowered) { return false }
        if let pattern = self.command, !Self.found(pattern, in: command) { return false }
        if let pattern = commandUnless, Self.found(pattern, in: command) { return false }
        return true
    }

    /// The error this rule reports.
    var issue: ValidationIssue {
        ValidationIssue(severity: .error, message: message, fixHint: fix)
    }

    static func found(_ regex: NSRegularExpression, in text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}
