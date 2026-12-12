import Foundation

/// The few non-ASCII characters windfall prints (an ellipsis, an arrow, a
/// middle dot, the spinner), with ASCII stand-ins for a locale that is not
/// UTF-8. Under `LANG=C`, zsh shows the UTF-8 bytes of a note as junk.
public enum Glyphs {
    /// True when the locale's character set is UTF-8: the first of LC_ALL,
    /// LC_CTYPE and LANG that is set names it. With none set, as in many
    /// tool runners, it counts as UTF-8, the macOS default.
    public static func unicode(environment: [String: String]) -> Bool {
        let locale = ["LC_ALL", "LC_CTYPE", "LANG"].lazy.compactMap { environment[$0] }.first { !$0.isEmpty }
        guard let locale else { return true }
        let lowered = locale.lowercased()
        return lowered.contains("utf-8") || lowered.contains("utf8")
    }

    /// For this process, read once.
    public static let unicode = unicode(environment: ProcessInfo.processInfo.environment)

    public static var ellipsis: String { unicode ? "…" : "..." }
    public static var arrow: String { unicode ? "→" : "->" }
    public static var dot: String { unicode ? "·" : "-" }
    static var spinnerFrames: [String] {
        unicode ? ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"] : ["|", "/", "-", "\\"]
    }
}
