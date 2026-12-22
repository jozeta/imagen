import ImagenCore
import SwiftUI

/// About imagen: the name and version, the use of images, and the licences of the app and of each installed model.
struct AboutView: View {
    private static let gplURL = URL(string: "https://www.gnu.org/licenses/gpl-3.0.html")!
    let services: AppServices

    var body: some View {
        VStack(spacing: 0) {
            LGAboutView(appName: "imagen", version: AppVersion.current)
            VStack(alignment: .leading, spacing: LadaGlass.Spacing.s) {
                Text("Images are for non-commercial use.")
                    .font(LadaGlass.Typography.body)
                    .foregroundStyle(LadaGlass.Colors.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Licences")
                    .font(LadaGlass.Typography.label)
                    .foregroundStyle(LadaGlass.Colors.muted)
                    .textCase(.uppercase)
                    .padding(.top, LadaGlass.Spacing.xs)
                    .accessibilityAddTraits(.isHeader)
                row("imagen") {
                    Link("GPL-3.0-or-later", destination: Self.gplURL)
                        .help(Self.gplURL.absoluteString)
                        .accessibilityLabel("imagen licence: GPL-3.0-or-later")
                        .accessibilityHint("Opens the licence in your browser")
                }
                // GPL-3.0 §5(d): the copyright, that there is no warranty, and where the licence is.
                Text("Copyright © 2026 Johan Zetterström. imagen is free software, and comes with ABSOLUTELY NO "
                     + "WARRANTY. You may redistribute it under the GNU General Public License, version 3 or later.")
                    .font(LadaGlass.Typography.body)
                    .foregroundStyle(LadaGlass.Colors.muted)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(services.installed) { variant in
                    row(variant.displayName) {
                        if LGAboutLink.isSafe(variant.licenceURL) {
                            Link(variant.licence, destination: variant.licenceURL)
                                .help(variant.licenceURL.absoluteString)
                                .accessibilityLabel("\(variant.displayName) licence: \(variant.licence)")
                                .accessibilityHint("Opens the licence in your browser")
                        } else {
                            Text(variant.licence).foregroundStyle(LadaGlass.Colors.text)
                        }
                    }
                    if let copyright = variant.copyright {
                        Text(copyright)
                            .font(LadaGlass.Typography.body)
                            .foregroundStyle(LadaGlass.Colors.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if services.installed.isEmpty {
                    Text("No models are installed yet. Settings → Models lists every model with its licence.")
                        .font(LadaGlass.Typography.body)
                        .foregroundStyle(LadaGlass.Colors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // Code that ships inside the app, whatever is installed: the Z-Image generator (Adult styles).
                row("z-image-swift (Z-Image code)") { Text("MIT").foregroundStyle(LadaGlass.Colors.text) }
                row("mlx-exact-conv-swift") { Text("Apache-2.0").foregroundStyle(LadaGlass.Colors.text) }
                Text("z-image-swift © 2026 Xocialize, a Swift port of Tongyi-MAI's Z-Image (Apache-2.0).")
                    .font(LadaGlass.Typography.body)
                    .foregroundStyle(LadaGlass.Colors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .lgPanel()
            .padding([.horizontal, .bottom], LadaGlass.Spacing.xl)
        }
        .frame(width: 380)
        .lgBackdrop()
        .lgCompact()
        .onAppear { services.refreshInstalled() }
    }

    private func row<Value: View>(_ name: String, @ViewBuilder value: () -> Value) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: LadaGlass.Spacing.m) {
            Text(name)
                .foregroundStyle(LadaGlass.Colors.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            value()
        }
        .font(LadaGlass.Typography.body)
    }
}
