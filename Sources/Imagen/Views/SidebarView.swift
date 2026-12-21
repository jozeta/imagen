import ImagenCore
import SwiftUI

/// Create or Edit, the profile, the size (Create), the history, and this Mac's memory tier.
struct SidebarView: View {
    @Bindable var state: StudioState
    private let tier = MemoryTier.tier(forPhysicalMemory: SystemMemoryProbe().physicalMemory)

    var body: some View {
        VStack(alignment: .leading, spacing: LadaGlass.Spacing.l) {
            Picker("Mode", selection: $state.mode) {
                Text("Create").tag(StudioState.Mode.create)
                Text("Edit").tag(StudioState.Mode.edit)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("Mode")

            section("Profile") {
                VStack(spacing: LadaGlass.Spacing.xxs) {
                    ForEach(Profile.allCases, id: \.self) { profile in
                        choice(profile.displayName, symbol: profile.symbolName, selected: state.profile == profile) {
                            state.profile = profile
                        }
                    }
                }
            }

            if state.mode == .create {
                sizes
            }

            section("History") {
                HistoryStrip(items: state.history, select: { state.show($0) }, edit: { state.edit($0) })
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
                Text(StudioState.sizeCaption(state.aspect, profile: state.profile, tier: tier))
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

private extension Profile {
    var symbolName: String {
        switch self {
        case .photo: return "camera"
        case .cartoon: return "face.smiling"
        case .mangaAnime: return "sparkles"
        case .art: return "paintpalette"
        case .text: return "textformat"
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

private extension MemoryTier {
    var displayName: String {
        switch self {
        case .unsupported: return "Not supported"
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        case .xlarge: return "Extra large"
        }
    }
}
