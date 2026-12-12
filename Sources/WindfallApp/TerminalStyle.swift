import Darwin

/// ANSI styling for stderr output. Disabled when NO_COLOR is set or stderr is not a terminal.
public struct TerminalStyle: Sendable {
    public var enabled: Bool

    public init(enabled: Bool) {
        self.enabled = enabled
    }

    /// Styling on when stderr is a terminal and NO_COLOR is unset or empty.
    public static func detect(environment: [String: String]) -> TerminalStyle {
        let noColor = environment["NO_COLOR"].map { !$0.isEmpty } ?? false
        return TerminalStyle(enabled: !noColor && isatty(STDERR_FILENO) != 0)
    }

    public func bold(_ s: String) -> String { wrap(s, "1") }
    public func dim(_ s: String) -> String { wrap(s, "2") }
    public func cyan(_ s: String) -> String { wrap(s, "36") }
    public func green(_ s: String) -> String { wrap(s, "32") }
    public func yellow(_ s: String) -> String { wrap(s, "33") }
    public func red(_ s: String) -> String { wrap(s, "31") }
    /// Bold text on a colored background, for badges.
    public func badge(_ s: String, background: Int) -> String { wrap(" \(s) ", "1;97;\(background)") }

    private func wrap(_ s: String, _ code: String) -> String {
        enabled ? "\u{1B}[\(code)m\(s)\u{1B}[0m" : s
    }
}
