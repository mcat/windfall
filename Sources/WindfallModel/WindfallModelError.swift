import Foundation

/// Why the on-device model cannot be used right now.
public enum ModelUnavailableReason: String, Sendable, Hashable {
    case deviceNotEligible
    case appleIntelligenceNotEnabled
    case modelNotReady
    case unknown

    /// A short message for the user, with what to do about it.
    public var message: String {
        switch self {
        case .deviceNotEligible:
            "This Mac does not support Apple Intelligence."
        case .appleIntelligenceNotEnabled:
            "Apple Intelligence is off. Turn it on in System Settings > Apple Intelligence & Siri."
        case .modelNotReady:
            "The on-device model is still downloading or getting ready. Try again in a few minutes."
        case .unknown:
            "The on-device model is not available."
        }
    }
}

/// Errors from windfall's model layer, with messages fit to show the user.
public enum WindfallModelError: Error, Sendable, Hashable, LocalizedError {
    /// The on-device model cannot run.
    case modelUnavailable(ModelUnavailableReason)
    /// The prompt did not fit in the model's context window.
    case contextSizeExceeded
    /// The model's safety guardrails blocked the request or the answer.
    case guardrailViolation
    /// The request is in a language the model does not support.
    case unsupportedLanguage
    /// The model declined to answer.
    case refusal
    /// Too many requests; try again later.
    case rateLimited
    /// No remote endpoint is configured, or its URL is invalid.
    case remoteNotConfigured
    /// The remote's baseURL is not https or http; nothing was sent.
    case remoteScheme(String)
    /// The remote server could not be reached.
    case remoteUnreachable(String)
    /// The remote server answered with an HTTP error.
    case remoteHTTP(status: Int, body: String)
    /// Replay found no recorded reply for this request body.
    case remoteReplayMiss(String)
    /// The model's answer could not be read as a command.
    case malformedResponse(String)
    /// Anything else.
    case generic(String)

    public var errorDescription: String? {
        switch self {
        case .modelUnavailable(let reason):
            reason.message
        case .contextSizeExceeded:
            "The request and its context are too long for the on-device model. Try a shorter request."
        case .guardrailViolation:
            "The model's safety filter blocked this request."
        case .unsupportedLanguage:
            "The on-device model does not support this language."
        case .refusal:
            "The model declined to answer this request."
        case .rateLimited:
            "The model is busy. Try again in a moment."
        case .remoteNotConfigured:
            "No remote model is set up. Add a \"remote\" entry to ~/.windfall/config.json."
        case .remoteScheme(let detail):
            detail.prefix(1).uppercased() + detail.dropFirst() + "."
        case .remoteUnreachable(let detail):
            "Could not reach the remote model: \(detail)"
        case .remoteHTTP(let status, let body):
            "The remote model returned HTTP \(status): \(body.prefix(200))"
        case .remoteReplayMiss(let key):
            "No recorded remote answer for this request (key \(key.prefix(12))). Record it first."
        case .malformedResponse(let detail):
            "The model's answer could not be read: \(detail)"
        case .generic(let detail):
            "The model failed: \(detail)"
        }
    }
}
