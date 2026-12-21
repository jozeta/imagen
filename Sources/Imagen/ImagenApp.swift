import SwiftUI
import ImagenCore

@main
struct ImagenApp: App {
    init() {
        // A SwiftPM executable starts as a background process; make it a regular app with a window.
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup("imagen") {
            ContentView()
                .frame(minWidth: 520, minHeight: 340)
        }
    }
}

struct ContentView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: LadaGlass.Spacing.m) {
            Text("imagen").font(LadaGlass.Typography.title)
            let tier = MemoryTier.tier(forPhysicalMemory: SystemMemoryProbe().physicalMemory)
            LGChip("Memory tier: \(tier.rawValue)", status: tier == .unsupported ? .bad : .ok)
        }
        .lgPanel()
        .padding(LadaGlass.Spacing.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .lgBackdrop()
        .lgCompact()
    }
}
