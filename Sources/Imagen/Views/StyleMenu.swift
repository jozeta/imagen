import ImagenCore
import SwiftUI

/// Every style in one compact menu, a section per `StyleGroup`. Sits between the description field and the action
/// button (Generate Image, and Replace and Instruct in Edit).
struct StyleMenu: View {
    @Bindable var state: StudioState
    /// The sections listed: Generate Image's (Adult only while Adult content is on) or the edits' (never Adult).
    var groups: [StyleGroup]?

    /// The widest the menu grows: the description field keeps the rest of the row.
    static let maxWidth: CGFloat = 180

    var body: some View {
        Picker("Style", selection: $state.style) {
            ForEach(groups ?? StyleGroup.menuGroups(adultContent: state.adultContent), id: \.self) { group in
                Section(group.displayName) {
                    ForEach(group.styles, id: \.self) { style in
                        Text(style.displayName).tag(style)
                    }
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
        .help(state.style.recordedName)
    }
}
