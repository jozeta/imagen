import ImagenCore
import SwiftUI

/// Add images…, the description with ✨ Improve prompt (⌘I) at its right end, the Style menu and the Create button (⌘↩);
/// controls are greyed out without their model. Image files dropped on the bar become reference images. While Improve
/// streams, ✨ becomes Stop (Esc), and ⌘Z right after an improvement puts the user's own text back.
struct PromptBar: View {
    @Bindable var state: StudioState
    let services: AppServices
    @State private var dropTargeted = false
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: LadaGlass.Spacing.s) {
            notes
            HStack(alignment: .center, spacing: LadaGlass.Spacing.s) {
                Button { AddImagesPanel.run(state) } label: {
                    Image(systemName: "photo.badge.plus")
                }
                .buttonStyle(.lg(.secondary))
                .fixedSize()
                .disabled(!state.canAddReferences || !available)
                .help(addHelp)
                .accessibilityLabel("Add images…")
                .accessibilityHint(addHelp)
                field
                    .layoutPriority(1)
                // Open whenever any style can run, so an Adult style without its model can be changed back.
                StyleMenu(state: state)
                    .disabled(!anyStyleAvailable || state.isImproving)
                if state.style.isAdult {
                    AdultExtrasMenu(state: state, services: services)
                }
                Button("Create") { state.generate() }
                    .buttonStyle(.lg(.primary))
                    .fixedSize()
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!state.canGenerate)
                    .help(available ? "" : StudioState.unavailableHelp(state.currentFeature))
                    .accessibilityHint(available ? "Makes an image from the description. Command-Return."
                                                 : StudioState.unavailableHelp(state.currentFeature))
            }
        }
        .lgPanel()
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: LadaGlass.Radius.card, style: .continuous)
                    .strokeBorder(LadaGlass.accent.color, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let images = urls.filter(StudioState.isImageFile)
            guard state.showsReferences, available, !images.isEmpty else { return false }
            state.addReferences(images)
            return true
        } isTargeted: { dropTargeted = $0 && state.canAddReferences }
        .background { undoShortcut }
    }

    /// Notes over the field: the size made, why Improve or the references didn't work, and the way back to the
    /// user's own text.
    @ViewBuilder private var notes: some View {
        if let note = state.sizeNote {
            LGChip(note)
        }
        if let message = state.improveMessage ?? state.referenceMessage {
            Text(message)
                .font(LadaGlass.Typography.body)
                .foregroundStyle(LadaGlass.Colors.warnText)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        if state.canUndoImprove {
            Button("Back to your text (⌘Z)") { state.undoImprove() }
                .buttonStyle(.lg(.ghost))
                .accessibilityLabel("Back to your text")
                .accessibilityHint("Puts back the description you wrote before Improve prompt. Command-Z.")
        }
    }

    /// The description, with ✨ (or Stop while it streams) inside its right end.
    private var field: some View {
        TextField("Describe the image you want", text: $state.prompt, axis: .vertical)
            .lineLimit(1...6)
            .textFieldStyle(.plain)
            .font(LadaGlass.Typography.body)
            .disabled(state.isImproving)
            .padding(.leading, LadaGlass.Spacing.m)
            .padding(.trailing, LadaGlass.Spacing.m + 28)
            .padding(.vertical, LadaGlass.Spacing.s)
            .frame(minWidth: 160)
            .lgSurface(cornerRadius: LadaGlass.Radius.control)
            .overlay(alignment: .trailing) { improveButton.padding(.trailing, LadaGlass.Spacing.xs) }
            .focused($fieldFocused)
            .accessibilityLabel("Description")
            .onSubmit { state.generate() }
            // The field is off while Improve streams; typing goes back to it when it ends.
            .onChange(of: state.isImproving) { _, improving in if !improving { fieldFocused = true } }
    }

    @ViewBuilder private var improveButton: some View {
        if state.isImproving {
            Button { state.cancelImprove() } label: {
                Image(systemName: "stop.circle.fill")
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(LadaGlass.accent.color)
            .keyboardShortcut(.cancelAction)
            .help("Stop improving and keep your text (Esc)")
            .accessibilityLabel("Stop improving")
            .accessibilityHint("Puts back the description you wrote. Escape.")
        } else {
            Button { state.improve() } label: {
                Image(systemName: "sparkles")
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(state.canImprove ? LadaGlass.accent.color : LadaGlass.Colors.muted)
            .keyboardShortcut("i", modifiers: .command)
            .disabled(!state.canImprove)
            .help(improveHelp)
            .accessibilityLabel("Improve prompt")
            .accessibilityHint(improveHelp)
        }
    }

    /// ⌘Z goes to the field's own undo unless the text is an untouched improvement.
    @ViewBuilder private var undoShortcut: some View {
        if state.canUndoImprove {
            Button("Undo improvement") { state.undoImprove() }
                .keyboardShortcut("z", modifiers: .command)
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
    }

    /// Generate Image has a model (otherwise the banner above the canvas says why).
    private var available: Bool { state.isAvailable(state.currentFeature) }

    private var anyStyleAvailable: Bool {
        state.isAvailable(.generate) || state.adultContent && state.isAvailable(.adult)
    }

    private var improveHelp: String {
        if let reason = state.adultBlockReason { return reason }
        return state.isAvailable(.improve)
            ? "Rewrites your description into a fuller one for the chosen style. Command-I."
            : StudioState.unavailableHelp(.improve)
    }

    private var addHelp: String {
        if let reason = state.adultBlockReason { return reason }
        return state.canAddReferences || state.isAddingReferences
            ? "Adds up to \(StudioState.maxReferences) of your own images to use in the description"
            : StudioState.referenceLimitMessage
    }
}
