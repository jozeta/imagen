import AppKit
import ImagenCore
import SwiftUI

/// The one window: the sidebar (Generate Image or Edit, size, history) beside the canvas and the prompt bar (Generate
/// Image, with its reference images just above it) or the edit toolbar (Edit). An image dropped on the canvas opens
/// for editing. When the feature the window is set to has no model, a banner above the canvas says why and offers
/// the download.
struct StudioView: View {
    let services: AppServices
    let navigation: SettingsNavigation
    @Bindable var state: StudioState
    @FocusState private var focus: EditFocus?
    @Environment(\.openSettings) private var openSettings

    init(services: AppServices, navigation: SettingsNavigation) {
        self.services = services
        self.navigation = navigation
        state = services.studio
    }

    var body: some View {
        HStack(spacing: 0) {
            SidebarView(state: state, tier: services.tier)
                .frame(width: 232)
            Rectangle()
                .fill(LadaGlass.Colors.border)
                .frame(width: 1)
                .accessibilityHidden(true)
            VStack(spacing: LadaGlass.Spacing.m) {
                // Not while models are being checked: they count as installed only once checked.
                if case let .unavailable(reason)? = state.availability[state.currentFeature], !state.isCheckingModels {
                    FeatureBanner(services: services, feature: state.currentFeature, reason: reason) { tab in
                        navigation.tab = tab
                        openSettings()
                    }
                } else if state.showsSelectBanner, case let .unavailable(reason)? = state.availability[.select],
                          !state.isCheckingModels {
                    // The Select tool without its model: the same banner, for the selection model.
                    FeatureBanner(services: services, feature: .select, reason: reason) { tab in
                        navigation.tab = tab
                        openSettings()
                    }
                }
                CanvasView(state: state, focus: $focus)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .dropDestination(for: URL.self) { urls, _ in
                        guard !state.isRunning, let url = urls.first(where: \.isFileURL) else { return false }
                        state.open(url)
                        return true
                    }
                if state.mode == .create {
                    if state.showsReferences, !state.references.isEmpty || state.isAddingReferences {
                        ReferenceStrip(state: state)
                    }
                    PromptBar(state: state, services: services)
                } else if state.source != nil, state.editResult == nil {
                    EditToolbar(state: state,
                                instructNote: StudioState.instructNote(style: state.style, tier: services.tier,
                                                                         catalog: services.catalog),
                                focus: $focus)
                }
            }
            .padding(LadaGlass.Spacing.l)
        }
        .lgBackdrop()
        .lgCompact()
        .task {
            await state.refreshHistory()
            #if DEBUG
            await stageScreenshot()
            #endif
        }
        // A finished job may have found a model's files damaged: Settings, About and the features follow.
        .onChange(of: state.isRunning) { _, running in if !running { services.refreshInstalled() } }
    }

    #if DEBUG
    /// Debug builds only: opens in the README screenshot state `IMAGEN_SCREENSHOT_STATE` asks for (`ScreenshotScene`).
    private func stageScreenshot() async {
        let environment = ProcessInfo.processInfo.environment
        if let tab = environment[ScreenshotScene.settingsVariable] {
            navigation.tab = tab == "models" ? .models : .general
            openSettings()
        }
        guard let scene = ScreenshotScene.from(environment: environment) else { return }
        do {
            try await services.stageScreenshot(scene)
        } catch {
            FileHandle.standardError.write(Data("screenshot state: \(error)\n".utf8))
        }
    }
    #endif
}

/// The image, the work in progress, or what to do next.
private struct CanvasView: View {
    @Bindable var state: StudioState
    var focus: FocusState<EditFocus?>.Binding

