import AppKit
import ImagenCore
import ImagenEngineMLX
import SwiftUI

@main
struct ImagenApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var studio: StudioState
    private let catalog: ModelCatalog
    private let store: ModelStore

    init() {
        // A SwiftPM executable starts as a background process; make it a regular app with a window.
        NSApplication.shared.setActivationPolicy(.regular)
        // Command-line paths are opened by `AppDelegate`. Left to AppKit, they arrive as "open these documents" at
        // launch, and SwiftUI then shows no window.
        UserDefaults.standard.register(defaults: ["NSTreatUnknownArgumentsAsOpen": "NO"])
        let services = AppServices()
        catalog = services.catalog
        store = services.store
        _studio = State(initialValue: services.studio)
    }

    var body: some Scene {
        Window("imagen", id: "studio") {
            StudioView(state: studio, catalog: catalog, store: store)
                .frame(minWidth: 900, minHeight: 600)
                .onAppear { delegate.connect(studio) }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open…") { OpenImagePanel.run(studio) }
                    .keyboardShortcut("o", modifiers: .command)
                    .disabled(studio.isRunning)
            }
        }
    }
}

/// Opens image files handed to the app: from Finder ("Open With", or dropped on the Dock icon) and from the command
/// line (`swift run Imagen <path>`). A file that arrives before the window exists waits for it; one image is edited at a
/// time, so the last one wins.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var studio: StudioState?
    private var waiting: URL? = AppDelegate.commandLineFiles(CommandLine.arguments).last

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

    /// Paths after the program name that name existing files. AppKit's own `-Option value` arguments are skipped.
    nonisolated static func commandLineFiles(_ arguments: [String]) -> [URL] {
        var files: [URL] = []
        var skipNext = false
        for argument in arguments.dropFirst() {
            if skipNext {
                skipNext = false
            } else if argument.hasPrefix("-") {
                skipNext = !argument.hasPrefix("-psn_") // Finder's old process serial number has no value
            } else {
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(atPath: argument, isDirectory: &isDirectory), !isDirectory.boolValue {
                    files.append(URL(fileURLWithPath: argument).standardizedFileURL)
                }
            }
        }
        return files
    }
}

/// One of each service for the whole app: models folder, downloader, engine, job runner and history.
private struct AppServices {
    let catalog = ModelCatalog.bundled
    let store: ModelStore
    let studio: StudioState

    @MainActor init() {
        let environment = ProcessInfo.processInfo.environment
        // IMAGEN_MODELS_ROOT points at another models folder (for testing).
        let root = environment["IMAGEN_MODELS_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? ModelStore.defaultRoot
        store = ModelStore(root: root)
        let history = HistoryStore(file: HistoryStore.defaultFile)
        let runner = JobRunner(catalog: catalog, memory: SystemMemoryProbe(), forcedTier: nil,
                               downloader: ModelDownloader(store: store), store: store,
                               engine: MLXImageEngine(catalog: catalog), outputFolder: Self.outputFolder,
                               history: history)
        studio = StudioState(runner: runner, history: history)
    }

    /// `~/Pictures/imagen`, made on the first save.
    static var outputFolder: URL {
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures", isDirectory: true)
        return pictures.appendingPathComponent("imagen", isDirectory: true)
    }
}
