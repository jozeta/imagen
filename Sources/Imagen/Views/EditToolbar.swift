import AppKit
import ImagenCore
import SwiftUI

/// Below the edit canvas: Replace, Remove, Instruct, Extend or Upscale; the brush (tool, size, undo, clear) for the
/// masked edits (`MaskToolRow`: Brush or Select), Extend's layouts or Upscale's factors; the text for the edit (none for
/// Upscale) and the button that runs it (⌘↩). The brush keys ([ ] E S), arrows and Return are
/// handled by the canvas, ⌘Z by the app's Edit menu (`EditKeys` decides what each does).
struct EditToolbar: View {
    @Bindable var state: StudioState
    /// "Edits by instruction work at about … megapixels." for this Mac; nil when it can't edit.
    let instructNote: String?

    /// Shared with the canvas: painting takes focus away from the text field, so the brush keys work.
    var focus: FocusState<EditFocus?>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: LadaGlass.Spacing.s) {
            if case let .failed(message) = state.phase {
                MessageBanner(message: message) { state.dismissMessage() }
            }
            if let note = state.sizeNote {
                LGChip(note)
            } else if let note = state.extendNote ?? state.upscaleNote {
                LGChip(note)
            } else if [.replace, .remove].contains(state.editTask), let message = state.selectMessage {
                LGChip(message)
            }
            HStack(spacing: LadaGlass.Spacing.s) {
                Picker("Edit", selection: $state.editTask) {
                    segment("Replace", .replace)
                    segment("Remove", .remove)
                    segment("Instruct", .instruct)
                    segment("Extend", .extend)
                    segment("Upscale", .upscale)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .disabled(!Self.editFeatures.contains(where: state.isAvailable))
                .help(Self.editFeatures.contains(where: state.isAvailable) ? "" : StudioState.unavailableHelp(.replace))
                .accessibilityLabel("Edit")
                Spacer(minLength: 0)
                Button("Open…") { OpenImagePanel.run(state) }
                    .buttonStyle(.lg(.ghost))
                    .accessibilityHint("Opens another image to edit. Command-O.")
            }
            switch state.editTask {
            case .extend:
                ExtendLayoutButtons(state: state)
                    .disabled(!available || state.isRunning)
            case .upscale:
                UpscaleFactorButtons(state: state)
                    .disabled(!available || state.isRunning)
            case .instruct, .select:   // `select` is never an edit task (no picker segment)
                EmptyView()
            case .create, .replace, .remove:
                MaskToolRow(state: state)
                    .disabled(!available)
            }
            HStack(alignment: .center, spacing: LadaGlass.Spacing.s) {
                // Upscale takes no text and no style: the upscaler works from the image alone. Remove takes no text
                // either: the job names what was brushed on this Mac.
                if state.editTask == .upscale {
                    Spacer(minLength: 0)
                } else if state.editTask == .remove {
                    Text("Paint over what to remove. imagen works out what it is and fills in the background.")
                        .font(LadaGlass.Typography.body)
                        .foregroundStyle(LadaGlass.Colors.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    TextField(placeholder, text: $state.editPrompt, axis: .vertical)
                        .lineLimit(1...3)
                        .textFieldStyle(.plain)
                        .font(LadaGlass.Typography.body)
                        .padding(.horizontal, LadaGlass.Spacing.m)
                        .padding(.vertical, LadaGlass.Spacing.s)
                        .lgSurface(cornerRadius: LadaGlass.Radius.control)
                        .focused(focus, equals: .field)
                        .accessibilityLabel(fieldLabel)
                        .onSubmit { state.edit() }
                        .disabled(!available)
                }
                // Remove uses its own fill; Extend takes its look from the opened image.
                if ![.remove, .extend, .upscale].contains(state.editTask) {
                    StyleMenu(state: state, groups: state.editStyleGroups)
                        .disabled(!state.canChooseEditStyle)
                }
                Button(actionTitle) { state.edit() }
                    .buttonStyle(.lg(.primary))
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!state.canEdit)
                    .help(blockedHelp ?? "")
                    .accessibilityHint(blockedHelp ?? actionHint)
            }
            if state.editTakesStyle, let reason = state.adultBlockReason {
                Text(reason + " Choose another style to edit.")
                    .font(LadaGlass.Typography.body)
                    .foregroundStyle(LadaGlass.Colors.warnText)
            } else if state.editTask == .replace {
                Text(StudioState.replaceNote(style: state.style))
                    .font(LadaGlass.Typography.body)
                    .foregroundStyle(LadaGlass.Colors.muted)
            }
            if state.editTask == .instruct, let instructNote {
                Text(instructNote)
                    .font(LadaGlass.Typography.body)
                    .foregroundStyle(LadaGlass.Colors.muted)
            }
        }
        .lgPanel()
    }

    private static let editFeatures: [AppFeature] = [.replace, .remove, .instruct, .extend, .upscale]

    /// The chosen edit has a model (otherwise the banner above the canvas says why).
    private var available: Bool { state.isAvailable(state.currentFeature) }

    /// Why the edit button is greyed out: no model, or an Adult style on an edit that takes a style.
    private var blockedHelp: String? {
        if !available { return StudioState.unavailableHelp(state.currentFeature) }
        return state.editTakesStyle ? state.adultBlockReason : nil
    }

    /// One edit in the picker, greyed out with a tooltip when it has no model.
    private func segment(_ title: String, _ task: ImageTask) -> some View {
        let feature = AppFeature(task: task)
        return Text(title)
            .tag(task)
            .selectionDisabled(!state.isAvailable(feature))
            .help(state.isAvailable(feature) ? "" : StudioState.unavailableHelp(feature))
    }

    private var placeholder: String {
        switch state.editTask {
        case .instruct: return "Describe the change, like “make it night”"
        case .extend: return "Describe the whole scene (optional)"
        case .replace: return "What goes in the brushed area, like “a hair dryer”"
        case .create, .remove, .upscale, .select: return "Describe what goes there"
        }
    }

    private var fieldLabel: String {
        switch state.editTask {
        case .instruct: return "Instruction"
        case .extend: return "Scene description"
        case .create, .replace, .remove, .upscale, .select: return "What goes there"
        }
    }

    private var actionTitle: String {
        switch state.editTask {
        case .remove: return "Remove"
        case .instruct: return "Apply"
        case .extend: return "Extend"
        case .upscale: return "Upscale"
        case .create, .replace, .select: return "Replace"
        }
    }

    private var actionHint: String {
        switch state.editTask {
        case .remove: return "Removes what you marked. Command-Return."
        case .instruct: return "Changes the whole image as described. Command-Return."
        case .extend: return "Grows the image to the chosen layout and draws the new area. Command-Return."
        case .upscale: return "Makes the image two or four times larger. Command-Return."
        case .create, .replace, .select: return "Replaces what you marked with the description. Command-Return."
        }
    }
}