    var body: some View {
        Group {
            switch state.phase {
            case let .checking(fraction):
                ProgressPanel(title: "Checking models…", fraction: fraction,
                              cancelHint: "Stops checking. Models not checked yet stay off until you check them") {
                    state.cancel()
                }
            case let .generating(fraction):
                ProgressPanel(title: state.mode == .edit ? "Changing the image" : "Making the image",
                              fraction: fraction) { state.cancel() }
            default:
                if state.mode == .edit { edit } else { create }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .lgPanel()
    }

    @ViewBuilder private var create: some View {
        switch state.phase {
        case let .failed(message):
            LGStateView(.error, title: "The image wasn't made", message: message,
                        actionTitle: "Try again") { state.generate() }
        case let .done(url):
            ResultView(state: state, url: url, description: state.shownPrompt, note: state.historyNote) {
                Button("Edit this") { state.open(url) }
                    .buttonStyle(.lg(.secondary))
                    .accessibilityHint("Opens this image in Edit")
            }
        default:
            LGStateView(.empty, title: "Describe an image to create it",
                        message: state.isAvailable(state.currentFeature)
                            ? "Pick a size, type a description below, choose a style and press Create."
                            : "Download the model above to turn Generate Image on.")
        }
    }

    @ViewBuilder private var edit: some View {
        if let result = state.editResult {
            ResultView(state: state, url: result, description: state.shownPrompt, note: state.historyNote) {
                Button("Back to the original") { state.discardEditResult() }
                    .buttonStyle(.lg(.secondary))
                    .accessibilityHint("Goes back to the image and mask this was made from")
                Button("Keep editing this") { state.useResultAsSource() }
                    .buttonStyle(.lg(.primary))
                    .accessibilityHint("Edits the new image, with a fresh mask")
            }
        } else if let source = state.source {
            EditCanvas(state: state, source: source, focus: focus)
        } else if state.isOpening {
            ProgressView().accessibilityLabel("Opening the image")
        } else if case let .failed(message) = state.phase {
            LGStateView(.error, title: "Open an image to edit it", message: message,
                        actionTitle: "Open an image…") { OpenImagePanel.run(state) }
        } else {
            LGStateView(.empty, title: "Open an image to edit it",
                        message: "Drop an image here or press Command-O. Then brush over something to replace or "
                            + "remove it, or describe a change.",
                        actionTitle: "Open an image…") { OpenImagePanel.run(state) }
        }
    }
}

/// Progress in place, with Cancel (Esc).
private struct ProgressPanel: View {
    let title: String
    let fraction: Double
    var cancelHint = "Stops making the image"
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: LadaGlass.Spacing.m) {
            Text(title)
                .font(LadaGlass.Typography.subtitle)
                .foregroundStyle(LadaGlass.Colors.text)
            ProgressView(value: min(max(fraction, 0), 1))
                .frame(maxWidth: 320)
                .accessibilityLabel(title)
                .accessibilityValue(StudioState.percentText(fraction))
            Button("Cancel", action: cancel)
                .buttonStyle(.lg(.secondary))
                .keyboardShortcut(.cancelAction)
                .accessibilityHint(cancelHint)
        }
        .padding(LadaGlass.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The finished image, fitted to the canvas, with a way to find the file and the given actions, and a note when the
/// image isn't in the history.
private struct ResultView<Actions: View>: View {
    let state: StudioState
    let url: URL
    let description: String
    var note: String?
    @ViewBuilder let actions: () -> Actions
    @State private var image: CGImage?
    @State private var unreadable = false

    var body: some View {
        VStack(spacing: LadaGlass.Spacing.s) {
            if let image {
                ZoomableImage(state: state, image: image,
                              label: description.isEmpty ? "Created image" : description)
                    .clipShape(RoundedRectangle(cornerRadius: LadaGlass.Radius.small, style: .continuous))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let note {
                    Text(note)
                        .font(LadaGlass.Typography.body)
                        .foregroundStyle(LadaGlass.Colors.warnText)
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                }
                HStack(spacing: LadaGlass.Spacing.s) {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                        .buttonStyle(.lg(.ghost))
                    actions()
                }
            } else if unreadable {
                LGStateView(.error, title: "The image can't be opened",
                            message: "It may have been moved or deleted.")
            } else {
                ProgressView().accessibilityLabel("Opening the image")
            }
        }
        .task(id: url) {
            image = nil
            unreadable = false
            let url = url
            let loaded = await Task.detached(priority: .userInitiated) { try? ImageLoader.load(url) }.value
            // A newer URL's decode has started: this older one must not overwrite it.
            guard !Task.isCancelled else { return }
            image = loaded
            unreadable = loaded == nil
        }
    }
}

/// A finished image fitted to its space, zoomed and panned with the studio's zoom: pinch, scroll, ⌘+ / ⌘− / ⌘0, a drag
/// to move a zoomed image, and a double-click to zoom in there (or back to fit).
private struct ZoomableImage: View {
    let state: StudioState
    let image: CGImage
    let label: String
    /// The drag's translation already applied, so each change pans by the step since the last one.
    @State private var dragged: CGSize = .zero

    private var imageSize: CGSize { CGSize(width: image.width, height: image.height) }

    var body: some View {
        GeometryReader { proxy in
            let frame = CanvasGeometry(imageSize: imageSize, viewSize: proxy.size, zoom: state.zoom).imageFrame
            Image(image, scale: 1, label: Text(label))
                .resizable()
                .interpolation(state.zoom.isFit ? .high : .medium)
                .frame(width: frame.width, height: frame.height)
                .position(x: frame.midX, y: frame.midY)
                .frame(width: proxy.size.width, height: proxy.size.height)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { drag in
                            state.pan(by: CGSize(width: drag.translation.width - dragged.width,
                                                 height: drag.translation.height - dragged.height))
                            dragged = drag.translation
                        }
                        .onEnded { _ in dragged = .zero }
                )
                .onTapGesture(count: 2, coordinateSpace: .local) { location in
                    if state.zoom.isFit { state.pinch(by: 2, around: location) } else { state.zoomToFit() }
                }
                .overlay(alignment: .bottomTrailing) { ZoomControls(state: state) }
        }
        .canvasZooming(state, imageSize: imageSize, image: ObjectIdentifier(image))
        .accessibilityElement(children: .contain)
    }
}
