import Foundation
import FoundationModels

extension WindfallModelError {
    /// Maps a FoundationModels error to a user-facing one.
    static func from(_ error: any Error) -> WindfallModelError {
        if let own = error as? WindfallModelError { return own }
        if let lm = error as? LanguageModelError {
            switch lm {
            case .contextSizeExceeded: return .contextSizeExceeded
            case .guardrailViolation: return .guardrailViolation
            case .unsupportedLanguageOrLocale: return .unsupportedLanguage
            case .refusal: return .refusal
            case .rateLimited: return .rateLimited
            default: return .generic(lm.localizedDescription)
            }
        }
        if let sys = error as? SystemLanguageModel.Error {
            switch sys {
            case .assetsUnavailable: return .modelUnavailable(.modelNotReady)
            @unknown default: return .generic(sys.localizedDescription)
            }
        }
        return .generic(error.localizedDescription)
    }
}
