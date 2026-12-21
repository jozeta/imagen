import Foundation

/// Why a model's last download failed, and what the window offers for it (Open model page, Settings → General).
public extension AppServices {
    /// Why the model's last download failed, if it did.
    func downloadFailure(for variant: ModelVariant) -> String? {
        downloadFailures[variant.id]
    }

    /// The model's last download was refused for the token (not accepted, or unreadable): offer Settings → General.
    func needsSignInAgain(for variant: ModelVariant) -> Bool {
        signInAgain.contains(variant.id)
    }

    /// The model's Hugging Face page when its last download was refused for its terms (Open model page).
    func modelPage(for variant: ModelVariant) -> URL? {
        modelPages[variant.id]
    }
}
