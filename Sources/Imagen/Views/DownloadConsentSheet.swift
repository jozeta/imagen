import ImagenCore
import SwiftUI

/// Asks before a model is downloaded: what it is, how big, and under which licence.
struct DownloadConsentSheet: View {
    let variant: ModelVariant
    let bytes: Int64
    let answer: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: LadaGlass.Spacing.m) {
            Text("Download the model?")
                .font(LadaGlass.Typography.title)
                .accessibilityAddTraits(.isHeader)
            Text("To make this image, imagen needs \(variant.displayName). It downloads once from Hugging Face "
                 + "and stays on this Mac.")
                .font(LadaGlass.Typography.body)
                .fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: LadaGlass.Spacing.m, verticalSpacing: LadaGlass.Spacing.xs) {
                GridRow {
                    Text("Download size").foregroundStyle(LadaGlass.Colors.muted)
                    Text("\(StudioState.gigabytes(bytes, unit: 1_000_000_000)) GB")
                }
                GridRow {
                    Text("Licence").foregroundStyle(LadaGlass.Colors.muted)
                    Link(variant.licence, destination: variant.licenceURL)
                        .accessibilityHint("Opens the licence in your browser")
                }
            }
            .font(LadaGlass.Typography.body)
            HStack {
                Spacer()
                Button("Not now") { answer(false) }
                    .buttonStyle(.lg(.secondary))
                    .keyboardShortcut(.cancelAction)
                Button("Download") { answer(true) }
                    .buttonStyle(.lg(.primary))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(LadaGlass.Spacing.xl)
        .frame(width: 420)
        .lgSheetSurface()
        .lgCompact()
    }
}
