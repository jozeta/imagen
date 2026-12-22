import ImagenCore
import SwiftUI

/// Replace's and Remove's mask controls: the tool (Brush or Select, `S`), then the brush (eraser, size) or the Select
/// tool's buttons (Select subject, Next outline), then Undo and Clear. Both rows fit the 900-px minimum window.
struct MaskToolRow: View {
    @Bindable var state: StudioState

    var body: some View {
        HStack(spacing: LadaGlass.Spacing.s) {
            Picker("Tool", selection: $state.maskTool) {
                Text("Brush").tag(MaskTool.brush)
                Text("Select")
                    .foregroundStyle(selectAvailable ? LadaGlass.Colors.text : LadaGlass.Colors.muted)
                    .tag(MaskTool.select)
                    .help(selectAvailable ? "" : StudioState.unavailableHelp(.select))
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .accessibilityLabel("Tool")
            .accessibilityHint(selectAvailable ? "Brush paints the mask; Select outlines what you click. S."
                : "Select: \(StudioState.unavailableHelp(.select)). S switches tools.")

            if state.maskTool == .select {
                selectControls
            } else {
                brushControls
            }

            Spacer(minLength: 0)
            Button { state.undoMask() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                .buttonStyle(.lg(.ghost))
                .disabled(!state.canUndoMask || state.isRunning || state.isSelecting)
                .help(state.undoMaskTitle ?? "")
                .accessibilityHint("Undoes the last change to the mask. Command-Z.")
            Button { state.clearMask() } label: { Label("Clear", systemImage: "xmark.circle") }
                .buttonStyle(.lg(.ghost))
                .disabled(state.maskLayers.isEmpty || state.isRunning || state.isSelecting)
                .accessibilityHint("Removes the whole mask. Command-Z brings it back.")
        }
        .disabled(state.isRunning)
    }

    private var selectAvailable: Bool { state.isAvailable(.select) }

    @ViewBuilder private var selectControls: some View {
        Button("Select subject") { state.selectSubject() }
            .buttonStyle(.lg(.secondary))
            .disabled(!state.canSelect)
            .accessibilityHint("Selects the main subject of the image.")
        if state.canNextOutline {
            Button("Next outline") { state.nextOutline() }
                .buttonStyle(.lg(.ghost))
                .accessibilityHint("Shows another outline for your last click.")
        }
        if state.isPreparingSelection || state.isSelecting {
            Text(state.isPreparingSelection ? "Preparing selection…" : "Selecting…")
                .font(LadaGlass.Typography.body)
                .foregroundStyle(LadaGlass.Colors.muted)
        }
    }

    @ViewBuilder private var brushControls: some View {
        Button { state.erasing.toggle() } label: {
            Label(state.erasing ? "Eraser" : "Brush", systemImage: state.erasing ? "eraser" : "paintbrush.pointed")
        }
        .buttonStyle(.lg(.secondary))
        .accessibilityHint("Switches between painting and erasing the mask. E.")

        Text("Size")
            .font(LadaGlass.Typography.body)
            .foregroundStyle(LadaGlass.Colors.muted)
            .accessibilityHidden(true)
        Button { state.adjustBrush(larger: false) } label: { Image(systemName: "minus") }
            .buttonStyle(.lg(.ghost))
            .accessibilityLabel("Smaller brush")
            .accessibilityHint("Left bracket")
        Slider(value: $state.brushRadius, in: StudioState.brushRadii)
            .frame(minWidth: 80, maxWidth: 140)
            .accessibilityLabel("Brush size")
            .accessibilityValue("\(Int(state.brushRadius)) pixels")
        Button { state.adjustBrush(larger: true) } label: { Image(systemName: "plus") }
            .buttonStyle(.lg(.ghost))
            .accessibilityLabel("Larger brush")
            .accessibilityHint("Right bracket")
        Text("\(Int(state.brushRadius)) px")
            .font(LadaGlass.Typography.mono)
            .foregroundStyle(LadaGlass.Colors.muted)
            .frame(minWidth: 52, alignment: .leading)
            .accessibilityHidden(true)
    }
}
