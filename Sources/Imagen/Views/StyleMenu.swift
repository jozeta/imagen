import ImagenCore
import SwiftUI

/// The chosen profile's styles in a compact menu, with a section per group when it has more than one. Sits between the
/// description field and the action button; absent for a profile with a single style (Text).
struct StyleMenu: View {
    @Bindable var state: StudioState

    /// The widest the menu grows: the description field keeps the rest of the row.
    static let maxWidth: CGFloat = 180

    var body: some View {
        let profile = state.profile
        if profile.hasStyleMenu {
            Picker("Style", selection: $state.style) {
                ForEach(profile.groups, id: \.self) { group in
                    if profile.groups.count > 1 {
                        Section(group.displayName) { items(group) }
                    } else {
                        items(group)
                    }
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .font(LadaGlass.Typography.body)
            .tint(LadaGlass.accent.color)
            .frame(maxWidth: Self.maxWidth)
            .fixedSize(horizontal: true, vertical: false)
            .layoutPriority(-1)
            .accessibilityLabel("Style")
            .accessibilityValue(state.style.displayName)
        }
    }

    private func items(_ group: StyleGroup) -> some View {
        ForEach(group.styles, id: \.self) { style in
            Text(style.displayName).tag(style)
        }
    }
}
