import AppKit
import ImagenCore
import ImagenEngineCoreML
import ImagenEngineMLX
import ImagenEngineZImage
import SwiftUI

@main
struct ImagenApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var services: AppServices
    @State private var undoStatus = UndoStatus()
    @State private var settingsNavigation = SettingsNavigation()

    init() {
        // `--version` prints the version and quits before any window or service exists.
        if LaunchArguments.wantsVersion(CommandLine.arguments) {
            print(LaunchArguments.versionLine)
            exit(0)
        }
        // `--self-check` (hidden, for scripts/release.sh) runs a tiny sum on the GPU, so a packaged app proves it
        // finds MLX's shaders, then quits. No window, no services.
        if LaunchArguments.wantsSelfCheck(CommandLine.arguments) {
            guard GPUSelfCheck.run() else {
                FileHandle.standardError.write(Data("mlx: wrong result from the GPU\n".utf8))
                exit(1)
            }
            print("mlx ok")
            exit(0)
        }
        // A SwiftPM executable starts as a background process; make it a regular app with a window.
        NSApplication.shared.setActivationPolicy(.regular)
        // Command-line paths are opened by `AppDelegate`. Left to AppKit, they arrive as "open these documents" at
        // launch, and SwiftUI then shows no window.
        UserDefaults.standard.register(defaults: ["NSTreatUnknownArgumentsAsOpen": "NO"])
        let catalog = ModelCatalog.bundled
        let environment = ProcessInfo.processInfo.environment
        _services = State(initialValue: AppServices(catalog: catalog, settings: AppSettings(), environment: environment,
                                                    memory: SystemMemoryProbe(),
                                                    // FLUX for every style but the Adult ones, which run on Z-Image.
                                                    engine: RoutingImageEngine(flux: MLXImageEngine(catalog: catalog),
                                                                               zImage: ZImageEngine(catalog: catalog)),
                                                    upscaler: CoreMLUpscaleEngine(catalog: catalog),
                                                    segmenter: CoreMLSegmentEngine(),
                                                    inpainter: CoreMLInpaintEngine(catalog: catalog),
                                                    history: HistoryStore(file: HistoryStore.defaultFile),
                                                    account: HuggingFaceAccount(store: Self.tokenStore(environment)),
                                                    provenanceKeys: Self.provenanceKeys(environment)))
    }

    private var studio: StudioState { services.studio }

    /// The Keychain; a screenshot run (debug builds) keeps any token in memory, away from the owner's Keychain.
    private static func tokenStore(_ environment: [String: String]) -> TokenStore {
        #if DEBUG
        if environment[ScreenshotScene.stateVariable] != nil || environment[ScreenshotScene.settingsVariable] != nil {
            return InMemoryTokenStore()
        }
        #endif
        return KeychainTokenStore()
    }

    /// The Keychain; a screenshot run (debug builds) uses a key of its own in memory.
    private static func provenanceKeys(_ environment: [String: String]) -> ProvenanceKeyStore {
        #if DEBUG
        if environment[ScreenshotScene.stateVariable] != nil || environment[ScreenshotScene.settingsVariable] != nil {
            return InMemoryProvenanceKeyStore()
        }
        #endif
        return KeychainProvenanceKeyStore()
    }

    var body: some Scene {
        Window("imagen", id: "studio") {
            StudioView(services: services, navigation: settingsNavigation)
                .frame(minWidth: 900, minHeight: 600)
                .preferredColorScheme(services.colorScheme)
                .onAppear { delegate.connect(studio) }
                .background(WindowReader { undoStatus.studioWindow = $0 })
        }
        .commands {
            CommandGroup(replacing: .appInfo) { AboutMenuItem() }
            CommandGroup(replacing: .newItem) {
                Button("Open…") { OpenImagePanel.run(studio) }
                    .keyboardShortcut("o", modifiers: .command)
                    .disabled(studio.isRunning)
            }
            // ⌘Z undoes the last mask change in the studio window's Edit mode, and is the usual undo everywhere else
            // (and in text fields).
            CommandGroup(after: .toolbar) {
                Button("Zoom In") { studio.zoomIn() }
                    .keyboardShortcut("+", modifiers: .command)
                    .disabled(!studio.canZoom || studio.zoom.scale >= CanvasZoom.maximum)
                Button("Zoom Out") { studio.zoomOut() }
                    .keyboardShortcut("-", modifiers: .command)
                    .disabled(!studio.canZoom || studio.zoom.isFit)
                Button("Zoom to Fit") { studio.zoomToFit() }
                    .keyboardShortcut("0", modifiers: .command)
                    .disabled(!studio.canZoom || studio.zoom.isFit)
                Divider()
            }
            CommandGroup(replacing: .undoRedo) {
                let undo = undoCommand
                Button(undo.title) {
                    undoStatus.refresh()
                    studio.perform(undoCommand.action)
                }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!undo.isEnabled)
                Button("Redo") { NSApp.sendAction(Selector(("redo:")), to: nil, from: nil) }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(!undoStatus.canRedo)
            }
        }

        Window("About imagen", id: AboutMenuItem.windowID) {
            AboutView(services: services)
                .preferredColorScheme(services.colorScheme)
        }
        .windowResizability(.contentSize)
        .restorationBehavior(.disabled)

        Settings {
            SettingsView(services: services, navigation: settingsNavigation)
                .preferredColorScheme(services.colorScheme)
        }
    }
}

/// "About imagen" in the app menu, in place of the standard panel: opens the About window.
private struct AboutMenuItem: View {
    static let windowID = "about"
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("About imagen") { openWindow(id: Self.windowID) }
    }
}

private extension AppServices {
    var colorScheme: ColorScheme { settings.appearance == .light ? .light : .dark }
}

private extension ImagenApp {
    var undoCommand: UndoCommand {
        EditKeys.undo(UndoState(inStudioWindow: undoStatus.inStudioWindow, fieldFocused: undoStatus.fieldFocused,
                                canUndoText: undoStatus.canUndo, mode: studio.mode, editTask: studio.editTask,
                                isRunning: studio.isRunning, canUndoMask: studio.canUndoMask,
                                undoTitle: studio.undoMaskTitle ?? "Undo"))
    }
}

/// Opens image files handed to the app: from Finder ("Open With", or dropped on the Dock icon) and from the command
/// line (`swift run Imagen <path>`). A file that arrives before the window exists waits for it; one image is edited at a
/// time, so the last one wins.
///
/// A cold launch from Finder needs nothing more: because this delegate handles `application(_:open:)`, AppKit treats
/// the files as handed over rather than as a document launch, so SwiftUI still opens the studio `Window` scene (the
/// first scene) at launch, and its `onAppear` calls `connect`, which opens the waiting file. Checked on the packaged
/// app with `open -a release/imagen.app <image>` while it wasn't running: the studio window opens in Edit with the image.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var studio: StudioState?
    private var waiting: URL? = LaunchArguments.files(in: CommandLine.arguments).last

    func connect(_ studio: StudioState) {
        self.studio = studio
        if let file = waiting {
            waiting = nil
            studio.open(file)
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let file = urls.last(where: \.isFileURL) else { return }
        if let studio { studio.open(file) } else { waiting = file }
    }
}
