import ImagenCore
import SwiftUI

/// Generate Image or Edit, the size (Generate Image), the history, and the memory tier the app works at (this Mac's
/// own, or the one chosen in Settings).
struct SidebarView: View {
    @Bindable var state: StudioState
    let tier: MemoryTier

    var body: some View {
        VStack(alignment: .leading, spacing: LadaGlass.Spacing.l) {
            VStack(spacing: LadaGlass.Spacing.xxs) {
                ForEach(StudioState.Mode.allCases, id: \.self) { mode in
                    choice(mode.displayName, symbol: mode.symbolName, selected: state.mode == mode) {
                        state.mode = mode
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Mode")

            if state.mode == .create {
                sizes
            }

            section("History") {
                HistoryStrip(items: state.history, select: { state.show($0) }, edit: { state.edit($0) },
                             useAgain: { state.useAgain($0) }, moreLikeThis: { state.moreLikeThis($0) },
                             canMakeMoreLike: { state.canMakeMoreLike($0) }, isBlurred: { state.isBlurred($0) },
                             remove: { item, trash in Task { await state.removeFromHistory(item, trash: trash) } },
                             isRunning: state.isRunning)
            }
            .frame(maxHeight: .infinity, alignment: .top)

            LGChip("Memory: \(tier.displayName)", status: tier == .unsupported ? .bad : .neutral)
                .help("How much this Mac can take on, from its memory")
        }
        .padding(LadaGlass.Spacing.m)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(LadaGlass.Colors.sidebar.opacity(0.55))
    }

    /// The shape buttons, with the chosen shape and its pixel size written under them.
    private var sizes: some View {
        section("Size") {
            VStack(alignment: .leading, spacing: LadaGlass.Spacing.xs) {
                HStack(spacing: LadaGlass.Spacing.xs) {
                    ForEach(AspectRatio.allCases, id: \.self) { aspect in
                        Button { state.aspect = aspect } label: {
                            Image(systemName: aspect.symbolName)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.lg(state.aspect == aspect ? .primary : .secondary))
                        .help(aspect.displayName)
                        .accessibilityLabel(aspect.displayName)
                        .accessibilityAddTraits(state.aspect == aspect ? .isSelected : [])
                    }
                }
                Text(StudioState.sizeCaption(state.aspect, style: state.style, tier: tier))
                    .font(LadaGlass.Typography.body)
                    .foregroundStyle(LadaGlass.Colors.muted)
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: LadaGlass.Spacing.s) {
            Text(title.uppercased())
                .font(LadaGlass.Typography.label)
                .foregroundStyle(LadaGlass.Colors.muted)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func choice(_ title: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.lg(selected ? .primary : .ghost))
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private extension StudioState.Mode {
    var displayName: String {
        switch self {
        case .create: return "Generate Image"
        case .edit: return "Edit"
        }
    }

    var symbolName: String {
        switch self {
        case .create: return "sparkles"
        case .edit: return "paintbrush"
        }
    }
}

private extension AspectRatio {
    var symbolName: String {
        switch self {
        case .square: return "square"
        case .landscape: return "rectangle"
        case .portrait: return "rectangle.portrait"
        }
    }
}
