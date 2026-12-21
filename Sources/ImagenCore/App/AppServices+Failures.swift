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

extension AppServices {
    /// Records why a download ended, if it failed: the message, and what to offer (the model page for its terms,
    /// Settings → General to sign in again). A refusal of a token older than the stored one asks nothing.
    func record(_ failure: Error?, of variant: ModelVariant, read: TokenRead?) {
        switch failure {
        case nil, DownloadError.cancelled?, is CancellationError:
            break
        case let error as SettingsError:
            downloadFailures[variant.id] = StudioState.message(for: error)
            if error == .needsAccount { signInAgain.insert(variant.id) }
        case DownloadError.needsSignIn? where read.map({ $0.writes != account.tokenWrites }) ?? false:
            // A newer token was saved (or the token removed) since this download read it.
            downloadFailures[variant.id] = StudioState.message(for: .network(""))
        case let error as DownloadError:
            downloadFailures[variant.id] = StudioState.message(for: error)
            if error == .needsSignIn {
                // Not accepted, or unreadable: offer Settings → General, and show what is really stored.
                signInAgain.insert(variant.id)
                Task { await account.refresh() }
            }
            if case let .needsAccess(repo) = error { modelPages[variant.id] = ModelDownloader.modelPage(repo: repo) }
        default:
            downloadFailures[variant.id] = StudioState.message(for: .network(""))
        }
    }

    /// The token changed (saved or removed), or models were installed: their "sign in again" prompts and messages
    /// go. `kept` says which prompts stay.
    func clearSignInPrompts(keeping kept: (String) -> Bool = { _ in false }) {
        for id in signInAgain where !kept(id) {
            downloadFailures[id] = nil
            signInAgain.remove(id)
        }
    }
}
