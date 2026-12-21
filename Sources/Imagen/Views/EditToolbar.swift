import AppKit
import ImagenCore
import SwiftUI

/// Below the edit canvas: Replace, Remove or Instruct; the brush (tool, size, undo, clear) for the masked edits; the
/// text for the edit and the button that runs it (⌘↩). Brush keys: [ and ] change the size, E switches brush and
/// eraser, ⌘Z undoes the last stroke; they are off while a text field has focus, so typing stays typing.
struct EditToolbar: View {
    @Bindable var state: StudioState
    /// "Edits by instruction work at about … megapixels." for this Mac; nil when it can't edit.
    let instructNote: String?

    private enum Field { case text }
    @FocusState private var focused: Field?

    private var typing: Bool { focused != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: LadaGlass.Spacing.s) {
            if case let .failed(message) = state.phase {
                MessageBanner(message: message) { state.dismissMessage() }
            }
            if state.steppedDown {
                LGChip("Made smaller to fit free memory")
            }
            HStack(spacing: LadaGlass.Spacing.s) {
                Picker("Edit", selection: $state.editTask) {
                    Text("Replace").tag(ImageTask.replace)
                    Text("Remove").tag(ImageTask.remove)
                    Text("Instruct").tag(ImageTask.instruct)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .accessibilityLabel("Edit")
                Spacer(minLength: 0)
                Button("Open…") { OpenImagePanel.run(state) }
                    .buttonStyle(.lg(.ghost))
                    .accessibilityHint("Opens another image to edit. Command-O.")
            }
            if state.editTask != .instruct {
                brushControls
            }
            HStack(alignment: .bottom, spacing: LadaGlass.Spacing.s) {
                TextField(placeholder, text: text, axis: .vertical)
                    .lineLimit(1...3)
                    .textFieldStyle(.plain)
                    .font(LadaGlass.Typography.body)
                    .padding(.horizontal, LadaGlass.Spacing.m)
                    .padding(.vertical, LadaGlass.Spacing.s)
                    .lgSurface(cornerRadius: LadaGlass.Radius.control)
                    .focused($focused, equals: .text)
                    .accessibilityLabel(fieldLabel)
                    .onSubmit { state.edit() }
                Button(actionTitle) { state.edit() }
                    .buttonStyle(.lg(.primary))
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!state.canEdit)
                    .accessibilityHint(actionHint)
            }
            if state.editTask == .instruct, let instructNote {
                Text(instructNote)
                    .font(LadaGlass.Typography.body)
                    .foregroundStyle(LadaGlass.Colors.muted)
            }
        }
        .lgPanel()
        .onChange(of: state.removeTarget) { _, target in
            if target.count > ProfilePreset.maxRemoveTargetLength {
                state.removeTarget = String(target.prefix(ProfilePreset.maxRemoveTargetLength))
            }
        }
    }

    private var brushControls: some View {
        HStack(spacing: LadaGlass.Spacing.s) {
            Button { state.erasing.toggle() } label: {
                Label(state.erasing ? "Eraser" : "Brush", systemImage: state.erasing ? "eraser" : "paintbrush.pointed")
            }
            .buttonStyle(.lg(.secondary))
            .keyboardShortcut(key("e"))
            .accessibilityHint("Switches between painting and erasing the mask. E.")

            Text("Size")
                .font(LadaGlass.Typography.body)
                .foregroundStyle(LadaGlass.Colors.muted)
                .accessibilityHidden(true)
            Button { state.brushRadius -= step } label: { Image(systemName: "minus") }
                .buttonStyle(.lg(.ghost))
                .keyboardShortcut(key("["))
                .accessibilityLabel("Smaller brush")
                .accessibilityHint("Left bracket")
            Slider(value: $state.brushRadius, in: StudioState.brushRadii)
                .frame(minWidth: 80, maxWidth: 140)
                .accessibilityLabel("Brush size")
                .accessibilityValue("\(Int(state.brushRadius)) pixels")
            Button { state.brushRadius += step } label: { Image(systemName: "plus") }
                .buttonStyle(.lg(.ghost))
                .keyboardShortcut(key("]"))
                .accessibilityLabel("Larger brush")
                .accessibilityHint("Right bracket")
            Text("\(Int(state.brushRadius)) px")
                .font(LadaGlass.Typography.mono)
                .foregroundStyle(LadaGlass.Colors.muted)
                .frame(minWidth: 52, alignment: .leading)
                .accessibilityHidden(true)

            Spacer(minLength: 0)
            Button { state.undoStroke() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                .buttonStyle(.lg(.ghost))
                .keyboardShortcut(typing ? nil : KeyboardShortcut("z", modifiers: .command))
                .disabled(state.strokes.isEmpty || state.isRunning)
                .accessibilityHint("Removes the last brush stroke. Command-Z.")
            Button { state.clearMask() } label: { Label("Clear", systemImage: "xmark.circle") }
                .buttonStyle(.lg(.ghost))
                .disabled(state.strokes.isEmpty || state.isRunning)
                .accessibilityHint("Removes the whole mask")
        }
        .disabled(state.isRunning)
    }

    /// A one-key shortcut, off while typing.
    private func key(_ character: Character) -> KeyboardShortcut? {
        typing ? nil : KeyboardShortcut(KeyEquivalent(character), modifiers: [])
    }

    /// One step of [ and ]: about a tenth of the current size, at least 5 pixels.
    private var step: CGFloat { max(5, (state.brushRadius / 10).rounded()) }

    private var text: Binding<String> {
        state.editTask == .remove ? $state.removeTarget : $state.editPrompt
    }

    private var placeholder: String {
        switch state.editTask {
        case .remove: return "What are you removing? (optional)"
        case .instruct: return "Describe the change, like “make it night”"
        case .create, .replace: return "Describe what goes there"
        }
    }

    private var fieldLabel: String {
        switch state.editTask {
        case .remove: return "What you're removing"
        case .instruct: return "Instruction"
        case .create, .replace: return "What goes there"
        }
    }

    private var actionTitle: String {
        switch state.editTask {
        case .remove: return "Remove"
        case .instruct: return "Apply"
        case .create, .replace: return "Replace"
        }
    }

    private var actionHint: String {
        switch state.editTask {
        case .remove: return "Removes what you brushed over. Command-Return."
        case .instruct: return "Changes the whole image as described. Command-Return."
        case .create, .replace: return "Replaces what you brushed over with the description. Command-Return."
        }
    }
}

/// A message about the last edit or open, with a way to dismiss it.
private struct MessageBanner: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: LadaGlass.Spacing.s) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(LadaGlass.Colors.badText)
                .accessibilityHidden(true)
            Text(message)
                .font(LadaGlass.Typography.body)
                .foregroundStyle(LadaGlass.Colors.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Dismiss", action: dismiss)
                .buttonStyle(.lg(.ghost))
        }
        .padding(.horizontal, LadaGlass.Spacing.m)
        .padding(.vertical, LadaGlass.Spacing.xs)
        .lgSurface(cornerRadius: LadaGlass.Radius.control)
        .accessibilityElement(children: .combine)
    }
}

/// The Open panel, limited to images.
@MainActor
enum OpenImagePanel {
    static func run(_ state: StudioState) {
        guard !state.isRunning else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Choose an image to edit"
        panel.prompt = "Open"
        if panel.runModal() == .OK, let url = panel.url {
            state.open(url)
        }
    }
}