/// Extend's four layouts, as a labelled group of buttons: the chosen one highlighted, one the image doesn't allow greyed
/// out with the reason as its help and hint.
private struct ExtendLayoutButtons: View {
    @Bindable var state: StudioState

    var body: some View {
        HStack(spacing: LadaGlass.Spacing.s) {
            ForEach(state.extendLayouts, id: \.layout) { option in
                let selected = state.extendLayout == option.layout
                let help = option.unavailable.map { StudioState.extendUnavailableHelp(option.layout, reason: $0) }
                Button { state.chooseExtendLayout(option.layout) } label: {
                    Label(option.layout.displayName, systemImage: option.layout.symbol)
                }
                .buttonStyle(.lg(selected ? .primary : .ghost))
                .disabled(option.unavailable != nil)
                .help(help ?? "")
                .accessibilityLabel(option.layout.displayName)
                .accessibilityHint(help ?? "Grows the image to this layout.")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Layout")
    }
}

/// Upscale's two factors, as a labelled group of buttons: the chosen one highlighted, one that would make the result too
/// large greyed out with the reason as its help and hint.
private struct UpscaleFactorButtons: View {
    @Bindable var state: StudioState

    var body: some View {
        HStack(spacing: LadaGlass.Spacing.s) {
            ForEach(state.upscaleFactors, id: \.factor) { option in
                let selected = state.upscaleFactor == option.factor
                let help = option.unavailable.map(StudioState.upscaleUnavailableHelp)
                Button(option.factor.displayName) { state.chooseUpscaleFactor(option.factor) }
                    .buttonStyle(.lg(selected ? .primary : .ghost))
                    .disabled(option.unavailable != nil)
                    .help(help ?? "")
                    .accessibilityLabel(option.factor.accessibilityName)
                    .accessibilityHint(help ?? "Chooses how much larger the image gets.")
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Upscale by")
    }
}

private extension UpscaleFactor {
    var accessibilityName: String {
        switch self {
        case .x2: return "Two times larger"
        case .x4: return "Four times larger"
        }
    }
}

private extension ExtendLayout {
    var symbol: String {
        switch self {
        case .wider: return "rectangle.ratio.16.to.9"
        case .taller: return "rectangle.ratio.9.to.16"
        case .square: return "square"
        case .zoomOut: return "arrow.up.left.and.arrow.down.right"
        }
    }
}

/// What has keyboard focus on the Edit screen.
enum EditFocus: Hashable {
    case field, canvas
}

@MainActor
extension StudioState {
    /// Does what an Edit key asks for; `undoText` passes ⌘Z on to the focused field or the window (the usual undo).
    func perform(_ action: EditKeyAction) {
        switch action {
        case .smallerBrush: adjustBrush(larger: false)
        case .largerBrush: adjustBrush(larger: true)
        case .toggleEraser: erasing.toggle()
        case .toggleMaskTool: maskTool = maskTool == .brush ? .select : .brush
        case .undoMask: undoMask()
        case .undoText: NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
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
