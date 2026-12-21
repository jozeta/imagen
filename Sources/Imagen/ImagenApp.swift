import ImagenCore
import ImagenEngineMLX
import SwiftUI

@main
struct ImagenApp: App {
    @State private var studio: StudioState
    private let catalog: ModelCatalog
    private let store: ModelStore

    init() {
        // A SwiftPM executable starts as a background process; make it a regular app with a window.
        NSApplication.shared.setActivationPolicy(.regular)
        let services = AppServices()
        catalog = services.catalog
        store = services.store
        _studio = State(initialValue: services.studio)
    }

    var body: some Scene {
        Window("imagen", id: "studio") {
            StudioView(state: studio, catalog: catalog, store: store)
                .frame(minWidth: 900, minHeight: 600)
        }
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
        let relay = ConsentRelay()
        let history = HistoryStore(file: HistoryStore.defaultFile)
        let runner = JobRunner(catalog: catalog, memory: SystemMemoryProbe(), forcedTier: nil,
                               downloader: ModelDownloader(store: store), store: store,
                               engine: MLXImageEngine(catalog: catalog), outputFolder: Self.outputFolder,
                               history: history, confirmDownload: { await relay.ask($0) })
        studio = StudioState(runner: runner, relay: relay, history: history)
    }

    /// `~/Pictures/imagen`, made on the first save.
    static var outputFolder: URL {
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures", isDirectory: true)
        return pictures.appendingPathComponent("imagen", isDirectory: true)
    }
}
