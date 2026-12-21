import Foundation

/// What the studio's banner over a greyed-out feature says, and the one thing it offers.
public struct FeatureBannerContent: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        /// The recommended model is downloading: Cancel.
        case cancelDownload(ModelVariant)
        /// Model files on this Mac aren't checked yet (a cancelled check): Check models, which may turn the feature on
        /// without a download.
        case checkModels
        case download(ModelVariant)
        /// The recommended model is marked "Needs account" and no one is signed in: Open Settings (General).
        case signIn
        /// Nothing to offer: an unsupported Mac, or a feature no model does yet.
        case none
    }

    public let message: String
    public let action: Action
    /// The recommended model's download progress, 0…1, while it downloads.
    public let downloadFraction: Double?
    /// Open Settings → Models is offered too (whenever a model would turn the feature on, Sign in included).
    public var offersModelsSettings = true
}

public extension AppServices {
    /// The banner for a feature that can't be used, from the models on this Mac and the chosen tier.
    func banner(for feature: AppFeature, reason: FeatureUnavailableReason) -> FeatureBannerContent {
        guard case let .noModel(recommended) = reason else {
            return FeatureBannerContent(message: StudioState.unavailableMessage(feature, reason: reason, downloadBytes: 0),
                                        action: .none, downloadFraction: nil, offersModelsSettings: false)
        }
        if let fraction = downloads[recommended.id] {
            return FeatureBannerContent(
                message: "Downloading \(recommended.displayName). \(feature.displayName) turns on when it's done.",
                action: .cancelDownload(recommended), downloadFraction: fraction)
        }
        if needsCheck(recommended) {
            return FeatureBannerContent(message: StudioState.uncheckedMessage(feature, model: recommended),
                                        action: .checkModels, downloadFraction: nil)
        }
        if recommended.needsAccount == true, account.isSignedOut {
            return FeatureBannerContent(message: StudioState.signInMessage(feature, model: recommended), action: .signIn,
                                        downloadFraction: nil)
        }
        if hasUncheckedModels {
            return FeatureBannerContent(message: StudioState.otherUncheckedMessage(feature), action: .checkModels,
                                        downloadFraction: nil)
        }
        let message = StudioState.unavailableMessage(feature, reason: reason, downloadBytes: bytesToDownload(recommended),
                                                     forChosenTier: tier != physicalTier)
        return FeatureBannerContent(message: message, action: .download(recommended), downloadFraction: nil)
    }
}
