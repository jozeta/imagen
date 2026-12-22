import AppKit
import ImagenCore
import SwiftUI
import UniformTypeIdentifiers

/// Generate Image's reference images, just above the prompt bar: numbered thumbnails in the order the prompt refers to
/// them ("image 1", "image 2"…), each with a remove button. Drag a thumbnail onto another to reorder; with a thumbnail
/// focused, ⌫ removes it and ⌥← / ⌥→ move it. A caption says how to use them.
struct ReferenceStrip: View {
    @Bindable var state: StudioState
    @FocusState private var focused: UUID?

    static let caption = "Refer to them in your prompt, e.g. the person in image 1 as a manga character."

    var body: some View {
        VStack(alignment: .leading, spacing: LadaGlass.Spacing.xs) {
            HStack(spacing: LadaGlass.Spacing.s) {
                ForEach(Array(state.references.enumerated()), id: \.element.id) { index, reference in
                    thumbnail(reference, number: index + 1)
                }
                if state.isAddingReferences {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Opening images")
                }
            }
            // With an Adult style the images stay listed, greyed, and are not sent.
            Text(state.adultBlockReason ?? Self.caption)
                .font(LadaGlass.Typography.body)
                .foregroundStyle(LadaGlass.Colors.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .opacity(state.adultBlockReason == nil ? 1 : 0.5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Reference images")
    }

    private func thumbnail(_ reference: StudioState.ReferenceImage, number: Int) -> some View {
        let shape = RoundedRectangle(cornerRadius: LadaGlass.Radius.small, style: .continuous)
        return Image(decorative: reference.image, scale: 1)
            .resizable()
            .scaledToFill()
            .frame(width: 56, height: 56)
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(focused == reference.id ? LadaGlass.accent.color : LadaGlass.Colors.border,
                                   lineWidth: focused == reference.id ? 2 : 1)
            }
            .overlay(alignment: .bottomLeading) { badge(number) }
            .overlay(alignment: .topTrailing) {
                Button { state.removeReference(reference.id) } label: {
                    Image(systemName: "xmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(LadaGlass.Colors.text, LadaGlass.Colors.elevated)
                        .font(LadaGlass.Typography.subtitle)
                }
                .buttonStyle(.plain)
                .offset(x: 6, y: -6)
                .help("Remove image \(number)")
                .accessibilityLabel("Remove image \(number)")
            }
            .padding(.top, 6)
            .padding(.trailing, 6)
            .modifier(ReferenceInteractions(state: state, reference: reference, focused: $focused))
            .help("Image \(number): \(reference.name)")
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Image \(number)")
            .accessibilityValue(reference.name)
            .accessibilityHint("Delete removes it. Option-Left and Option-Right move it.")
            .accessibilityAction(named: "Remove") { state.removeReference(reference.id) }
            .accessibilityAction(named: "Move left") { state.moveReference(reference.id, by: -1) }
            .accessibilityAction(named: "Move right") { state.moveReference(reference.id, by: 1) }
    }

    private func badge(_ number: Int) -> some View {
        Text("\(number)")
            .font(LadaGlass.Typography.label.weight(.bold))
            .foregroundStyle(LadaGlass.Colors.onAccent)
            .frame(minWidth: 18, minHeight: 18)
            .background(LadaGlass.accent.color, in: Circle())
            .padding(3)
            .accessibilityHidden(true)
    }
}

/// A reference thumbnail's keyboard (⌫ removes, ⌥← / ⌥→ move) and drag-to-reorder.
private struct ReferenceInteractions: ViewModifier {
    let state: StudioState
    let reference: StudioState.ReferenceImage
    var focused: FocusState<UUID?>.Binding

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .focusable()
            .focusEffectDisabled()
            .focused(focused, equals: reference.id)
            .onKeyPress(keys: [.delete, .deleteForward]) { _ in
                state.removeReference(reference.id)
                return .handled
            }
            .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
                guard press.modifiers.contains(.option) else { return .ignored }
                state.moveReference(reference.id, by: press.key == .leftArrow ? -1 : 1)
                return .handled
            }
            .draggable(reference.id.uuidString) {
                Image(decorative: reference.image, scale: 1)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: LadaGlass.Radius.small, style: .continuous))
            }
            .dropDestination(for: String.self) { items, _ in
                guard let id = items.first.flatMap(UUID.init(uuidString:)),
                      let from = state.references.firstIndex(where: { $0.id == id }),
                      let target = state.references.firstIndex(where: { $0.id == reference.id }) else { return false }
                // Dropped on a later thumbnail: it goes after it; on an earlier one: before it.
                let after = target + 1 < state.references.count ? state.references[target + 1].id : nil
                state.moveReference(id, before: from < target ? after : reference.id)
                return true
            }
    }
}

/// The Open panel for reference images (several at once).
enum AddImagesPanel {
    @MainActor static func run(_ state: StudioState) {
        guard state.canAddReferences else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "Choose up to \(StudioState.maxReferences - state.references.count) images to use in your prompt"
        panel.prompt = "Add"
        if panel.runModal() == .OK {
            state.addReferences(panel.urls)
        }
    }
}
