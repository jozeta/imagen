import ImagenCore
import SwiftUI

/// Above the canvas when the feature the window is set to has no model: why it is greyed out, with Download (the
/// model this Mac's tier uses, with progress and Cancel) and Open Settings (Settings → Models).
struct FeatureBanner: View {
    let services: AppServices
    let feature: AppFeature
    let reason: FeatureUnavailableReason
    let openModels: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: LadaGlass.Spacing.m) {
            Image(systemName: reason == .unsupportedMac ? "exclamationmark.triangle" : "arrow.down.circle")
                .font(.system(size: 20))
                .foregroundStyle(reason == .unsupportedMac ? LadaGlass.Colors.badText : LadaGlass.accent.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: LadaGlass.Spacing.xs) {
                Text(message)
                    .font(LadaGlass.Typography.body)
                    .foregroundStyle(LadaGlass.Colors.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let fraction = downloading {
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
            buttons
        }
        .padding(.horizontal, LadaGlass.Spacing.m)
        .padding(.vertical, LadaGlass.Spacing.s)
        .lgSurface(cornerRadius: LadaGlass.Radius.control)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(feature.displayName) is turned off")
    }

    @ViewBuilder private var buttons: some View {
        if let recommended {
            if downloading != nil {
                Button("Cancel") { services.cancelDownload(recommended) }
                    .buttonStyle(.lg(.secondary))
                    .accessibilityHint("Stops the download. It resumes from where it stopped next time.")
            } else {
                Button("Download") { try? services.download(recommended) }
                    .buttonStyle(.lg(.primary))
                    .disabled(services.isJobRunning)
                    .accessibilityLabel("Download \(recommended.displayName)")
                    .accessibilityHint("Downloads the model from Hugging Face, then turns \(feature.displayName) on")
            }
            Button("Open Settings", action: openModels)
                .buttonStyle(.lg(.ghost))
                .accessibilityHint("Shows every model in Settings → Models")
        }
    }

    private var recommended: ModelVariant? {
        if case let .noModel(variant) = reason { return variant }
        return nil
    }

    private var downloading: Double? {
        recommended.flatMap { services.downloads[$0.id] }
    }

    private var failure: String? {
        guard let failure = services.downloadFailure, failure.variantID == recommended?.id else { return nil }
        return failure.message
    }

    private var message: String {
        if let recommended, downloading != nil {
            return "Downloading \(recommended.displayName). \(feature.displayName) turns on when it's done."
        }
        let bytes = recommended.map(services.bytesToDownload) ?? 0
        return StudioState.unavailableMessage(feature, reason: reason, downloadBytes: bytes)
    }
}

/// Which Settings tab shows (not saved: Settings opens on General unless the studio asks for Models).
@MainActor @Observable final class SettingsNavigation {
    enum Tab: Hashable {
        case general, models
    }

    var tab: Tab = .general
}
