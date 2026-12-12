import Foundation
import FoundationModels

/// Whether the on-device model can be used, for `wf doctor` and for early checks.
public enum ModelStatus: Sendable, Hashable {
    /// `variant` is the system's display name for the model it chose for
    /// this Mac, e.g. "AFM 3 Core". Apps cannot pick the variant.
    case available(contextSize: Int, variant: String)
    case unavailable(ModelUnavailableReason)

    public var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    /// One line for the user.
    public var summary: String {
        switch self {
        case .available(let size, let variant): "On-device model \(variant) is ready (context \(size) tokens)."
        case .unavailable(let reason): reason.message
        }
    }
}

extension OnDeviceGenerator {
    /// Checks `SystemLanguageModel.default` without starting a session.
    public static func status() -> ModelStatus {
        let model = SystemLanguageModel.default
        switch model.availability {
        case .available:
            return .available(contextSize: model.contextSize, variant: model.variant.displayName)
        case .unavailable(let reason):
            return .unavailable(ModelUnavailableReason(reason))
        }
    }
}

extension ModelUnavailableReason {
    init(_ reason: SystemLanguageModel.Availability.UnavailableReason) {
        switch reason {
        case .deviceNotEligible: self = .deviceNotEligible
        case .appleIntelligenceNotEnabled: self = .appleIntelligenceNotEnabled
        case .modelNotReady: self = .modelNotReady
        @unknown default: self = .unknown
        }
    }
}
