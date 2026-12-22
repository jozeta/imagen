import ImagenCore
import SwiftUI

/// Settings → General → Adult content: off by default. Turning it on asks the user to confirm they are 18 or older and
/// that it is for fictional adults; turning it off needs no confirmation.
struct AdultContentSettingsSection: View {
    let services: AppServices
    @State private var confirming = false

    var body: some View {
        LGSettingsSection("Uncensored content",
                          footer: "Uncensored styles make images of fictional adults from a description only, with their own "
                              + "model in Settings → Models. The content limits stay on.") {
            LGSettingsRow("Uncensored styles", description: "Adds the Uncensored section to the Style menu.") {
                Toggle("Uncensored styles", isOn: Binding(get: { services.settings.adultContent }, set: { isOn in
                    if isOn { confirming = true } else { services.setAdultContent(false) }
                }))
                .toggleStyle(.switch)
                .labelsHidden()
            }
            LGSettingsRow("Blur Uncensored thumbnails", description: "Uncensored images in the history stay blurred until you "
                              + "click one.") {
                Toggle("Blur Uncensored thumbnails", isOn: Binding(get: { services.settings.blurAdultThumbnails },
                                                              set: { services.setBlurAdultThumbnails($0) }))
                .toggleStyle(.switch)
                .labelsHidden()
            }
        }
        .sheet(isPresented: $confirming) {
            AdultContentConfirmation {
                confirming = false
            } turnOn: {
                services.setAdultContent(true)
                confirming = false
            }
        }
    }
}

/// The confirmation before Adult content turns on.
private struct AdultContentConfirmation: View {
    let cancel: () -> Void
    let turnOn: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: LadaGlass.Spacing.l) {
            Text("Turn on Uncensored content?")
                .font(LadaGlass.Typography.title)
                .accessibilityAddTraits(.isHeader)
            Text("I am 18 or older, and I'll use this only for fictional adults.")
                .font(LadaGlass.Typography.body)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", action: cancel)
                    .buttonStyle(.lg(.secondary))
                    .keyboardShortcut(.cancelAction)
                Button("Turn On", action: turnOn)
                    .buttonStyle(.lg(.primary))
            }
        }
        .padding(LadaGlass.Spacing.xl)
        .frame(width: 380)
        .lgBackdrop()
        .lgCompact()
    }
}
