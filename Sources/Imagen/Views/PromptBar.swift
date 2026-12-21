import ImagenCore
import SwiftUI

/// The description and the Create button (⌘↩).
struct PromptBar: View {
    @Bindable var state: StudioState

    var body: some View {
        VStack(alignment: .leading, spacing: LadaGlass.Spacing.s) {
            if state.steppedDown {
                LGChip("Made smaller to fit free memory")
            }
            HStack(alignment: .bottom, spacing: LadaGlass.Spacing.s) {
                TextField("Describe the image you want", text: $state.prompt, axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.plain)
                    .font(LadaGlass.Typography.body)
                    .padding(.horizontal, LadaGlass.Spacing.m)
                    .padding(.vertical, LadaGlass.Spacing.s)
                    .lgSurface(cornerRadius: LadaGlass.Radius.control)
                    .accessibilityLabel("Description")
                    .onSubmit { state.generate() }
                Button("Create") { state.generate() }
                    .buttonStyle(.lg(.primary))
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!state.canGenerate)
                    .accessibilityHint("Makes an image from the description. Command-Return.")
            }
        }
        .lgPanel()
    }
}
