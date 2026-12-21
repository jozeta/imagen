import AppKit
import ImagenCore
import SwiftUI

/// Above the canvas when the feature the window is set to has no model: why it is greyed out, with Download (the
/// model this Mac's tier, or the chosen tier, uses, with progress and Cancel) — or Check models when model files are
/// in place but a check was cancelled, or Open Settings (General) to sign in to Hugging Face for a model marked "Needs
/// account" — and Open Settings (Settings → Models). After a download refused for the model's terms it offers Open
/// model page. What it says and offers comes from `AppServices.banner(for:reason:)`.
struct FeatureBanner: View {
    let services: AppServices
    let feature: AppFeature
    let reason: FeatureUnavailableReason
    /// Opens Settings on a tab.
    let openSettings: (SettingsNavigation.Tab) -> Void
    /// Why Download was refused (a model that needs an account, a job running), shown under the message.
    @State private var refusal: String?

    var body: some View {
        let content = services.banner(for: feature, reason: reason)
        HStack(alignment: .center, spacing: LadaGlass.Spacing.m) {
            Image(systemName: reason == .unsupportedMac ? "exclamationmark.triangle" : "arrow.down.circle")
                .font(LadaGlass.Typography.title)
                .foregroundStyle(reason == .unsupportedMac ? LadaGlass.Colors.badText : LadaGlass.accent.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: LadaGlass.Spacing.xs) {
                Text(content.message)
                    .font(LadaGlass.Typography.body)
                    .foregroundStyle(LadaGlass.Colors.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let fraction = content.downloadFraction {
                    ProgressView(value: min(max(fraction, 0), 1))
                        .frame(maxWidth: 320)
                        .accessibilityLabel("Downloading \(recommended?.displayName ?? "the model")")
                        .accessibilityValue(StudioState.percentText(fraction))
                }
                if let failure {
                    Text(failure)
                        .font(LadaGlass.Typography.body)
                        .foregroundStyle(LadaGlass.Colors.badText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            buttons(content)
        }
        .padding(.horizontal, LadaGlass.Spacing.m)
        .padding(.vertical, LadaGlass.Spacing.s)
        .lgSurface(cornerRadius: LadaGlass.Radius.control)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(feature.displayName) is turned off")
        // A refusal is about the model it was for (a tier change can recommend another).
        .onChange(of: recommended?.id) { refusal = nil }
        // Whether to ask for signing in depends on a stored token: read the Keychain (off the main actor) only for a
        // model marked "Needs account".
        .task(id: recommended?.id) {
            if recommended?.needsAccount == true, services.account.status == .unknown { await services.account.refresh() }
        }
    }

    @ViewBuilder private func buttons(_ content: FeatureBannerContent) -> some View {
        switch content.action {
        case let .cancelDownload(variant):
            Button("Cancel") { services.cancelDownload(variant) }
                .buttonStyle(.lg(.secondary))
                .accessibilityHint("Stops the download. It resumes from where it stopped next time.")
        case .checkModels:
            Button("Check models") { services.checkModels() }
                .buttonStyle(.lg(.primary))
                .disabled(services.isBusy)
                .accessibilityHint("Checks the model files already on this Mac; \(feature.displayName) may turn on")
        case let .download(variant):
            Button("Download") { download(variant) }
                .buttonStyle(.lg(.primary))
                .disabled(services.isJobRunning)
                .accessibilityLabel("Download \(variant.displayName)")
                .accessibilityHint("Downloads the model from Hugging Face, then turns \(feature.displayName) on")
        case .signIn:
            Button("Sign in…") { openSettings(.general) }
                .buttonStyle(.lg(.primary))
                .accessibilityHint("Opens Settings → General, where you sign in to Hugging Face")
        case .none:
            EmptyView()
        }
        if content.action != .signIn, let model = recommended, services.needsSignInAgain(for: model) {
            Button("Sign in…") { openSettings(.general) }
                .buttonStyle(.lg(.secondary))
                .accessibilityHint("Opens Settings → General, where you sign in to Hugging Face again")
        }
        if let page = recommended.flatMap(services.modelPage(for:)) {
            Button("Open model page") { NSWorkspace.shared.open(page) }
                .buttonStyle(.lg(.secondary))
                .help(page.absoluteString)
                .accessibilityHint("Opens the model's page on Hugging Face, where you accept its terms")
        }
        if content.offersModelsSettings {
            Button("Open Settings") { openSettings(.models) }
                .buttonStyle(.lg(.ghost))
                .accessibilityHint("Shows every model in Settings → Models")
        }
    }

    private func download(_ variant: ModelVariant) {
        do {
            refusal = nil
            try services.download(variant)
        } catch let error as SettingsError {
            refusal = StudioState.message(for: error)
        } catch {
            refusal = error.localizedDescription
        }
    }

    private var recommended: ModelVariant? {
        if case let .noModel(variant) = reason { return variant }
        return nil
    }

    private var failure: String? {
        refusal ?? recommended.flatMap(services.downloadFailure(for:))
    }
}

/// Which Settings tab shows (not saved: Settings opens on General unless the studio asks for Models).
@MainActor @Observable final class SettingsNavigation {
    enum Tab: Hashable {
        case general, models
    }

    var tab: Tab = .general
}
