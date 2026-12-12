import Foundation

/// How many tokens instructions plus prompt may use, given the model's context window.
///
/// AFM 3 Core reports 4096 tokens on M1 and M2 Macs. AFM 3 Core Advanced
/// (M3 and later on macOS 27) reports 8192. Apple says the window can also
/// change within one variant, so windfall reads it on every call instead of
/// assuming either number.
public enum PromptBudget {
    /// Tokens kept free for everything that is not instructions or prompt.
    ///
    /// Measured on AFM 3 Core (macOS 27.2): the CommandDraft schema costs 96
    /// tokens and session framing about 46. Responses are capped at 300
    /// tokens. The rest is margin. 4096 minus this gives 2800, the budget the
    /// eval was tuned with, so behaviour on a 4K model does not change.
    public static let reserved = 1296

    /// The window to assume when the model reports one too small to use.
    /// `contextSize` can read 0 for a while after a cold start. 4096 is the
    /// smallest window Apple documents for any AFM 3 model.
    public static let fallbackContextSize = 4096

    /// Instructions plus prompt budget for a model with this context window.
    public static func forContextSize(_ contextSize: Int) -> Int {
        let window = contextSize >= fallbackContextSize ? contextSize : fallbackContextSize
        return window - reserved
    }
}
